-- ############################################################################
--  ALTECH SHOWROOM — FULL SUPABASE INSTALL (one file)
--  Project : https://gnxqbuvhzdsptebpygou.supabase.co
--
--  HOW TO USE
--    1. Supabase Dashboard -> SQL Editor -> New query
--    2. Paste this WHOLE file and click "Run".
--    3. Authentication -> Providers -> Email -> turn OFF "Confirm email"
--       (recommended; new accounts are also auto-confirmed by part 13).
--    4. Open the app login page -> "Créer un compte administrateur".
--       The button disappears for good once the admin account exists.
--    5. Workers: Employés -> Nouvel employé -> "Activer un compte d'accès".
--       The login is created in auth.users (Supabase Authentication) and
--       linked to public.workers.auth_id; the worker signs in with it.
--
--  Contents (each part is idempotent: re-running the file is safe)
--    01 schema (tables, triggers, views)   02 security (auth, RLS, roles)
--    03 storage buckets for images         04..12 later updates
--    13 admin-once rule, worker linking, auto-confirm, grants
--
--  Storage buckets created: car-images, car-documents, client-photos,
--  showroom-logo (public read, authenticated write).
-- ############################################################################



-- ############################################################################
-- FILE: sql/01_schema.sql
-- ############################################################################

-- ============================================================================
--  ALTECH SHOWROOM - COMPLETE SUPABASE SCHEMA  (part 1/3 : tables & triggers)
--  Project : https://gnxqbuvhzdsptebpygou.supabase.co
--
--  Run 01_schema.sql, then 02_security.sql, then 03_storage.sql
--  in : Supabase Dashboard -> SQL Editor -> New query
--  Every file is idempotent: re-running it is safe.
--
--  Covers every interface and every button-action of the application:
--    Dashboard, Showroom, Achats, POS, Ventes, Paiements, Reglements
--    proprietaires, Caisse, Clients, Fournisseurs, Employes + permissions,
--    Depenses, Rapports, Parametres, Site web, Impressions et envois email.
--
--  IMPORTANT (one click, no SQL):
--    Authentication -> Providers -> Email -> turn OFF "Confirm email"
--    so a new admin / worker can sign in immediately after creation.
-- ============================================================================


-- ============================================================================
-- 0. EXTENSIONS
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";


-- ============================================================================
-- 1. ENUM TYPES
-- ============================================================================
DO $enums$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'car_status') THEN
    CREATE TYPE car_status AS ENUM ('AVAILABLE', 'SOLD', 'RESERVED');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'energy_type') THEN
    CREATE TYPE energy_type AS ENUM ('ESSENCE', 'DIESEL', 'HYBRID', 'ELECTRIC');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'gearbox_type') THEN
    CREATE TYPE gearbox_type AS ENUM ('MANUAL', 'AUTO');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'source_type') THEN
    -- CLIENT   : "Prestation (Depot client)" - the car belongs to a client and
    --            is only displayed / marketed by the showroom for the owner
    -- SHOWROOM : the showroom owner bought the car himself
    CREATE TYPE source_type AS ENUM ('CLIENT', 'SHOWROOM');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'sale_type') THEN
    CREATE TYPE sale_type AS ENUM ('NORMAL', 'DEPOSIT');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'reduction_type') THEN
    CREATE TYPE reduction_type AS ENUM ('NONE', 'PERCENT', 'FIXED');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'expense_type') THEN
    CREATE TYPE expense_type AS ENUM ('CAR', 'SHOWROOM');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'pay_type') THEN
    CREATE TYPE pay_type AS ENUM ('MONTHLY', 'DAILY', 'NONE');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'reservation_status') THEN
    CREATE TYPE reservation_status AS ENUM ('PENDING', 'ACCEPTED', 'CANCELLED');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'cash_tx_type') THEN
    CREATE TYPE cash_tx_type AS ENUM ('DEPOSIT', 'WITHDRAWAL');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'settlement_status') THEN
    CREATE TYPE settlement_status AS ENUM ('PENDING', 'SETTLED');
  END IF;
END
$enums$;

-- Upgrade a database created before the SHOWROOM source existed.
-- Kept as a top-level statement: PostgreSQL refuses ALTER TYPE ... ADD VALUE
-- from inside a function or a DO block.
ALTER TYPE source_type ADD VALUE IF NOT EXISTS 'SHOWROOM';


-- ============================================================================
-- 2. CORE TABLES
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 2.1  users - admin accounts, mirrors auth.users
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.users (
  id         UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  auth_id    UUID UNIQUE,                       -- = auth.users.id
  full_name  TEXT NOT NULL DEFAULT '',
  username   TEXT UNIQUE,
  email      TEXT UNIQUE,
  role       TEXT NOT NULL DEFAULT 'admin',
  created_at TIMESTAMPTZ DEFAULT NOW()
);


