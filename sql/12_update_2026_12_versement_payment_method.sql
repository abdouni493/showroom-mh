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