-- ----------------------------------------------------------------------------
-- 2.2  settings - one row: the showroom identity printed on every document
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.settings (
  id                  SERIAL PRIMARY KEY,
  name                TEXT,
  description         TEXT,
  email               TEXT,
  phone               TEXT,
  phone2              TEXT,
  phone3              TEXT,
  address             TEXT,
  nif                 TEXT,
  nis                 TEXT,
  article             TEXT,
  rc                  TEXT,
  rib                 TEXT,
  logo_url            TEXT,                      -- bucket: showroom-logo
  facebook            TEXT,
  instagram           TEXT,
  tiktok              TEXT,
  maps                TEXT,
  whatsapp            TEXT,
  -- reusable inspection checklist shared by purchases and sales
  inspection_template JSONB DEFAULT '{}'::jsonb,
  -- transactional email (Brevo) identity
  email_sender_name   TEXT,
  email_sender        TEXT,
  updated_at          TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.settings ADD COLUMN IF NOT EXISTS phone2              TEXT;
ALTER TABLE public.settings ADD COLUMN IF NOT EXISTS phone3              TEXT;
ALTER TABLE public.settings ADD COLUMN IF NOT EXISTS rib                 TEXT;
ALTER TABLE public.settings ADD COLUMN IF NOT EXISTS inspection_template JSONB DEFAULT '{}'::jsonb;
ALTER TABLE public.settings ADD COLUMN IF NOT EXISTS email_sender_name   TEXT;
ALTER TABLE public.settings ADD COLUMN IF NOT EXISTS email_sender        TEXT;

INSERT INTO public.settings (name, email_sender_name, email_sender)
SELECT 'ALTECH SHOWROOM', 'altech showroom', 'icarmhd@gmail.com'
WHERE NOT EXISTS (SELECT 1 FROM public.settings);


-- ----------------------------------------------------------------------------
-- 2.4  clients
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.clients (
  id                   SERIAL PRIMARY KEY,
  first_name           TEXT NOT NULL,
  last_name            TEXT NOT NULL,
  phone_primary        TEXT NOT NULL,
  phone_secondary      TEXT,
  email                TEXT,
  address              TEXT,
  profession           TEXT,
  birth_date           DATE,
  birth_place          TEXT,
  gender               CHAR(1),
  doc_type             TEXT,
  doc_number           TEXT,
  doc_delivery_date    DATE,
  doc_expiry           DATE,
  doc_delivery_address TEXT,
  nif                  TEXT,
  rc                   TEXT,
  photo_url            TEXT,                     -- bucket: client-photos
  created_at           TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_clients_name ON public.clients(last_name, first_name);


-- ----------------------------------------------------------------------------
-- 2.5  worker_roles - the permission map that gates every worker interface
--      permissions shape:
--        { "<section>": { "view":bool, "create":bool, "edit":bool,
--                         "delete":bool, "print":bool } }
--      sections: dashboard, showroom, purchase, pos, sales, payments,
--                settlements, caisse, websiteSettings, websiteReservations,
--                clients, workers, expenses, reports, settings
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.worker_roles (
  id          SERIAL PRIMARY KEY,
  name        TEXT UNIQUE NOT NULL,
  permissions JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);


-- ----------------------------------------------------------------------------
-- 2.6  workers (Employes) - optional login linked to auth.users
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.workers (
  id              SERIAL PRIMARY KEY,
  full_name       TEXT NOT NULL,
  phone           TEXT,
  birthday        DATE,
  id_card_number  TEXT,
  role_id         INT REFERENCES public.worker_roles(id) ON DELETE SET NULL,
  payment_type    pay_type DEFAULT 'NONE',
  payment_amount  NUMERIC(12,2) DEFAULT 0,
  start_date      DATE,
  account_enabled BOOLEAN DEFAULT false,
  auth_id         UUID UNIQUE,                   -- = auth.users.id
  email           TEXT,
  username        TEXT,
  created_at      TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_workers_auth_id ON public.workers(auth_id);


-- ----------------------------------------------------------------------------
-- 2.7  worker_payments / worker_advances / worker_absences
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.worker_payments (
  id          SERIAL PRIMARY KEY,
  worker_id   INT NOT NULL REFERENCES public.workers(id) ON DELETE CASCADE,
  amount      NUMERIC(12,2) NOT NULL DEFAULT 0,
  date        DATE NOT NULL DEFAULT CURRENT_DATE,
  month       TEXT,
  description TEXT,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.worker_advances (
  id          SERIAL PRIMARY KEY,
  worker_id   INT NOT NULL REFERENCES public.workers(id) ON DELETE CASCADE,
  amount      NUMERIC(12,2) NOT NULL DEFAULT 0,
  date        DATE NOT NULL DEFAULT CURRENT_DATE,
  description TEXT,
  is_paid     BOOLEAN DEFAULT false,
  paid_at     TIMESTAMPTZ,
  payment_id  INT REFERENCES public.worker_payments(id) ON DELETE SET NULL,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.worker_absences (
  id          SERIAL PRIMARY KEY,
  worker_id   INT NOT NULL REFERENCES public.workers(id) ON DELETE CASCADE,
  cost        NUMERIC(12,2) NOT NULL DEFAULT 0,
  date        DATE NOT NULL DEFAULT CURRENT_DATE,
  description TEXT,
  is_paid     BOOLEAN DEFAULT false,
  paid_at     TIMESTAMPTZ,
  payment_id  INT REFERENCES public.worker_payments(id) ON DELETE SET NULL,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);


-- ----------------------------------------------------------------------------
-- 2.8  cars (Vehicules)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.cars (
  id         SERIAL PRIMARY KEY,
  brand      TEXT NOT NULL,
  model      TEXT NOT NULL,
  plate      TEXT,
  year       INT,
  color      TEXT,
  energy     energy_type DEFAULT 'ESSENCE',
  gearbox    gearbox_type DEFAULT 'MANUAL',
  seats      INT,
  mileage    INT,
  vin        TEXT,
  keys_count INT,
  fiche      TEXT,
  -- extra technical data printed on the "Fiche technique"
  -- { engine, power, fuel, transmission, consumption, wheelbase, trunk,
  --   weight, tank, dimensions }
  specs      JSONB DEFAULT '{}'::jsonb,
  status     car_status DEFAULT 'AVAILABLE',
  hidden     BOOLEAN DEFAULT false,
  -- public price mirrored from the purchase so the public website can read it
  -- without exposing the whole purchases table to anonymous visitors
  price      NUMERIC(12,2) DEFAULT 0,
  images     JSONB DEFAULT '[]'::jsonb,          -- bucket: car-images (full URLs)
  inspection JSONB DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
ALTER TABLE public.cars ADD COLUMN IF NOT EXISTS specs JSONB DEFAULT '{}'::jsonb;
ALTER TABLE public.cars ADD COLUMN IF NOT EXISTS price NUMERIC(12,2) DEFAULT 0;
CREATE INDEX IF NOT EXISTS idx_cars_status ON public.cars(status);
CREATE INDEX IF NOT EXISTS idx_cars_hidden ON public.cars(hidden);


-- ----------------------------------------------------------------------------
-- 2.9  car_document_types + car_documents
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.car_document_types (
  id   SERIAL PRIMARY KEY,
  name TEXT UNIQUE NOT NULL
);

INSERT INTO public.car_document_types (name) VALUES
  ('Carte Grise'), ('Double cles'), ('Dossier de fonds'), ('Assurance'),
  ('Carnet'), ('Jeu de tapis'), ('Roue de secours'), ('Gonfleur'),
  ('Liquide de pneu'), ('Controle Technique'), ('Carte de Propriete')
ON CONFLICT (name) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.car_documents (
  id         SERIAL PRIMARY KEY,
  car_id     INT NOT NULL REFERENCES public.cars(id) ON DELETE CASCADE,
  type       TEXT NOT NULL,
  doc_url    TEXT,                               -- bucket: car-documents
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_car_documents_car_id ON public.car_documents(car_id);


-- ----------------------------------------------------------------------------
-- 2.9b car_colors + car_years
--      Reference lists behind the "Couleur" and "Annee" pickers of the
--      purchase form. The user picks an existing entry or creates a new one
--      without leaving the form.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.car_colors (
  id         SERIAL PRIMARY KEY,
  name       TEXT UNIQUE NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

INSERT INTO public.car_colors (name) VALUES
  ('Blanc'), ('Noir'), ('Gris'), ('Gris metallise'), ('Argent'), ('Bleu'),
  ('Bleu nuit'), ('Rouge'), ('Bordeaux'), ('Vert'), ('Beige'), ('Marron'),
  ('Orange'), ('Jaune'), ('Dore')
ON CONFLICT (name) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.car_years (
  id         SERIAL PRIMARY KEY,
  year       INT UNIQUE NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_car_years_year ON public.car_years(year DESC);

INSERT INTO public.car_years (year)
SELECT g FROM generate_series(1990, EXTRACT(YEAR FROM NOW())::int + 1) AS g
ON CONFLICT (year) DO NOTHING;


-- ----------------------------------------------------------------------------
-- 2.10 purchases (Achats)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.purchases (
  id             SERIAL PRIMARY KEY,
  reference      TEXT UNIQUE,                     -- ACH-0001
  entry_number   TEXT,                            -- "N Bon d'entree"
  car_id         INT NOT NULL REFERENCES public.cars(id) ON DELETE CASCADE,
  source_type    source_type NOT NULL DEFAULT 'SHOWROOM',
  client_id      INT REFERENCES public.clients(id) ON DELETE SET NULL,
  purchase_price NUMERIC(12,2) NOT NULL DEFAULT 0,
  selling_price  NUMERIC(12,2) DEFAULT 0,
  amount_paid    NUMERIC(12,2) DEFAULT 0,
  amount_rest    NUMERIC(12,2) GENERATED ALWAYS AS (purchase_price - amount_paid) STORED,
  -- "Formulaire reception vehicule"
  received_at    TIMESTAMPTZ,
  received_by    TEXT,
  received_phone TEXT,
  remark         TEXT,
  date           TIMESTAMPTZ DEFAULT NOW(),
  created_at     TIMESTAMPTZ DEFAULT NOW()
);
ALTER TABLE public.purchases ADD COLUMN IF NOT EXISTS entry_number   TEXT;
ALTER TABLE public.purchases ADD COLUMN IF NOT EXISTS received_at    TIMESTAMPTZ;
ALTER TABLE public.purchases ADD COLUMN IF NOT EXISTS received_by    TEXT;
ALTER TABLE public.purchases ADD COLUMN IF NOT EXISTS received_phone TEXT;
ALTER TABLE public.purchases ADD COLUMN IF NOT EXISTS remark         TEXT;
CREATE INDEX IF NOT EXISTS idx_purchases_car_id      ON public.purchases(car_id);
CREATE INDEX IF NOT EXISTS idx_purchases_client_id   ON public.purchases(client_id);
CREATE INDEX IF NOT EXISTS idx_purchases_source_type ON public.purchases(source_type);

CREATE OR REPLACE FUNCTION public.set_purchase_reference()
RETURNS TRIGGER LANGUAGE plpgsql AS $fn$
BEGIN
  IF NEW.reference IS NULL THEN
    NEW.reference := 'ACH-' || LPAD(NEW.id::text, 4, '0');
  END IF;
  IF NEW.entry_number IS NULL THEN
    NEW.entry_number := NEW.id::text;
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_purchase_reference ON public.purchases;
CREATE TRIGGER trg_purchase_reference
  BEFORE INSERT ON public.purchases
  FOR EACH ROW EXECUTE FUNCTION public.set_purchase_reference();

-- mirror the selling price onto the car (public website price)
CREATE OR REPLACE FUNCTION public.sync_car_price()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
BEGIN
  UPDATE public.cars SET price = COALESCE(NEW.selling_price, 0) WHERE id = NEW.car_id;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_sync_car_price ON public.purchases;
CREATE TRIGGER trg_sync_car_price
  AFTER INSERT OR UPDATE OF selling_price ON public.purchases
  FOR EACH ROW EXECUTE FUNCTION public.sync_car_price();


-- NOTE ON THE BOOKKEEPING TRIGGERS
-- The triggers that maintain derived data (amount_paid, car status, public
-- price, initial payment) are SECURITY DEFINER on purpose: they must succeed
-- whatever the row level security of the employee who triggered them. Without
-- it, an employee allowed to record a payment but not to edit a sale would see
-- his own payment refused by the trigger that updates that sale.

-- ----------------------------------------------------------------------------
-- 2.11 purchase_payments (paying off a purchase debt)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.purchase_payments (
  id          SERIAL PRIMARY KEY,
  purchase_id INT NOT NULL REFERENCES public.purchases(id) ON DELETE CASCADE,
  amount      NUMERIC(12,2) NOT NULL DEFAULT 0,
  date        TIMESTAMPTZ DEFAULT NOW(),
  description TEXT,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_purchase_payments_purchase_id
  ON public.purchase_payments(purchase_id);

CREATE OR REPLACE FUNCTION public.update_purchase_paid()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
DECLARE pid INT;
BEGIN
  pid := COALESCE(NEW.purchase_id, OLD.purchase_id);
  UPDATE public.purchases p
     SET amount_paid = (
       SELECT COALESCE(SUM(amount), 0)
         FROM public.purchase_payments
        WHERE purchase_id = pid
     )
   WHERE p.id = pid;
  RETURN COALESCE(NEW, OLD);
END;
$fn$;

DROP TRIGGER IF EXISTS trg_update_purchase_paid ON public.purchase_payments;
CREATE TRIGGER trg_update_purchase_paid
  AFTER INSERT OR UPDATE OR DELETE ON public.purchase_payments
  FOR EACH ROW EXECUTE FUNCTION public.update_purchase_paid();


-- ----------------------------------------------------------------------------
-- 2.12 sales (Ventes / POS)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.sales (
  id                    SERIAL PRIMARY KEY,
  reference             TEXT UNIQUE,              -- VNT-0001
  car_id                INT NOT NULL REFERENCES public.cars(id) ON DELETE CASCADE,
  client_id             INT REFERENCES public.clients(id) ON DELETE SET NULL,
  sale_type             sale_type DEFAULT 'NORMAL',
  total_before_tax      NUMERIC(12,2) DEFAULT 0,
  tva_enabled           BOOLEAN DEFAULT false,
  tva_rate              NUMERIC(5,2) DEFAULT 19,
  stamp_enabled         BOOLEAN DEFAULT false,    -- "TIMBRE 2%" on the invoice
  stamp_rate            NUMERIC(5,2) DEFAULT 2,
  reduction_type        reduction_type DEFAULT 'NONE',
  reduction_value       NUMERIC(12,2) DEFAULT 0,
  total_after_reduction NUMERIC(12,2) DEFAULT 0,
  amount_paid           NUMERIC(12,2) DEFAULT 0,
  amount_rest           NUMERIC(12,2) GENERATED ALWAYS AS (total_after_reduction - amount_paid) STORED,
  -- Part of the sale kept by the showroom when the vehicle belongs to a client
  -- (purchase.source_type = 'CLIENT'). The rest, minus the car expenses, is
  -- paid back to the owner through a reglement (client_settlements).
  showroom_share        NUMERIC(12,2) DEFAULT 0,
  payment_method        TEXT,
  client_take_car       BOOLEAN DEFAULT true,
  inspection            JSONB DEFAULT '{}'::jsonb,
  date                  TIMESTAMPTZ DEFAULT NOW(),
  created_at            TIMESTAMPTZ DEFAULT NOW()
);
ALTER TABLE public.sales ADD COLUMN IF NOT EXISTS showroom_share NUMERIC(12,2) DEFAULT 0;
ALTER TABLE public.sales ADD COLUMN IF NOT EXISTS stamp_enabled  BOOLEAN DEFAULT false;
ALTER TABLE public.sales ADD COLUMN IF NOT EXISTS stamp_rate     NUMERIC(5,2) DEFAULT 2;
ALTER TABLE public.sales ADD COLUMN IF NOT EXISTS payment_method TEXT;
CREATE INDEX IF NOT EXISTS idx_sales_car_id    ON public.sales(car_id);
CREATE INDEX IF NOT EXISTS idx_sales_client_id ON public.sales(client_id);
CREATE INDEX IF NOT EXISTS idx_sales_date      ON public.sales(date);

CREATE OR REPLACE FUNCTION public.set_sale_reference()
RETURNS TRIGGER LANGUAGE plpgsql AS $fn$
BEGIN
  IF NEW.reference IS NULL THEN
    NEW.reference := 'VNT-' || LPAD(NEW.id::text, 4, '0');
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_sale_reference ON public.sales;
CREATE TRIGGER trg_sale_reference
  BEFORE INSERT ON public.sales
  FOR EACH ROW EXECUTE FUNCTION public.set_sale_reference();

-- the car status follows the sale (SOLD when taken, RESERVED on a deposit)
CREATE OR REPLACE FUNCTION public.sync_car_status()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
BEGIN
  UPDATE public.cars
     SET status = CASE WHEN NEW.client_take_car THEN 'SOLD'::car_status
                       ELSE 'RESERVED'::car_status END
   WHERE id = NEW.car_id;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_sync_car_status ON public.sales;
CREATE TRIGGER trg_sync_car_status
  AFTER INSERT OR UPDATE OF client_take_car, car_id ON public.sales
  FOR EACH ROW EXECUTE FUNCTION public.sync_car_status();

-- deleting a sale puts the vehicle back in stock
CREATE OR REPLACE FUNCTION public.release_car_on_sale_delete()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
BEGIN
  UPDATE public.cars SET status = 'AVAILABLE' WHERE id = OLD.car_id;
  RETURN OLD;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_release_car_on_sale_delete ON public.sales;
CREATE TRIGGER trg_release_car_on_sale_delete
  AFTER DELETE ON public.sales
  FOR EACH ROW EXECUTE FUNCTION public.release_car_on_sale_delete();


-- ----------------------------------------------------------------------------
-- 2.13 sale_payments (Reglements clients - page Paiements)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.sale_payments (
  id          SERIAL PRIMARY KEY,
  reference   TEXT,                               -- REG-0001
  sale_id     INT NOT NULL REFERENCES public.sales(id) ON DELETE CASCADE,
  car_id      INT REFERENCES public.cars(id) ON DELETE SET NULL,
  amount      NUMERIC(12,2) NOT NULL DEFAULT 0,
  -- true for the down payment recorded when the sale itself was created
  is_initial  BOOLEAN NOT NULL DEFAULT false,
  -- Mode de paiement de ce versement (Espèces, Chèque, Virement...)
  payment_method TEXT,
  date        TIMESTAMPTZ DEFAULT NOW(),
  description TEXT,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);
ALTER TABLE public.sale_payments ADD COLUMN IF NOT EXISTS reference  TEXT;
ALTER TABLE public.sale_payments ADD COLUMN IF NOT EXISTS is_initial BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE public.sale_payments ADD COLUMN IF NOT EXISTS payment_method TEXT;

DO $uniq$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'sale_payments_reference_key') THEN
    ALTER TABLE public.sale_payments ADD CONSTRAINT sale_payments_reference_key UNIQUE (reference);
  END IF;
END
$uniq$;

CREATE INDEX IF NOT EXISTS idx_sale_payments_sale_id ON public.sale_payments(sale_id);
CREATE INDEX IF NOT EXISTS idx_sale_payments_car_id  ON public.sale_payments(car_id);

CREATE OR REPLACE FUNCTION public.set_sale_payment_reference()
RETURNS TRIGGER LANGUAGE plpgsql AS $fn$
BEGIN
  IF NEW.reference IS NULL THEN
    NEW.reference := 'REG-' || LPAD(NEW.id::text, 4, '0');
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_sale_payment_reference ON public.sale_payments;
CREATE TRIGGER trg_sale_payment_reference
  BEFORE INSERT ON public.sale_payments
  FOR EACH ROW EXECUTE FUNCTION public.set_sale_payment_reference();

CREATE OR REPLACE FUNCTION public.update_sale_paid()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
DECLARE sid INT;
BEGIN
  sid := COALESCE(NEW.sale_id, OLD.sale_id);
  UPDATE public.sales s
     SET amount_paid = (
       SELECT COALESCE(SUM(amount), 0) FROM public.sale_payments WHERE sale_id = sid
     )
   WHERE s.id = sid;
  RETURN COALESCE(NEW, OLD);
END;
$fn$;

DROP TRIGGER IF EXISTS trg_update_sale_paid ON public.sale_payments;
CREATE TRIGGER trg_update_sale_paid
  AFTER INSERT OR UPDATE OR DELETE ON public.sale_payments
  FOR EACH ROW EXECUTE FUNCTION public.update_sale_paid();

-- `amount_paid` is rebuilt from sale_payments as soon as one is recorded, so the
-- down payment collected when the sale was created must be a payment row too -
-- otherwise the first "payer la dette" would erase it.
CREATE OR REPLACE FUNCTION public.seed_initial_sale_payment()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
BEGIN
  IF COALESCE(NEW.amount_paid, 0) > 0 THEN
    INSERT INTO public.sale_payments (sale_id, car_id, amount, is_initial, date, description, payment_method)
    VALUES (NEW.id, NEW.car_id, NEW.amount_paid, true, NEW.date, 'Versement initial', NEW.payment_method);
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_seed_initial_sale_payment ON public.sales;
CREATE TRIGGER trg_seed_initial_sale_payment
  AFTER INSERT ON public.sales
  FOR EACH ROW EXECUTE FUNCTION public.seed_initial_sale_payment();


-- ----------------------------------------------------------------------------
-- 2.14 client_settlements - "Reglement proprietaire"
--      Created when the showroom pays the owner of a deposited vehicle
--      (purchase.source_type = 'CLIENT') after it has been sold.
--        owner_amount = sale_price - showroom_share - expenses_total
--      A sale of a client vehicle WITHOUT a row here raises the alert shown on
--      the dashboard, on the sidebar Clients entry and on the Clients page.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.client_settlements (
  id             SERIAL PRIMARY KEY,
  reference      TEXT UNIQUE,                     -- RGL-0001
  client_id      INT NOT NULL REFERENCES public.clients(id) ON DELETE CASCADE,
  car_id         INT REFERENCES public.cars(id) ON DELETE SET NULL,
  sale_id        INT UNIQUE REFERENCES public.sales(id) ON DELETE CASCADE,
  purchase_id    INT REFERENCES public.purchases(id) ON DELETE SET NULL,
  sale_price     NUMERIC(12,2) NOT NULL DEFAULT 0,
  showroom_share NUMERIC(12,2) NOT NULL DEFAULT 0,
  expenses_total NUMERIC(12,2) NOT NULL DEFAULT 0,
  owner_amount   NUMERIC(12,2) NOT NULL DEFAULT 0,
  -- snapshot of the expense list at settlement time (printed on the receipt)
  expenses       JSONB DEFAULT '[]'::jsonb,
  payment_method TEXT,
  note           TEXT,
  status         settlement_status NOT NULL DEFAULT 'SETTLED',
  date           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_at     TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_client_settlements_client_id ON public.client_settlements(client_id);
CREATE INDEX IF NOT EXISTS idx_client_settlements_sale_id   ON public.client_settlements(sale_id);

CREATE OR REPLACE FUNCTION public.set_settlement_reference()
RETURNS TRIGGER LANGUAGE plpgsql AS $fn$
BEGIN
  IF NEW.reference IS NULL THEN
    NEW.reference := 'RGL-' || LPAD(NEW.id::text, 4, '0');
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_settlement_reference ON public.client_settlements;
CREATE TRIGGER trg_settlement_reference
  BEFORE INSERT ON public.client_settlements
  FOR EACH ROW EXECUTE FUNCTION public.set_settlement_reference();


-- ----------------------------------------------------------------------------
-- 2.15 expenses (Depenses vehicule + showroom)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.expenses (
  id          SERIAL PRIMARY KEY,
  name        TEXT NOT NULL,
  description TEXT,
  amount      NUMERIC(12,2) NOT NULL DEFAULT 0,
  type        expense_type NOT NULL DEFAULT 'SHOWROOM',
  car_id      INT REFERENCES public.cars(id) ON DELETE SET NULL,
  date        DATE NOT NULL DEFAULT CURRENT_DATE,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_expenses_type   ON public.expenses(type);
CREATE INDEX IF NOT EXISTS idx_expenses_car_id ON public.expenses(car_id);
CREATE INDEX IF NOT EXISTS idx_expenses_date   ON public.expenses(date);


-- ----------------------------------------------------------------------------
-- 2.16 cash_transactions (Caisse)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.cash_transactions (
  id           SERIAL PRIMARY KEY,
  reference    TEXT UNIQUE,                       -- VRS-0001 / RET-0001
  type         cash_tx_type NOT NULL DEFAULT 'DEPOSIT',
  client_id    INT REFERENCES public.clients(id) ON DELETE SET NULL,
  client_name  TEXT,
  client_phone TEXT,
  amount       NUMERIC(12,2) NOT NULL DEFAULT 0,
  description  TEXT,
  date         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_at   TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_cash_transactions_type ON public.cash_transactions(type);
CREATE INDEX IF NOT EXISTS idx_cash_transactions_date ON public.cash_transactions(date);

CREATE OR REPLACE FUNCTION public.set_cash_transaction_reference()
RETURNS TRIGGER LANGUAGE plpgsql AS $fn$
BEGIN
  IF NEW.reference IS NULL THEN
    NEW.reference := CASE WHEN NEW.type = 'WITHDRAWAL' THEN 'RET-' ELSE 'VRS-' END
                     || LPAD(NEW.id::text, 4, '0');
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_cash_transaction_reference ON public.cash_transactions;
CREATE TRIGGER trg_cash_transaction_reference
  BEFORE INSERT ON public.cash_transactions
  FOR EACH ROW EXECUTE FUNCTION public.set_cash_transaction_reference();


-- ----------------------------------------------------------------------------
-- 2.17 special_offers + website_reservations (site web)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.special_offers (
  id            SERIAL PRIMARY KEY,
  car_id        INT NOT NULL REFERENCES public.cars(id) ON DELETE CASCADE,
  special_price NUMERIC(12,2) NOT NULL DEFAULT 0,
  old_price     NUMERIC(12,2),
  start_date    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  end_date      TIMESTAMPTZ NOT NULL,
  created_at    TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.website_reservations (
  id           SERIAL PRIMARY KEY,
  car_id       INT NOT NULL REFERENCES public.cars(id) ON DELETE CASCADE,
  client_name  TEXT NOT NULL,
  client_phone TEXT NOT NULL,
  status       reservation_status DEFAULT 'PENDING',
  created_at   TIMESTAMPTZ DEFAULT NOW()
);


-- ----------------------------------------------------------------------------
-- 2.18 email_logs - printing templates emailed to a client through Brevo
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.email_logs (
  id          SERIAL PRIMARY KEY,
  sale_id     INT REFERENCES public.sales(id) ON DELETE SET NULL,
  purchase_id INT REFERENCES public.purchases(id) ON DELETE SET NULL,
  client_id   INT REFERENCES public.clients(id) ON DELETE SET NULL,
  to_email    TEXT NOT NULL,
  subject     TEXT,
  templates   JSONB DEFAULT '[]'::jsonb,          -- ["facture-finale","bon-versement"]
  lang        TEXT DEFAULT 'fr',
  status      TEXT DEFAULT 'SENT',                -- SENT | FAILED
  error       TEXT,
  provider_id TEXT,                               -- Brevo messageId
  sent_at     TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_email_logs_sale_id ON public.email_logs(sale_id);


-- ============================================================================
-- 3. VIEWS
-- ============================================================================

-- Full vehicle view: last purchase + last sale + counterparties
CREATE OR REPLACE VIEW public.v_cars_full AS
SELECT
  c.*,
  p.id                     AS purchase_id,
  p.reference              AS purchase_reference,
  p.source_type,
  p.client_id              AS owner_client_id,
  p.purchase_price,
  p.selling_price,
  p.amount_paid            AS purchase_amount_paid,
  p.amount_rest            AS purchase_amount_rest,
  p.date                   AS purchase_date,
  sl.id                    AS sale_id,
  sl.client_id             AS buyer_client_id,
  sl.sale_type,
  sl.total_after_reduction AS sale_total,
  sl.showroom_share,
  sl.amount_paid           AS sale_amount_paid,
  sl.amount_rest           AS sale_amount_rest,
  cl.first_name            AS buyer_first_name,
  cl.last_name             AS buyer_last_name,
  cl.phone_primary         AS buyer_phone,
  COALESCE(ex.total, 0)    AS car_expenses_total
FROM public.cars c
LEFT JOIN LATERAL (
  SELECT * FROM public.purchases WHERE car_id = c.id ORDER BY created_at DESC LIMIT 1
) p ON true
LEFT JOIN LATERAL (
  SELECT * FROM public.sales WHERE car_id = c.id ORDER BY created_at DESC LIMIT 1
) sl ON true
LEFT JOIN public.clients cl ON cl.id = sl.client_id
LEFT JOIN LATERAL (
  SELECT SUM(amount) AS total FROM public.expenses
   WHERE car_id = c.id AND type = 'CAR'
) ex ON true;


-- Sales of client-owned vehicles still waiting for an owner settlement.
-- This is the single source of truth behind the "Reglement" alerts.
CREATE OR REPLACE VIEW public.v_pending_settlements AS
SELECT
  sl.id                                       AS sale_id,
  sl.reference                                AS sale_reference,
  sl.date                                     AS sale_date,
  sl.total_after_reduction                    AS sale_price,
  COALESCE(sl.showroom_share, 0)              AS showroom_share,
  p.id                                        AS purchase_id,
  p.client_id                                 AS client_id,
  c.id                                        AS car_id,
  c.brand, c.model, c.plate, c.images,
  cl.first_name, cl.last_name, cl.phone_primary,
  COALESCE(ex.total, 0)                       AS expenses_total,
  sl.total_after_reduction
    - COALESCE(sl.showroom_share, 0)
    - COALESCE(ex.total, 0)                   AS owner_amount
FROM public.sales sl
JOIN public.cars c            ON c.id = sl.car_id
JOIN public.purchases p       ON p.car_id = c.id AND p.source_type = 'CLIENT'
JOIN public.clients cl        ON cl.id = p.client_id
LEFT JOIN LATERAL (
  SELECT SUM(amount) AS total FROM public.expenses
   WHERE car_id = c.id AND type = 'CAR'
) ex ON true
WHERE NOT EXISTS (
  SELECT 1 FROM public.client_settlements st WHERE st.sale_id = sl.id
);


-- Dashboard KPIs
CREATE OR REPLACE VIEW public.v_dashboard_kpis AS
SELECT
  (SELECT COUNT(*) FROM public.cars WHERE status = 'AVAILABLE')            AS cars_in_stock,
  (SELECT COUNT(*) FROM public.cars WHERE status = 'SOLD')                 AS cars_sold,
  (SELECT COUNT(*) FROM public.cars WHERE status = 'RESERVED')             AS cars_reserved,
  (SELECT COALESCE(SUM(total_after_reduction), 0) FROM public.sales
     WHERE date >= date_trunc('month', NOW()))                             AS revenue_month,
  (SELECT COALESCE(SUM(amount_rest), 0) FROM public.sales
     WHERE amount_rest > 0)                                                AS client_debts,
  (SELECT COALESCE(SUM(amount_rest), 0) FROM public.purchases
     WHERE amount_rest > 0)                                                AS purchase_debts,
  (SELECT COALESCE(SUM(amount), 0) FROM public.expenses
     WHERE date >= date_trunc('month', CURRENT_DATE)::date)                AS expenses_month,
  (SELECT COUNT(*) FROM public.v_pending_settlements)                      AS pending_settlements;


-- Views run with the privileges of the CALLER, so the row level security of
-- part 2 applies to them as well, and no view is readable anonymously.
-- (security_invoker needs PostgreSQL 15+; on an older server the REVOKE below
--  is what keeps the views out of anonymous reach.)
DO $sec$
BEGIN
  ALTER VIEW public.v_cars_full           SET (security_invoker = true);
  ALTER VIEW public.v_pending_settlements SET (security_invoker = true);
  ALTER VIEW public.v_dashboard_kpis      SET (security_invoker = true);
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'security_invoker not supported on this server, skipped';
END
$sec$;

REVOKE ALL ON public.v_cars_full           FROM anon;
REVOKE ALL ON public.v_pending_settlements FROM anon;
REVOKE ALL ON public.v_dashboard_kpis      FROM anon;

GRANT SELECT ON public.v_cars_full           TO authenticated;
GRANT SELECT ON public.v_pending_settlements TO authenticated;
GRANT SELECT ON public.v_dashboard_kpis      TO authenticated;


-- ============================================================================
-- 4. MAINTENANCE - backfill values for an existing database
-- ============================================================================
UPDATE public.cars c
   SET price = p.selling_price
  FROM public.purchases p
 WHERE p.car_id = c.id
   AND COALESCE(c.price, 0) = 0
   AND COALESCE(p.selling_price, 0) > 0;

UPDATE public.purchases SET entry_number = id::text WHERE entry_number IS NULL;
UPDATE public.sale_payments SET reference = 'REG-' || LPAD(id::text, 4, '0') WHERE reference IS NULL;

-- Sales recorded before the down payment became a payment row: recreate it so
-- the totals stay right the next time a payment is added.
INSERT INTO public.sale_payments (sale_id, car_id, amount, is_initial, date, description, payment_method)
SELECT s.id, s.car_id, s.amount_paid, true, s.date, 'Versement initial', s.payment_method
  FROM public.sales s
 WHERE COALESCE(s.amount_paid, 0) > 0
   AND NOT EXISTS (SELECT 1 FROM public.sale_payments p WHERE p.sale_id = s.id);

-- ============================================================================
-- END OF PART 1 - continue with 02_security.sql
-- ============================================================================


-- ############################################################################
-- FILE: sql/02_security.sql
-- ############################################################################

-- ============================================================================
--  ALTECH SHOWROOM - SECURITY  (part 2/3 : auth, permissions, RLS)
--  Run AFTER 01_schema.sql. Idempotent.
--
--  Model
--  -----
--  * An ADMIN is an auth.users account with a row in public.users (role='admin').
--    Admins can do everything.
--  * A WORKER is an auth.users account linked to public.workers.auth_id.
--    A worker only sees the interfaces and the button-actions granted by the
--    permission map of its role (public.worker_roles.permissions), and the SAME
--    map is enforced here at the database level, so a worker cannot reach data
--    through the API that the interface hides from him.
--  * ANON (public website visitors) can read the catalogue and post a
--    reservation, nothing else.
-- ============================================================================


-- ============================================================================
-- 1. HELPER FUNCTIONS  (SECURITY DEFINER = no RLS recursion)
-- ============================================================================

-- Is the caller an administrator?
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  SELECT EXISTS (
    SELECT 1 FROM public.users u
     WHERE u.auth_id = auth.uid() AND u.role = 'admin'
  );
$fn$;

-- The worker row of the caller (NULL for an admin).
CREATE OR REPLACE FUNCTION public.my_worker_id()
RETURNS INT
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  SELECT w.id FROM public.workers w WHERE w.auth_id = auth.uid() LIMIT 1;
$fn$;

CREATE OR REPLACE FUNCTION public.my_role_id()
RETURNS INT
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  SELECT w.role_id FROM public.workers w WHERE w.auth_id = auth.uid() LIMIT 1;
$fn$;

-- The permission map of the caller.
CREATE OR REPLACE FUNCTION public.my_permissions()
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  SELECT COALESCE(r.permissions, '{}'::jsonb)
    FROM public.workers w
    LEFT JOIN public.worker_roles r ON r.id = w.role_id
   WHERE w.auth_id = auth.uid()
   LIMIT 1;
$fn$;

-- Does the caller hold <action> on <section>?  Admins always do.
CREATE OR REPLACE FUNCTION public.has_perm(p_section TEXT, p_action TEXT)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  SELECT public.is_admin()
      OR COALESCE((public.my_permissions() -> p_section ->> p_action)::boolean, false);
$fn$;

-- Same, for a list of sections (any one of them is enough).
CREATE OR REPLACE FUNCTION public.has_any_perm(p_sections TEXT[], p_action TEXT)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  SELECT public.is_admin()
      OR EXISTS (
        SELECT 1 FROM unnest(p_sections) AS s(section)
         WHERE COALESCE((public.my_permissions() -> s.section ->> p_action)::boolean, false)
      );
$fn$;

-- Used by the login page to show / hide "Creer un compte administrateur".
-- Callable without being signed in.
CREATE OR REPLACE FUNCTION public.admin_exists()
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.users WHERE role = 'admin');
$fn$;

GRANT EXECUTE ON FUNCTION public.admin_exists()          TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.is_admin()              TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_permissions()        TO authenticated;
GRANT EXECUTE ON FUNCTION public.has_perm(TEXT, TEXT)    TO authenticated;
GRANT EXECUTE ON FUNCTION public.has_any_perm(TEXT[], TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_worker_id()          TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_role_id()            TO authenticated;


-- ============================================================================
-- 2. SIGN-UP TRIGGER
--    The app calls supabase.auth.signUp(..., { data: { kind, full_name,
--    username } }). kind='admin' creates the public.users row server-side
--    (SECURITY DEFINER bypasses RLS), so it works even with email confirmation.
--    kind='worker' is ignored here: the workers row is written by the admin
--    who creates the employee, and carries the auth_id returned by signUp.
-- ============================================================================
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
BEGIN
  IF (NEW.raw_user_meta_data ->> 'kind') = 'admin' THEN
    BEGIN
      INSERT INTO public.users (auth_id, full_name, username, email, role)
      VALUES (
        NEW.id,
        COALESCE(NEW.raw_user_meta_data ->> 'full_name', ''),
        COALESCE(NEW.raw_user_meta_data ->> 'username', split_part(NEW.email, '@', 1)),
        NEW.email,
        'admin'
      )
      ON CONFLICT (auth_id) DO NOTHING;
    EXCEPTION WHEN unique_violation THEN
      NULL;   -- username / email already taken: the client reconciles the row
    END;
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();


-- ============================================================================
-- 3. ROW LEVEL SECURITY
-- ============================================================================

-- 3.1 Enable RLS everywhere -------------------------------------------------
DO $rls$
DECLARE
  t   TEXT;
  pol TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'users','settings','clients','worker_roles','workers',
    'worker_payments','worker_advances','worker_absences','cars',
    'car_document_types','car_documents','car_colors','car_years',
    'purchases','purchase_payments',
    'sales','sale_payments','client_settlements','expenses','cash_transactions',
    'special_offers','website_reservations','email_logs'
  ]
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    -- drop every previously created policy on the table so this file can be
    -- re-run after the permission model changes
    FOR pol IN
      SELECT policyname FROM pg_policies WHERE schemaname = 'public' AND tablename = t
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', pol, t);
    END LOOP;
  END LOOP;
END
$rls$;


-- 3.2 users -----------------------------------------------------------------
-- Every account may read / create / update ONLY its own profile row.
CREATE POLICY "users self select" ON public.users
  FOR SELECT USING (auth.uid() = auth_id OR public.is_admin());
CREATE POLICY "users self insert" ON public.users
  FOR INSERT WITH CHECK (auth.uid() = auth_id);
CREATE POLICY "users self update" ON public.users
  FOR UPDATE USING (auth.uid() = auth_id) WITH CHECK (auth.uid() = auth_id);


-- 3.3 A worker must always be able to read its OWN row and its OWN role,
--     otherwise it could never load its permission map at login.
CREATE POLICY "workers read own row" ON public.workers
  FOR SELECT USING (auth_id = auth.uid());
CREATE POLICY "worker_roles read own role" ON public.worker_roles
  FOR SELECT USING (id = public.my_role_id());


-- 3.4 Permission-driven policies -------------------------------------------
-- For each table: which permission sections unlock view / create / edit /
-- delete. Any one section of the list is enough (a purchase creates a car, a
-- sale reads a client, ...), which mirrors exactly what the interface does.
DO $pol$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      -- table,                 view sections,
      --                        create sections,        edit sections,          delete sections
      ('cars',                  ARRAY['showroom','purchase','pos','sales','payments','expenses','reports','dashboard','websiteSettings','websiteReservations','settlements','clients'],
                                ARRAY['purchase'],      ARRAY['showroom','purchase','pos','sales','websiteSettings'], ARRAY['purchase','showroom']),
      ('car_documents',         ARRAY['showroom','purchase','pos','sales','reports','dashboard','websiteSettings'],
                                ARRAY['purchase'],      ARRAY['purchase','showroom'], ARRAY['purchase','showroom']),
      ('car_document_types',    ARRAY['showroom','purchase','pos','sales'],
                                ARRAY['purchase'],      ARRAY['purchase'],      ARRAY['purchase']),
      ('car_colors',            ARRAY['showroom','purchase','pos','sales','websiteSettings','reports','dashboard'],
                                ARRAY['purchase','showroom'], ARRAY['purchase'], ARRAY['purchase']),
      ('car_years',             ARRAY['showroom','purchase','pos','sales','websiteSettings','reports','dashboard'],
                                ARRAY['purchase','showroom'], ARRAY['purchase'], ARRAY['purchase']),
      ('purchases',             ARRAY['purchase','showroom','pos','sales','payments','reports','dashboard','clients','settlements'],
                                ARRAY['purchase'],      ARRAY['purchase'],      ARRAY['purchase']),
      ('purchase_payments',     ARRAY['purchase','showroom','reports','dashboard'],
                                ARRAY['purchase'],      ARRAY['purchase'],      ARRAY['purchase']),
      ('sales',                 ARRAY['sales','pos','showroom','payments','reports','dashboard','clients','settlements'],
                                ARRAY['pos'],           ARRAY['sales','pos','payments'], ARRAY['sales']),
      ('sale_payments',         ARRAY['payments','sales','showroom','reports','dashboard','clients'],
                                ARRAY['payments','sales'], ARRAY['payments','sales'], ARRAY['payments','sales']),
      ('client_settlements',    ARRAY['settlements','clients','sales','reports','dashboard'],
                                ARRAY['settlements','clients'], ARRAY['settlements','clients'], ARRAY['settlements','clients']),
      ('clients',               ARRAY['clients','purchase','pos','sales','payments','caisse','reports','dashboard','settlements','showroom'],
                                ARRAY['clients','purchase','pos','caisse'], ARRAY['clients','purchase','pos','sales'], ARRAY['clients']),
      ('expenses',              ARRAY['expenses','showroom','sales','reports','dashboard','settlements'],
                                ARRAY['expenses'],      ARRAY['expenses'],      ARRAY['expenses']),
      ('cash_transactions',     ARRAY['caisse','reports','dashboard'],
                                ARRAY['caisse'],        ARRAY['caisse'],        ARRAY['caisse']),
      ('workers',               ARRAY['workers','reports','dashboard'],
                                ARRAY['workers'],       ARRAY['workers'],       ARRAY['workers']),
      ('worker_roles',          ARRAY['workers','reports','dashboard'],
                                ARRAY['workers'],       ARRAY['workers'],       ARRAY['workers']),
      ('worker_payments',       ARRAY['workers','reports','dashboard'],
                                ARRAY['workers'],       ARRAY['workers'],       ARRAY['workers']),
      ('worker_advances',       ARRAY['workers','reports','dashboard'],
                                ARRAY['workers'],       ARRAY['workers'],       ARRAY['workers']),
      ('worker_absences',       ARRAY['workers','reports','dashboard'],
                                ARRAY['workers'],       ARRAY['workers'],       ARRAY['workers']),
      ('special_offers',        ARRAY['websiteSettings','showroom','dashboard','reports'],
                                ARRAY['websiteSettings'], ARRAY['websiteSettings'], ARRAY['websiteSettings']),
      ('website_reservations',  ARRAY['websiteReservations','dashboard','reports'],
                                ARRAY['websiteReservations'], ARRAY['websiteReservations'], ARRAY['websiteReservations']),
      ('email_logs',            ARRAY['sales','purchase','clients','reports','dashboard'],
                                ARRAY['sales','purchase','clients'], ARRAY['sales'], ARRAY['sales'])
    ) AS x(tbl, sel, ins, upd, del)
  LOOP
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (public.has_any_perm(%L, %L))',
      r.tbl || ' perm select', r.tbl, r.sel, 'view');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (public.has_any_perm(%L, %L))',
      r.tbl || ' perm insert', r.tbl, r.ins, 'create');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (public.has_any_perm(%L, %L)) WITH CHECK (public.has_any_perm(%L, %L))',
      r.tbl || ' perm update', r.tbl, r.upd, 'edit', r.upd, 'edit');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (public.has_any_perm(%L, %L))',
      r.tbl || ' perm delete', r.tbl, r.del, 'delete');
  END LOOP;
END
$pol$;


-- 3.5 settings --------------------------------------------------------------
-- Readable by everyone (the login page, the printed documents and the public
-- website all need the showroom identity); written by the Parametres section.
CREATE POLICY "settings public read" ON public.settings
  FOR SELECT USING (true);
CREATE POLICY "settings write" ON public.settings
  FOR INSERT TO authenticated
  WITH CHECK (public.has_any_perm(ARRAY['settings','purchase','pos','sales','showroom','websiteSettings'], 'create'));
CREATE POLICY "settings update" ON public.settings
  FOR UPDATE TO authenticated
  USING (public.has_any_perm(ARRAY['settings','purchase','pos','sales','showroom','websiteSettings'], 'edit'))
  WITH CHECK (public.has_any_perm(ARRAY['settings','purchase','pos','sales','showroom','websiteSettings'], 'edit'));


-- 3.6 Public website (anonymous visitors) -----------------------------------
CREATE POLICY "cars public read" ON public.cars
  FOR SELECT TO anon USING (true);
CREATE POLICY "car_documents public read" ON public.car_documents
  FOR SELECT TO anon USING (true);
CREATE POLICY "car_colors public read" ON public.car_colors
  FOR SELECT TO anon USING (true);
CREATE POLICY "car_years public read" ON public.car_years
  FOR SELECT TO anon USING (true);
CREATE POLICY "special_offers public read" ON public.special_offers
  FOR SELECT TO anon USING (true);
CREATE POLICY "website_reservations public insert" ON public.website_reservations
  FOR INSERT TO anon WITH CHECK (true);


-- ============================================================================
-- 4. DEFAULT WORKER ROLES
--    Ready-to-use permission maps. An admin can fine-tune them in
--    Employes -> Permissions; the interface AND the database follow.
-- ============================================================================
INSERT INTO public.worker_roles (name, permissions) VALUES
(
  'Vendeur',
  '{
    "dashboard":   {"view":true},
    "showroom":    {"view":true},
    "pos":         {"view":true,"create":true,"print":true},
    "sales":       {"view":true,"edit":true,"print":true},
    "payments":    {"view":true,"create":true,"print":true},
    "clients":     {"view":true,"create":true,"edit":true},
    "settlements": {"view":true}
  }'::jsonb
),
(
  'Gestionnaire de stock',
  '{
    "dashboard":  {"view":true},
    "showroom":   {"view":true,"edit":true},
    "purchase":   {"view":true,"create":true,"edit":true,"print":true},
    "clients":    {"view":true,"create":true},
    "expenses":   {"view":true,"create":true,"edit":true}
  }'::jsonb
),
(
  'Comptable',
  '{
    "dashboard":   {"view":true},
    "showroom":    {"view":true},
    "purchase":    {"view":true,"print":true},
    "sales":       {"view":true,"print":true},
    "payments":    {"view":true,"create":true,"print":true},
    "settlements": {"view":true,"create":true,"print":true},
    "caisse":      {"view":true,"create":true,"edit":true,"print":true},
    "expenses":    {"view":true,"create":true,"edit":true,"delete":true,"print":true},
    "clients":     {"view":true},
    "reports":     {"view":true,"print":true}
  }'::jsonb
)
ON CONFLICT (name) DO NOTHING;


-- ============================================================================
-- END OF PART 2 - continue with 03_storage.sql
-- ============================================================================


-- ############################################################################
-- FILE: sql/03_storage.sql
-- ############################################################################

-- ============================================================================
--  ALTECH SHOWROOM - STORAGE  (part 3/3 : buckets used to save & display images)
--  Run AFTER 02_security.sql. Idempotent.
--
--  Buckets (all public-read so an <img src="..."> works everywhere):
--
--   car-images     cars.images (JSONB array of full public URLs)
--                  path: car-images/{car_id}/{uuid}.jpg
--                  shown in: Showroom, Achats, POS, Ventes, Rapports, site web
--
--   car-documents  car_documents.doc_url
--                  path: car-documents/{car_id}/{uuid}.(jpg|pdf)
--                  shown in: Achats (fiche vehicule), Showroom detail
--
--   client-photos  clients.photo_url
--                  path: client-photos/{client_id}/{uuid}.jpg
--                  shown in: Clients, POS, Ventes, documents imprimes
--
--   showroom-logo  settings.logo_url
--                  path: showroom-logo/logo-{timestamp}.png
--                  shown in: login, sidebar, site web, EVERY printed template
--
--  After uploading:
--    const { data } = await supabase.storage.from(bucket).upload(path, file)
--    const { data: { publicUrl } } = supabase.storage.from(bucket).getPublicUrl(data.path)
--    // publicUrl is what gets stored in the column above
-- ============================================================================


-- ============================================================================
-- 1. BUCKETS
-- ============================================================================
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  ('car-images',    'car-images',    true, 15728640,
     ARRAY['image/jpeg','image/jpg','image/png','image/webp','image/gif','image/avif']),
  ('car-documents', 'car-documents', true, 20971520,
     ARRAY['image/jpeg','image/jpg','image/png','image/webp','image/gif','application/pdf']),
  ('client-photos', 'client-photos', true, 10485760,
     ARRAY['image/jpeg','image/jpg','image/png','image/webp']),
  ('showroom-logo', 'showroom-logo', true, 10485760,
     ARRAY['image/jpeg','image/jpg','image/png','image/webp','image/svg+xml'])
ON CONFLICT (id) DO UPDATE
  SET public             = EXCLUDED.public,
      file_size_limit    = EXCLUDED.file_size_limit,
      allowed_mime_types = EXCLUDED.allowed_mime_types;


-- ============================================================================
-- 2. POLICIES - public read, authenticated write
-- ============================================================================
DROP POLICY IF EXISTS "app storage public read"  ON storage.objects;
DROP POLICY IF EXISTS "app storage auth insert"  ON storage.objects;
DROP POLICY IF EXISTS "app storage auth update"  ON storage.objects;
DROP POLICY IF EXISTS "app storage auth delete"  ON storage.objects;
-- older per-bucket policies from a previous install
DROP POLICY IF EXISTS "car-images: public read"    ON storage.objects;
DROP POLICY IF EXISTS "car-images: auth insert"    ON storage.objects;
DROP POLICY IF EXISTS "car-images: auth update"    ON storage.objects;
DROP POLICY IF EXISTS "car-images: auth delete"    ON storage.objects;
DROP POLICY IF EXISTS "car-documents: public read" ON storage.objects;
DROP POLICY IF EXISTS "car-documents: auth insert" ON storage.objects;
DROP POLICY IF EXISTS "car-documents: auth update" ON storage.objects;
DROP POLICY IF EXISTS "car-documents: auth delete" ON storage.objects;
DROP POLICY IF EXISTS "client-photos: public read" ON storage.objects;
DROP POLICY IF EXISTS "client-photos: auth insert" ON storage.objects;
DROP POLICY IF EXISTS "client-photos: auth update" ON storage.objects;
DROP POLICY IF EXISTS "client-photos: auth delete" ON storage.objects;
DROP POLICY IF EXISTS "showroom-logo: public read" ON storage.objects;
DROP POLICY IF EXISTS "showroom-logo: auth insert" ON storage.objects;
DROP POLICY IF EXISTS "showroom-logo: auth update" ON storage.objects;
DROP POLICY IF EXISTS "showroom-logo: auth delete" ON storage.objects;

CREATE POLICY "app storage public read" ON storage.objects
  FOR SELECT
  USING (bucket_id IN ('car-images','car-documents','client-photos','showroom-logo'));

CREATE POLICY "app storage auth insert" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (bucket_id IN ('car-images','car-documents','client-photos','showroom-logo')
              AND auth.uid() IS NOT NULL);

CREATE POLICY "app storage auth update" ON storage.objects
  FOR UPDATE TO authenticated
  USING (bucket_id IN ('car-images','car-documents','client-photos','showroom-logo')
         AND auth.uid() IS NOT NULL)
  WITH CHECK (bucket_id IN ('car-images','car-documents','client-photos','showroom-logo')
              AND auth.uid() IS NOT NULL);

CREATE POLICY "app storage auth delete" ON storage.objects
  FOR DELETE TO authenticated
  USING (bucket_id IN ('car-images','car-documents','client-photos','showroom-logo')
         AND auth.uid() IS NOT NULL);


-- ============================================================================
-- 3. HELPER - build a public URL from a bucket + path
-- ============================================================================
CREATE OR REPLACE FUNCTION public.storage_url(bucket TEXT, path TEXT)
RETURNS TEXT LANGUAGE sql IMMUTABLE AS $fn$
  SELECT 'https://gnxqbuvhzdsptebpygou.supabase.co/storage/v1/object/public/'
         || bucket || '/' || path;
$fn$;


-- ============================================================================
-- DONE - the database is ready.
--
--  Next steps
--  ----------
--  1. Authentication -> Providers -> Email -> turn OFF "Confirm email".
--  2. Open the application login page and click
--     "Creer un compte administrateur" (the button disappears for good once an
--     administrator exists).
--  3. Log in, then fill Parametres -> Showroom (name, logo, RC / NIF / NIS /
--     ART, address, phone) - every printed document reads it from there.
--  4. Employes -> create a role, tick its permissions, then create the worker
--     with "Activer un compte d'acces" so he can sign in with his own email.
-- ============================================================================


-- ############################################################################
-- FILE: sql/04_update_2026_09.sql
-- ############################################################################

-- ============================================================================
-- ALTECH SHOWROOM — MIGRATION 04  (September 2026)
--
-- Run this file ONCE on an existing database, after 01_schema.sql,
-- 02_security.sql and 03_storage.sql.
-- (A brand new database gets all of this from 01/02 directly — those files
--  have been updated too, so running them alone is enough for a fresh install.)
--
-- What it does
--   1. Reference tables for the vehicle COLOUR and the vehicle YEAR, so the
--      purchase form can offer a list and let the user create a new entry.
--   2. Removes the SUPPLIERS ("Fournisseurs") feature entirely: the table, the
--      purchases.supplier_id column, the SUPPLIER source type, the related RLS
--      policies and the "suppliers" key of every worker role.
--      Purchases that came from a supplier become SHOWROOM purchases (their
--      amounts, payments and debts are preserved untouched).
--   3. Rebuilds the three views that depended on the above.
--
-- The whole file is transactional: if a statement fails nothing is applied.
-- ============================================================================


-- ============================================================================
-- PART A — enum surgery (must run OUTSIDE the main transaction block below,
--          PostgreSQL forbids using a new enum value in the same transaction
--          that created it). Executed first, on its own.
-- ============================================================================

-- A.1  Any purchase still attached to a supplier becomes a showroom purchase.
--      Guarded so the file stays safe to re-run once 'SUPPLIER' is gone.
DO $mig$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_enum e
      JOIN pg_type t ON t.oid = e.enumtypid
     WHERE t.typname = 'source_type' AND e.enumlabel = 'SUPPLIER'
  ) THEN
    EXECUTE $q$UPDATE public.purchases
                  SET source_type = 'SHOWROOM'
                WHERE source_type::text = 'SUPPLIER'$q$;
  END IF;
END
$mig$;


BEGIN;

-- ============================================================================
-- PART B — drop the views that depend on suppliers / source_type
-- ============================================================================
DROP VIEW IF EXISTS public.v_dashboard_kpis;
DROP VIEW IF EXISTS public.v_pending_settlements;
DROP VIEW IF EXISTS public.v_cars_full;


-- ============================================================================
-- PART C — remove the suppliers feature
-- ============================================================================

-- C.1  the foreign key column on purchases
DROP INDEX IF EXISTS public.idx_purchases_supplier_id;
ALTER TABLE public.purchases DROP COLUMN IF EXISTS supplier_id;

-- C.2  the table itself (CASCADE also drops its RLS policies and triggers)
DROP TABLE IF EXISTS public.suppliers CASCADE;
DROP FUNCTION IF EXISTS public.set_supplier_code() CASCADE;

-- C.3  rebuild source_type without the 'SUPPLIER' value
DO $enum$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_enum e
      JOIN pg_type t ON t.oid = e.enumtypid
     WHERE t.typname = 'source_type' AND e.enumlabel = 'SUPPLIER'
  ) THEN
    ALTER TABLE public.purchases ALTER COLUMN source_type DROP DEFAULT;
    ALTER TYPE public.source_type RENAME TO source_type_old;
    CREATE TYPE public.source_type AS ENUM ('CLIENT', 'SHOWROOM');
    ALTER TABLE public.purchases
      ALTER COLUMN source_type TYPE public.source_type
      USING source_type::text::public.source_type;
    DROP TYPE public.source_type_old;
  END IF;
  ALTER TABLE public.purchases ALTER COLUMN source_type SET DEFAULT 'SHOWROOM';
END
$enum$;

-- C.4  strip the "suppliers" section from every worker permission map
UPDATE public.worker_roles
   SET permissions = permissions - 'suppliers'
 WHERE permissions ? 'suppliers';


-- ============================================================================
-- PART D — vehicle colour & year reference tables
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.car_colors (
  id         SERIAL PRIMARY KEY,
  name       TEXT UNIQUE NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.car_years (
  id         SERIAL PRIMARY KEY,
  year       INT UNIQUE NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_car_years_year ON public.car_years(year DESC);

-- D.1  starter colours
INSERT INTO public.car_colors (name) VALUES
  ('Blanc'), ('Noir'), ('Gris'), ('Gris métallisé'), ('Argent'), ('Bleu'),
  ('Bleu nuit'), ('Rouge'), ('Bordeaux'), ('Vert'), ('Beige'), ('Marron'),
  ('Orange'), ('Jaune'), ('Doré')
ON CONFLICT (name) DO NOTHING;

-- D.2  colours already used by the existing fleet
INSERT INTO public.car_colors (name)
SELECT DISTINCT btrim(color)
  FROM public.cars
 WHERE color IS NOT NULL AND btrim(color) <> ''
ON CONFLICT (name) DO NOTHING;

-- D.3  a sensible range of years + every year already used by the fleet
INSERT INTO public.car_years (year)
SELECT g FROM generate_series(1990, EXTRACT(YEAR FROM NOW())::int + 1) AS g
ON CONFLICT (year) DO NOTHING;

INSERT INTO public.car_years (year)
SELECT DISTINCT year FROM public.cars WHERE year IS NOT NULL AND year > 1900
ON CONFLICT (year) DO NOTHING;


-- ============================================================================
-- PART E — rebuild the views (identical to before, minus every supplier field)
-- ============================================================================

CREATE OR REPLACE VIEW public.v_cars_full AS
SELECT
  c.*,
  p.id                     AS purchase_id,
  p.reference              AS purchase_reference,
  p.source_type,
  p.client_id              AS owner_client_id,
  p.purchase_price,
  p.selling_price,
  p.amount_paid            AS purchase_amount_paid,
  p.amount_rest            AS purchase_amount_rest,
  p.date                   AS purchase_date,
  sl.id                    AS sale_id,
  sl.client_id             AS buyer_client_id,
  sl.sale_type,
  sl.total_after_reduction AS sale_total,
  sl.showroom_share,
  sl.amount_paid           AS sale_amount_paid,
  sl.amount_rest           AS sale_amount_rest,
  cl.first_name            AS buyer_first_name,
  cl.last_name             AS buyer_last_name,
  cl.phone_primary         AS buyer_phone,
  COALESCE(ex.total, 0)    AS car_expenses_total
FROM public.cars c
LEFT JOIN LATERAL (
  SELECT * FROM public.purchases WHERE car_id = c.id ORDER BY created_at DESC LIMIT 1
) p ON true
LEFT JOIN LATERAL (
  SELECT * FROM public.sales WHERE car_id = c.id ORDER BY created_at DESC LIMIT 1
) sl ON true
LEFT JOIN public.clients cl ON cl.id = sl.client_id
LEFT JOIN LATERAL (
  SELECT SUM(amount) AS total FROM public.expenses
   WHERE car_id = c.id AND type = 'CAR'
) ex ON true;


CREATE OR REPLACE VIEW public.v_pending_settlements AS
SELECT
  sl.id                                       AS sale_id,
  sl.reference                                AS sale_reference,
  sl.date                                     AS sale_date,
  sl.total_after_reduction                    AS sale_price,
  COALESCE(sl.showroom_share, 0)              AS showroom_share,
  p.id                                        AS purchase_id,
  p.client_id                                 AS client_id,
  c.id                                        AS car_id,
  c.brand, c.model, c.plate, c.images,
  cl.first_name, cl.last_name, cl.phone_primary,
  COALESCE(ex.total, 0)                       AS expenses_total,
  sl.total_after_reduction
    - COALESCE(sl.showroom_share, 0)
    - COALESCE(ex.total, 0)                   AS owner_amount
FROM public.sales sl
JOIN public.cars c            ON c.id = sl.car_id
JOIN public.purchases p       ON p.car_id = c.id AND p.source_type = 'CLIENT'
JOIN public.clients cl        ON cl.id = p.client_id
LEFT JOIN LATERAL (
  SELECT SUM(amount) AS total FROM public.expenses
   WHERE car_id = c.id AND type = 'CAR'
) ex ON true
WHERE NOT EXISTS (
  SELECT 1 FROM public.client_settlements st WHERE st.sale_id = sl.id
);


CREATE OR REPLACE VIEW public.v_dashboard_kpis AS
SELECT
  (SELECT COUNT(*) FROM public.cars WHERE status = 'AVAILABLE')            AS cars_in_stock,
  (SELECT COUNT(*) FROM public.cars WHERE status = 'SOLD')                 AS cars_sold,
  (SELECT COUNT(*) FROM public.cars WHERE status = 'RESERVED')             AS cars_reserved,
  (SELECT COALESCE(SUM(total_after_reduction), 0) FROM public.sales
     WHERE date >= date_trunc('month', NOW()))                             AS revenue_month,
  (SELECT COALESCE(SUM(amount_rest), 0) FROM public.sales
     WHERE amount_rest > 0)                                                AS client_debts,
  (SELECT COALESCE(SUM(amount_rest), 0) FROM public.purchases
     WHERE amount_rest > 0)                                                AS purchase_debts,
  (SELECT COALESCE(SUM(amount), 0) FROM public.expenses
     WHERE date >= date_trunc('month', CURRENT_DATE)::date)                AS expenses_month,
  (SELECT COUNT(*) FROM public.v_pending_settlements)                      AS pending_settlements;

COMMIT;


-- ============================================================================
-- PART F — security for the two new tables (outside the transaction so a
--          re-run is idempotent even if a policy already exists)
-- ============================================================================

ALTER TABLE public.car_colors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.car_years  ENABLE ROW LEVEL SECURITY;

DO $newpol$
DECLARE
  r   RECORD;
  pol TEXT;
BEGIN
  FOREACH pol IN ARRAY ARRAY['car_colors', 'car_years'] LOOP
    FOR r IN SELECT policyname FROM pg_policies
              WHERE schemaname = 'public' AND tablename = pol
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', r.policyname, pol);
    END LOOP;
  END LOOP;

  FOR r IN
    SELECT * FROM (VALUES
      ('car_colors', ARRAY['showroom','purchase','pos','sales','websiteSettings','reports','dashboard'],
                     ARRAY['purchase','showroom'], ARRAY['purchase'], ARRAY['purchase']),
      ('car_years',  ARRAY['showroom','purchase','pos','sales','websiteSettings','reports','dashboard'],
                     ARRAY['purchase','showroom'], ARRAY['purchase'], ARRAY['purchase'])
    ) AS x(tbl, sel, ins, upd, del)
  LOOP
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (public.has_any_perm(%L, %L))',
      r.tbl || ' perm select', r.tbl, r.sel, 'view');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (public.has_any_perm(%L, %L))',
      r.tbl || ' perm insert', r.tbl, r.ins, 'create');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (public.has_any_perm(%L, %L)) WITH CHECK (public.has_any_perm(%L, %L))',
      r.tbl || ' perm update', r.tbl, r.upd, 'edit', r.upd, 'edit');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (public.has_any_perm(%L, %L))',
      r.tbl || ' perm delete', r.tbl, r.del, 'delete');
  END LOOP;
END
$newpol$;

-- The public website filters the catalogue by colour / year.
CREATE POLICY "car_colors public read" ON public.car_colors FOR SELECT TO anon USING (true);
CREATE POLICY "car_years public read"  ON public.car_years  FOR SELECT TO anon USING (true);


-- ============================================================================
-- PART G — restore the view grants dropped along with the views
-- ============================================================================
DO $sec$
BEGIN
  ALTER VIEW public.v_cars_full           SET (security_invoker = true);
  ALTER VIEW public.v_pending_settlements SET (security_invoker = true);
  ALTER VIEW public.v_dashboard_kpis      SET (security_invoker = true);
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'security_invoker not supported on this server, skipped';
END
$sec$;

REVOKE ALL ON public.v_cars_full           FROM anon;
REVOKE ALL ON public.v_pending_settlements FROM anon;
REVOKE ALL ON public.v_dashboard_kpis      FROM anon;

GRANT SELECT ON public.v_cars_full           TO authenticated;
GRANT SELECT ON public.v_pending_settlements TO authenticated;
GRANT SELECT ON public.v_dashboard_kpis      TO authenticated;


-- ============================================================================
-- PART H — rename the application to ALTECH SHOWROOM
--          Only touches the row still carrying an old default name, so a
--          showroom that already set its own identity in Paramètres keeps it.
-- ============================================================================
UPDATE public.settings
   SET name = 'ALTECH SHOWROOM'
 WHERE name IS NULL
    OR btrim(name) = ''
    OR upper(btrim(name)) IN ('MHD AUTO', 'SHOWROOM MHD', 'FIFOU AUTO', 'PRESTIGE AUTO');

UPDATE public.settings
   SET email_sender_name = 'altech showroom'
 WHERE email_sender_name IS NULL
    OR btrim(email_sender_name) = ''
    OR lower(btrim(email_sender_name)) IN ('mhd showroom', 'fifou auto', 'prestige auto');


-- ============================================================================
-- END OF MIGRATION 04
-- ============================================================================


-- ############################################################################
-- FILE: sql/05_webp_optimization.sql
-- ############################################################################

-- ============================================================================
--  ALTECH SHOWROOM — 05 : image optimisation (WebP uploads)
--  Run AFTER 03_storage.sql. Idempotent — safe to run more than once.
--
--  Context
--  -------
--  Images are now compressed IN THE BROWSER before upload (a ~10 MB phone photo
--  becomes a ~1 MB WebP). This migration is OPTIONAL: the buckets created in
--  03_storage.sql already allow 'image/webp'. It exists only as a safety net for
--  older installs whose bucket config might predate WebP, and to (optionally)
--  tighten the per-file size limits now that uploads are small.
-- ============================================================================

-- 1. Guarantee every image bucket accepts WebP (and keeps the formats it had).
--    The uploader emits WebP for photos; PDFs (documents) and SVG (logo) still
--    pass through untouched, so those types stay in the lists below.
UPDATE storage.buckets
   SET allowed_mime_types =
         ARRAY['image/jpeg','image/jpg','image/png','image/webp','image/gif','image/avif']
 WHERE id = 'car-images';

UPDATE storage.buckets
   SET allowed_mime_types =
         ARRAY['image/jpeg','image/jpg','image/png','image/webp','image/gif','application/pdf']
 WHERE id = 'car-documents';

UPDATE storage.buckets
   SET allowed_mime_types =
         ARRAY['image/jpeg','image/jpg','image/png','image/webp']
 WHERE id = 'client-photos';

UPDATE storage.buckets
   SET allowed_mime_types =
         ARRAY['image/jpeg','image/jpg','image/png','image/webp','image/svg+xml']
 WHERE id = 'showroom-logo';

-- 2. (OPTIONAL) Tighten per-file size limits. Compression keeps uploads far
--    under these; the limits stay generous so that if in-browser compression
--    ever fails, the untouched original can still go through (fail-open).
--    Uncomment to apply.
-- UPDATE storage.buckets SET file_size_limit =  8388608 WHERE id = 'car-images';     --  8 MB
-- UPDATE storage.buckets SET file_size_limit = 20971520 WHERE id = 'car-documents';  -- 20 MB (PDFs)
-- UPDATE storage.buckets SET file_size_limit =  8388608 WHERE id = 'client-photos';  --  8 MB
-- UPDATE storage.buckets SET file_size_limit =  5242880 WHERE id = 'showroom-logo';  --  5 MB

-- ============================================================================
-- DONE.
-- ============================================================================


-- ############################################################################
-- FILE: sql/06_update_2026_09_suppliers_versements.sql
-- ############################################################################

-- ============================================================================
-- ALTECH SHOWROOM — MIGRATION 06  (September 2026)
--
-- Run this file ONCE on an existing database, after 01..05.
-- (A brand new database is already covered by 01/02; this file only adds the
--  new "suppliers" permission section and widens a few read policies so the
--  redesigned Caisse ledger can read every money movement.)
--
-- What it does — NO schema change, only security / permissions
-- ----------------------------------------------------------------------------
--   1. The versements feature reuses the existing `sale_payments` table
--      (bon number = sale id, versement number = sale_payment id, observation =
--      description, first-versement date = date). Nothing to migrate there.
--
--   2. New permission section  "suppliers"  — gates the "Gestion de
--      fournisseurs" page (owners who deposited a vehicle). It is added to the
--      row-level-security policies of the tables that page reads / writes.
--
--   3. The "clients" page now shows buyers only and the owner règlement moved
--      to the suppliers page, so the suppliers section is also allowed to
--      create / edit / delete client_settlements and to edit sales
--      (the showroom share is entered when the règlement is created).
--
--   4. The redesigned Caisse shows EVERY money movement (sales versements,
--      vehicle purchases, expenses, worker salaries, owner règlements). The
--      "caisse" section is therefore granted read access to those tables so a
--      caisse-only worker sees the full ledger. Admins already bypass RLS.
--
-- The whole file is transactional and idempotent.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- Rebuild the permission-driven policies of the affected tables, with the new
-- "suppliers" / "caisse" sections merged into the existing lists. Mirrors the
-- generator of 02_security.sql, restricted to the tables that change.
-- ----------------------------------------------------------------------------
DO $pol$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      -- table,                 view sections,
      --                        create sections,          edit sections,            delete sections
      ('cars',                  ARRAY['showroom','purchase','pos','sales','payments','expenses','reports','dashboard','websiteSettings','websiteReservations','settlements','clients','suppliers','caisse'],
                                ARRAY['purchase'],        ARRAY['showroom','purchase','pos','sales','websiteSettings'], ARRAY['purchase','showroom']),
      ('car_documents',         ARRAY['showroom','purchase','pos','sales','reports','dashboard','websiteSettings','clients','suppliers','caisse'],
                                ARRAY['purchase'],        ARRAY['purchase','showroom'], ARRAY['purchase','showroom']),
      ('purchases',             ARRAY['purchase','showroom','pos','sales','payments','reports','dashboard','clients','settlements','suppliers','caisse'],
                                ARRAY['purchase'],        ARRAY['purchase'],        ARRAY['purchase']),
      ('purchase_payments',     ARRAY['purchase','showroom','reports','dashboard','caisse'],
                                ARRAY['purchase'],        ARRAY['purchase'],        ARRAY['purchase']),
      ('sales',                 ARRAY['sales','pos','showroom','payments','reports','dashboard','clients','settlements','suppliers','caisse'],
                                ARRAY['pos'],             ARRAY['sales','pos','payments','settlements','suppliers'], ARRAY['sales']),
      ('sale_payments',         ARRAY['payments','sales','showroom','reports','dashboard','clients','suppliers','caisse'],
                                ARRAY['payments','sales'], ARRAY['payments','sales'], ARRAY['payments','sales']),
      ('client_settlements',    ARRAY['settlements','clients','sales','reports','dashboard','suppliers','caisse'],
                                ARRAY['settlements','clients','suppliers'], ARRAY['settlements','clients','suppliers'], ARRAY['settlements','clients','suppliers']),
      ('clients',               ARRAY['clients','purchase','pos','sales','payments','caisse','reports','dashboard','settlements','showroom','suppliers'],
                                ARRAY['clients','purchase','pos','caisse','suppliers'], ARRAY['clients','purchase','pos','sales','suppliers'], ARRAY['clients','suppliers']),
      ('expenses',              ARRAY['expenses','showroom','sales','reports','dashboard','settlements','suppliers','caisse'],
                                ARRAY['expenses'],        ARRAY['expenses'],        ARRAY['expenses']),
      ('worker_payments',       ARRAY['workers','reports','dashboard','caisse'],
                                ARRAY['workers'],         ARRAY['workers'],         ARRAY['workers'])
    ) AS x(tbl, sel, ins, upd, del)
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', r.tbl || ' perm select', r.tbl);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', r.tbl || ' perm insert', r.tbl);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', r.tbl || ' perm update', r.tbl);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', r.tbl || ' perm delete', r.tbl);

    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (public.has_any_perm(%L, %L))',
      r.tbl || ' perm select', r.tbl, r.sel, 'view');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (public.has_any_perm(%L, %L))',
      r.tbl || ' perm insert', r.tbl, r.ins, 'create');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (public.has_any_perm(%L, %L)) WITH CHECK (public.has_any_perm(%L, %L))',
      r.tbl || ' perm update', r.tbl, r.upd, 'edit', r.upd, 'edit');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (public.has_any_perm(%L, %L))',
      r.tbl || ' perm delete', r.tbl, r.del, 'delete');
  END LOOP;
END
$pol$;


-- ----------------------------------------------------------------------------
-- Default worker roles: a role that already manages clients now also gets the
-- same rights on the suppliers page, so nothing an existing role could do
-- disappears when clients / owners were split. Admins can fine-tune afterwards.
-- ----------------------------------------------------------------------------
UPDATE public.worker_roles
   SET permissions = jsonb_set(permissions, '{suppliers}', permissions -> 'clients')
 WHERE permissions ? 'clients'
   AND NOT (permissions ? 'suppliers');

COMMIT;

-- ============================================================================
-- END OF MIGRATION 06
-- ============================================================================


-- ############################################################################
-- FILE: sql/07_update_2026_09_phone3.sql
-- ############################################################################

-- ============================================================================
--  07 · Update 2026-09 — third showroom phone number
-- ----------------------------------------------------------------------------
--  Adds settings.phone3 so the showroom can store a second and a third phone
--  number (phone2 already existed). Both are shown on every printing template.
--
--  The Caisse header cards (Total achats / ventes / dettes / gains) and the
--  removal of the sale-form gain are frontend-only changes and need no SQL.
--
--  Safe to run more than once.
-- ============================================================================

ALTER TABLE public.settings ADD COLUMN IF NOT EXISTS phone3 TEXT;


-- ############################################################################
-- FILE: sql/08_update_2026_09_worker_account_delete.sql
-- ############################################################################

-- ============================================================================
--  08 · Update 2026-09 — deleting a worker also deletes his login account
-- ----------------------------------------------------------------------------
--  Until now "Supprimer" on the Employés page removed the row in
--  public.workers but left the account in Supabase's authentication table
--  (auth.users). The password stayed valid and the e-mail could never be
--  registered again.
--
--  auth.users is not writable from the browser with the anon key, so the
--  deletion goes through the SECURITY DEFINER function below. It:
--    1. checks the caller really holds the "workers / delete" permission
--       (an administrator always does — same rule as the RLS policies),
--    2. deletes the auth.users row of the worker, if he had one,
--    3. deletes the public.workers row,
--  all inside one transaction.
--
--  The other updates of this release (period filters + printing on the Caisse,
--  the new "Caisse" net view, the per-part printing of the Rapports page, the
--  redesigned fiche technique, the bon d'entrée without prices, the bon de
--  sortie title and the purchase form changes) are frontend-only and need no
--  SQL.
--
--  Safe to run more than once.
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.delete_worker_account(p_worker_id INT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $fn$
DECLARE
  v_auth_id UUID;
  v_deleted BOOLEAN := false;
BEGIN
  IF NOT public.has_perm('workers', 'delete') THEN
    RAISE EXCEPTION 'Permission refusée : suppression d''un employé';
  END IF;

  SELECT w.auth_id INTO v_auth_id FROM public.workers w WHERE w.id = p_worker_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Employé introuvable (id %)', p_worker_id;
  END IF;

  -- The worker row first: workers.auth_id has no FK to auth.users, so the
  -- order only matters for readability.
  DELETE FROM public.workers WHERE id = p_worker_id;

  IF v_auth_id IS NOT NULL THEN
    -- Never let an administrator delete his own session account through this
    -- path, and never touch an account that is also an admin of the app.
    IF v_auth_id = auth.uid() THEN
      RAISE EXCEPTION 'Impossible de supprimer votre propre compte de connexion';
    END IF;
    IF EXISTS (SELECT 1 FROM public.users u WHERE u.auth_id = v_auth_id) THEN
      RAISE EXCEPTION 'Ce compte est également un compte administrateur : supprimez-le depuis Supabase';
    END IF;

    DELETE FROM auth.users WHERE id = v_auth_id;
    v_deleted := true;
  END IF;

  RETURN jsonb_build_object(
    'workerId', p_worker_id,
    'authId', v_auth_id,
    'authDeleted', v_deleted
  );
END;
$fn$;

-- Only signed-in users may call it; the permission check above does the rest.
REVOKE ALL ON FUNCTION public.delete_worker_account(INT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.delete_worker_account(INT) TO authenticated;

COMMIT;


-- ############################################################################
-- FILE: sql/09_update_2026_09_client_types.sql
-- ############################################################################

-- ============================================================================
--  09 · Update 2026-09 — type de client : « Prestation » ou « Vente »
-- ----------------------------------------------------------------------------
--  Jusqu'ici la séparation entre les deux pages du menu — « Gestion de
--  Fournisseurs » et « Clients » — était déduite des données : un client
--  apparaissait comme fournisseur dès qu'un achat « Prestation / Dépôt client »
--  pointait sur lui. Rien ne permettait de le décider à la main, et le même
--  répertoire était proposé à l'achat et à la vente.
--
--  Cette mise à jour ajoute une colonne explicite :
--
--      clients.client_type = 'PRESTATION'  → fournisseur prestation (dépôt)
--                          = 'NORMAL'      → client de vente (par défaut)
--
--  · le formulaire d'achat ne propose (et ne crée) que des PRESTATION,
--  · le point de vente et la vente ne proposent (et ne créent) que des NORMAL,
--  · la page Clients / Fournisseurs filtre sur cette colonne et permet de
--    changer le type d'un client existant.
--
--  PARTIE A crée la colonne, PARTIE B reprend l'historique.
--  Le script est rejouable sans risque.
-- ============================================================================

BEGIN;

-- ── PARTIE A · la colonne ───────────────────────────────────────────────────
ALTER TABLE public.clients
  ADD COLUMN IF NOT EXISTS client_type TEXT NOT NULL DEFAULT 'NORMAL';

-- La contrainte est (re)posée à part pour que le script reste rejouable.
ALTER TABLE public.clients DROP CONSTRAINT IF EXISTS clients_client_type_check;
ALTER TABLE public.clients
  ADD CONSTRAINT clients_client_type_check
  CHECK (client_type IN ('NORMAL', 'PRESTATION'));

-- Les listes des deux pages et les recherches filtrent toutes sur ce champ.
CREATE INDEX IF NOT EXISTS idx_clients_type ON public.clients(client_type);

COMMENT ON COLUMN public.clients.client_type IS
  'NORMAL = client de vente ; PRESTATION = fournisseur ayant déposé un véhicule';


-- ── PARTIE B · reprise de l'historique ──────────────────────────────────────
--  Tout client déjà désigné comme propriétaire d'un véhicule déposé au
--  showroom — c'est-à-dire rattaché à au moins un achat de type
--  « Prestation / Dépôt client » (purchases.source_type = 'CLIENT') — devient
--  un fournisseur prestation.
UPDATE public.clients c
   SET client_type = 'PRESTATION'
 WHERE c.client_type <> 'PRESTATION'
   AND EXISTS (
         SELECT 1
           FROM public.purchases p
          WHERE p.client_id  = c.id
            AND p.source_type = 'CLIENT'
       );

-- Tous les autres restent des clients de vente.
UPDATE public.clients SET client_type = 'NORMAL' WHERE client_type IS NULL;

COMMIT;


-- ── Vérification (facultatif) ───────────────────────────────────────────────
-- SELECT client_type, COUNT(*) FROM public.clients GROUP BY client_type;


-- ############################################################################
-- FILE: sql/10_update_2026_09_stats_reset_caisse_edit.sql
-- ############################################################################

-- ============================================================================
--  10 · Update 2026-09 — période des statistiques, recherche par châssis,
--       modification de chaque ligne de la Caisse
-- ----------------------------------------------------------------------------
--  Run ONCE on an existing database, after 01..09. Idempotent + transactional.
--
--  PARTIE A · settings.stats_reset
--      Le tableau de bord remet ses cartes de statistiques à 0 au début de
--      chaque période choisie par l'utilisateur :
--        { "period": "NEVER"|"DAY"|"WEEK"|"MONTH"|"QUARTER"|"YEAR"|"CUSTOM",
--          "customFrom": "YYYY-MM-DD" | null }
--
--  PARTIE B · index sur cars.vin
--      La recherche de véhicule (nouvelle dépense) cherche aussi par N° de
--      châssis.
--
--  PARTIE C · droits de modification
--      · La Caisse permet de modifier chaque ligne (versement de vente, achat,
--        dépense, salaire, règlement propriétaire, bénéfice). La section
--        « caisse » reçoit donc le droit edit sur ces tables.
--      · Modifier une vente ou une dépense de véhicule recalcule le règlement
--        propriétaire lié (et la part showroom de la vente) : les sections
--        « sales » et « expenses » reçoivent le droit edit sur
--        client_settlements, et « expenses » sur sales.
--      Les listes view / create / delete sont reprises telles quelles de 06.
-- ============================================================================

BEGIN;

-- ── PARTIE A ────────────────────────────────────────────────────────────────
ALTER TABLE public.settings
  ADD COLUMN IF NOT EXISTS stats_reset JSONB NOT NULL
  DEFAULT '{"period": "NEVER", "customFrom": null}'::jsonb;

COMMENT ON COLUMN public.settings.stats_reset IS
  'Période de remise à zéro des statistiques du tableau de bord';


-- ── PARTIE B ────────────────────────────────────────────────────────────────
CREATE INDEX IF NOT EXISTS idx_cars_vin ON public.cars(vin);


-- ── PARTIE C ────────────────────────────────────────────────────────────────
DO $pol$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      -- table,                 view sections,
      --                        create sections,          edit sections,            delete sections
      ('purchases',             ARRAY['purchase','showroom','pos','sales','payments','reports','dashboard','clients','settlements','suppliers','caisse'],
                                ARRAY['purchase'],        ARRAY['purchase','caisse'], ARRAY['purchase']),
      ('sales',                 ARRAY['sales','pos','showroom','payments','reports','dashboard','clients','settlements','suppliers','caisse'],
                                ARRAY['pos'],             ARRAY['sales','pos','payments','settlements','suppliers','caisse','expenses'], ARRAY['sales']),
      ('sale_payments',         ARRAY['payments','sales','showroom','reports','dashboard','clients','suppliers','caisse'],
                                ARRAY['payments','sales'], ARRAY['payments','sales','caisse'], ARRAY['payments','sales']),
      ('client_settlements',    ARRAY['settlements','clients','sales','reports','dashboard','suppliers','caisse'],
                                ARRAY['settlements','clients','suppliers'],
                                ARRAY['settlements','clients','suppliers','caisse','sales','expenses'],
                                ARRAY['settlements','clients','suppliers']),
      ('expenses',              ARRAY['expenses','showroom','sales','reports','dashboard','settlements','suppliers','caisse'],
                                ARRAY['expenses'],        ARRAY['expenses','caisse'], ARRAY['expenses']),
      ('worker_payments',       ARRAY['workers','reports','dashboard','caisse'],
                                ARRAY['workers'],         ARRAY['workers','caisse'],  ARRAY['workers']),
      ('cash_transactions',     ARRAY['caisse','reports','dashboard'],
                                ARRAY['caisse'],          ARRAY['caisse'],            ARRAY['caisse'])
    ) AS x(tbl, sel, ins, upd, del)
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', r.tbl || ' perm select', r.tbl);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', r.tbl || ' perm insert', r.tbl);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', r.tbl || ' perm update', r.tbl);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', r.tbl || ' perm delete', r.tbl);

    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (public.has_any_perm(%L, %L))',
      r.tbl || ' perm select', r.tbl, r.sel, 'view');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (public.has_any_perm(%L, %L))',
      r.tbl || ' perm insert', r.tbl, r.ins, 'create');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (public.has_any_perm(%L, %L)) WITH CHECK (public.has_any_perm(%L, %L))',
      r.tbl || ' perm update', r.tbl, r.upd, 'edit', r.upd, 'edit');
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (public.has_any_perm(%L, %L))',
      r.tbl || ' perm delete', r.tbl, r.del, 'delete');
  END LOOP;
END
$pol$;

COMMIT;

-- ── Vérification (facultatif) ───────────────────────────────────────────────
-- SELECT stats_reset FROM public.settings;
-- ============================================================================
-- END OF MIGRATION 10
-- ============================================================================


-- ############################################################################
-- FILE: sql/11_update_2026_11_proformas.sql
-- ############################################################################

-- ============================================================================
--  11 · Update 2026-11 — Factures proforma (sans vente du véhicule)
-- ----------------------------------------------------------------------------
--  Run ONCE on an existing database, after 01..10. Idempotent + transactional.
--
--  Une facture proforma se crée depuis le POS avec les mêmes étapes qu'une
--  vente (client → inspection → tarification) mais NE vend PAS le véhicule :
--  il reste disponible. L'historique (page « Factures proforma ») permet de
--  voir, modifier, imprimer et supprimer chaque proforma.
--
--  Le véhicule et le client sont aussi gardés en copie (car_snapshot /
--  client_snapshot) pour que la proforma reste imprimable même si le véhicule
--  est vendu ou supprimé ensuite.
--
--  Tant que ce fichier n'est pas exécuté, l'application garde les proformas
--  dans le navigateur (localStorage) : elles fonctionnent, mais ne sont pas
--  partagées entre les postes.
-- ============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.proformas (
  id                    SERIAL PRIMARY KEY,
  reference             TEXT UNIQUE,                 -- PRO-2026-0001 (série par année)
  car_id                INT REFERENCES public.cars(id) ON DELETE SET NULL,
  client_id             INT REFERENCES public.clients(id) ON DELETE SET NULL,
  car_snapshot          JSONB DEFAULT '{}'::jsonb,
  client_snapshot       JSONB DEFAULT '{}'::jsonb,
  total_before_tax      NUMERIC(12,2) DEFAULT 0,
  tva_enabled           BOOLEAN DEFAULT false,
  tva_rate              NUMERIC(5,2) DEFAULT 19,
  stamp_enabled         BOOLEAN DEFAULT false,
  stamp_rate            NUMERIC(5,2) DEFAULT 2,
  reduction_type        TEXT DEFAULT 'NONE',
  reduction_value       NUMERIC(12,2) DEFAULT 0,
  total_after_reduction NUMERIC(12,2) DEFAULT 0,
  showroom_share        NUMERIC(12,2) DEFAULT 0,
  payment_method        TEXT,
  inspection            JSONB DEFAULT '{}'::jsonb,
  remark                TEXT,
  date                  TIMESTAMPTZ DEFAULT NOW(),
  created_at            TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_proformas_date   ON public.proformas(date);
CREATE INDEX IF NOT EXISTS idx_proformas_car_id ON public.proformas(car_id);

-- Numérotation en série par année : PRO-2026-0001, PRO-2026-0002, …
-- (l'application envoie déjà le numéro ; ce trigger le donne si absent).
CREATE OR REPLACE FUNCTION public.set_proforma_reference()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
DECLARE
  y   INT := EXTRACT(YEAR FROM COALESCE(NEW.date, NOW()))::int;
  seq INT;
BEGIN
  IF NEW.reference IS NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext('proforma_ref_' || y));
    SELECT COALESCE(MAX(split_part(reference, '-', 3)::int), 0) + 1 INTO seq
      FROM public.proformas
     WHERE reference ~ ('^PRO-' || y || '-[0-9]+$');
    NEW.reference := 'PRO-' || y || '-' || LPAD(seq::text, 4, '0');
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_proforma_reference ON public.proformas;
CREATE TRIGGER trg_proforma_reference
  BEFORE INSERT ON public.proformas
  FOR EACH ROW EXECUTE FUNCTION public.set_proforma_reference();

-- ── Droits : section « proformas » (et le POS qui les crée) ─────────────────
ALTER TABLE public.proformas ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "proformas perm select" ON public.proformas;
DROP POLICY IF EXISTS "proformas perm insert" ON public.proformas;
DROP POLICY IF EXISTS "proformas perm update" ON public.proformas;
DROP POLICY IF EXISTS "proformas perm delete" ON public.proformas;

CREATE POLICY "proformas perm select" ON public.proformas FOR SELECT TO authenticated
  USING (public.has_any_perm(ARRAY['proformas','pos','sales'], 'view'));
CREATE POLICY "proformas perm insert" ON public.proformas FOR INSERT TO authenticated
  WITH CHECK (public.has_any_perm(ARRAY['proformas','pos'], 'create'));
CREATE POLICY "proformas perm update" ON public.proformas FOR UPDATE TO authenticated
  USING (public.has_any_perm(ARRAY['proformas','pos'], 'edit'))
  WITH CHECK (public.has_any_perm(ARRAY['proformas','pos'], 'edit'));
CREATE POLICY "proformas perm delete" ON public.proformas FOR DELETE TO authenticated
  USING (public.has_any_perm(ARRAY['proformas'], 'delete'));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.proformas TO authenticated;
GRANT USAGE, SELECT ON SEQUENCE public.proformas_id_seq TO authenticated;

COMMIT;

-- ============================================================================
-- END OF MIGRATION 11
-- ============================================================================


-- ############################################################################
-- FILE: sql/12_update_2026_12_versement_payment_method.sql
-- ############################################################################

-- ============================================================================
--  12 · Update 2026-12 — Mode de paiement des versements
-- ----------------------------------------------------------------------------
--  Run ONCE on an existing database, after 01..11. Idempotent + transactional.
--
--  Chaque versement (public.sale_payments) garde désormais son propre mode de
--  paiement, pour que le relevé « Versements » imprime « Versement initial
--  (par Chèque) » au lieu d'un simple « Versement initial ».
--
--   1. Nouvelle colonne sale_payments.payment_method (TEXT, libellé français
--      tel que choisi dans l'application : Espèces, Chèque, Virement...).
--   2. Le versement initial créé automatiquement à la vente reprend le mode
--      de paiement saisi sur la vente.
--   3. Les versements initiaux déjà enregistrés sont complétés depuis la
--      vente correspondante.
-- ============================================================================

BEGIN;

ALTER TABLE public.sale_payments ADD COLUMN IF NOT EXISTS payment_method TEXT;

-- Le versement initial (semé par trigger à la création de la vente) reprend
-- le mode de paiement de la vente.
CREATE OR REPLACE FUNCTION public.seed_initial_sale_payment()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
BEGIN
  IF COALESCE(NEW.amount_paid, 0) > 0 THEN
    INSERT INTO public.sale_payments (sale_id, car_id, amount, is_initial, date, description, payment_method)
    VALUES (NEW.id, NEW.car_id, NEW.amount_paid, true, NEW.date, 'Versement initial', NEW.payment_method);
  END IF;
  RETURN NEW;
END;
$fn$;

-- Rattrapage : versements initiaux existants sans mode de paiement.
UPDATE public.sale_payments p
   SET payment_method = s.payment_method
  FROM public.sales s
 WHERE p.sale_id = s.id
   AND p.is_initial
   AND p.payment_method IS NULL
   AND s.payment_method IS NOT NULL;

COMMIT;


-- ############################################################################
-- FILE: sql/13_update_2026_12_auth_hardening.sql
-- ############################################################################

-- ============================================================================
--  13 · Update 2026-12 — admin creation, worker logins, storage URL, grants
-- ----------------------------------------------------------------------------
--  Run after 01..12 (already included in 00_FULL_INSTALL.sql).
--  Idempotent: safe to run more than once.
--
--  PARTIE A · Admin creation from the login page is allowed ONCE.
--      The "Créer un compte administrateur" button only shows while
--      admin_exists() is false. Until now the database itself did not enforce
--      it: anyone could still sign up with kind='admin' through the API and
--      become an administrator. Now the sign-up trigger and the RLS policy of
--      public.users only create an admin while no admin exists yet.
--
--  PARTIE B · Worker logins.
--      An admin creates a worker login with supabase.auth.signUp (kind='worker')
--      → the account lands in auth.users, then the app writes workers.auth_id.
--      The trigger also links the account to an existing worker row with the
--      same e-mail, as a safety net.
--
--  PARTIE C · Accounts can sign in immediately.
--      New accounts (admin and workers) are marked e-mail-confirmed when they
--      are created, so "Email not confirmed" can never block a login.
--      Still recommended: Authentication → Providers → Email → turn OFF
--      "Confirm email" (otherwise Supabase also tries to send an e-mail on each
--      sign-up and its shared SMTP is rate-limited).
--
--  PARTIE D · storage_url() points to the current project.
--
--  PARTIE E · Explicit API grants (RLS still decides row by row).
-- ============================================================================


-- ── PARTIE A + B · sign-up trigger ──────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
DECLARE
  v_kind TEXT := NEW.raw_user_meta_data ->> 'kind';
BEGIN
  IF v_kind = 'admin' THEN
    -- Serialise concurrent first sign-ups so only one admin can be created.
    PERFORM pg_advisory_xact_lock(hashtext('showroom_first_admin'));
    IF NOT EXISTS (SELECT 1 FROM public.users WHERE role = 'admin') THEN
      BEGIN
        INSERT INTO public.users (auth_id, full_name, username, email, role)
        VALUES (
          NEW.id,
          COALESCE(NEW.raw_user_meta_data ->> 'full_name', ''),
          COALESCE(NULLIF(NEW.raw_user_meta_data ->> 'username', ''), split_part(NEW.email, '@', 1)),
          NEW.email,
          'admin'
        )
        ON CONFLICT (auth_id) DO NOTHING;
      EXCEPTION WHEN unique_violation THEN
        -- username / email already used by another row: keep the email-based
        -- username unique by suffixing the auth id.
        INSERT INTO public.users (auth_id, full_name, username, email, role)
        VALUES (
          NEW.id,
          COALESCE(NEW.raw_user_meta_data ->> 'full_name', ''),
          split_part(NEW.email, '@', 1) || '-' || left(NEW.id::text, 6),
          NEW.email,
          'admin'
        )
        ON CONFLICT DO NOTHING;
      END;
    END IF;

  ELSIF v_kind = 'worker' THEN
    -- Link to a worker row created beforehand with the same e-mail, if any.
    UPDATE public.workers
       SET auth_id = NEW.id,
           account_enabled = true
     WHERE auth_id IS NULL
       AND email IS NOT NULL
       AND lower(email) = lower(NEW.email);
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- The client also upserts its own admin row after sign-up (backup of the
-- trigger). Allow it only while no admin exists, or for the admin itself.
DROP POLICY IF EXISTS "users self insert" ON public.users;
CREATE POLICY "users self insert" ON public.users
  FOR INSERT WITH CHECK (
    auth.uid() = auth_id
    AND (NOT public.admin_exists() OR public.is_admin())
  );

-- A user may edit his own profile but never change his role.
DROP POLICY IF EXISTS "users self update" ON public.users;
CREATE POLICY "users self update" ON public.users
  FOR UPDATE USING (auth.uid() = auth_id)
  WITH CHECK (auth.uid() = auth_id AND role = 'admin' AND public.is_admin());


-- ── PARTIE C · auto-confirm e-mails ─────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.auto_confirm_user_email()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
BEGIN
  IF NEW.email_confirmed_at IS NULL THEN
    NEW.email_confirmed_at := NOW();
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS on_auth_user_autoconfirm ON auth.users;
CREATE TRIGGER on_auth_user_autoconfirm
  BEFORE INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.auto_confirm_user_email();

-- Accounts created before this file (still unconfirmed) can sign in too.
UPDATE auth.users SET email_confirmed_at = NOW() WHERE email_confirmed_at IS NULL;


-- ── PARTIE D · public URL helper ────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.storage_url(bucket TEXT, path TEXT)
RETURNS TEXT LANGUAGE sql IMMUTABLE AS $fn$
  SELECT 'https://gnxqbuvhzdsptebpygou.supabase.co/storage/v1/object/public/'
         || bucket || '/' || path;
$fn$;


-- ── PARTIE E · API grants ───────────────────────────────────────────────────
GRANT USAGE ON SCHEMA public TO anon, authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES    IN SCHEMA public TO authenticated;
GRANT USAGE, SELECT                  ON ALL SEQUENCES IN SCHEMA public TO authenticated;

-- Public website + login page (anonymous visitors)
GRANT SELECT ON public.settings, public.cars, public.car_documents,
                public.car_colors, public.car_years, public.special_offers TO anon;
GRANT INSERT ON public.website_reservations TO anon;
GRANT USAGE, SELECT ON SEQUENCE public.website_reservations_id_seq TO anon;

-- Views are never readable anonymously
REVOKE ALL ON public.v_cars_full           FROM anon;
REVOKE ALL ON public.v_pending_settlements FROM anon;
REVOKE ALL ON public.v_dashboard_kpis      FROM anon;

GRANT EXECUTE ON FUNCTION public.admin_exists() TO anon, authenticated;

-- ============================================================================
-- END OF MIGRATION 13
-- ============================================================================
