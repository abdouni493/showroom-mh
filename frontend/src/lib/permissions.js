import { useStore } from "../store/useStore.js";

// ── Permission model ─────────────────────────────────────────────────────────
// A worker role stores one JSON map (worker_roles.permissions):
//
//   {
//     "sales": {
//       "view": true, "create": false, "edit": true, "delete": false, "print": true,
//       "buttons": { "details": true, "edit": true, "delete": false, ... }
//     }, ...
//   }
//
//   · `view` opens the interface, `buttons` holds each action button that really
//     exists on it: this is what the app checks.
//   · view / create / edit / delete / print are what the database policies check.
//     They are never picked by hand: buildPermissions() derives them from the
//     ticked buttons, so a button can't be shown while the database refuses it.
//   · Roles saved before the `buttons` map existed keep working: each button
//     falls back to the general right that used to control it (`legacy`).

// Button fields:
//   key     name used by can(section, key) in the page
//   label   text shown in the permission editor
//   hint    optional explanation
//   kind    consult | create | edit | print | delete, for colour and grouping
//   needs   database rights required on the section
//   grants  database rights required on other sections: { section: [rights] }
//   legacy  general right it depended on before, or a function (has) => boolean
const consult = (key, label, extra) => ({ key, label, kind: "consult", needs: [], legacy: "view", ...extra });
const create = (key, label, extra) => ({ key, label, kind: "create", needs: ["create"], legacy: "create", ...extra });
const edit = (key, label, extra) => ({ key, label, kind: "edit", needs: ["edit"], legacy: "edit", ...extra });
const print = (key, label, extra) => ({ key, label, kind: "print", needs: ["print"], legacy: "print", ...extra });
const remove = (key, label, extra) => ({ key, label, kind: "delete", needs: ["delete"], legacy: "delete", ...extra });

// The buttons of each interface, and only those that exist on it.
export const SECTION_BUTTONS = {
  dashboard: [
    consult("caisseCard", "Carte Caisse", { hint: "Résultat net, ouvre la Caisse (accès Caisse requis)", legacy: (has) => has("caisse", "view") }),
    consult("settleAlert", "Alerte règlements", { hint: "Ouvre les fournisseurs à régler (accès Fournisseurs requis)", legacy: (has) => has("clients", "view") || has("suppliers", "view") }),
    edit("statsPeriod", "Période des statistiques", { hint: "Choisir la remise à zéro des chiffres", needs: [], grants: { settings: ["edit"] }, legacy: (has) => has("settings", "edit") }),
  ],
  showroom: [
    consult("details", "Fiche du véhicule", { hint: "Détails, prix, dépenses et paiements" }),
  ],
  purchase: [
    consult("details", "Voir"),
    create("create", "Nouvel achat"),
    create("pay", "Payer la dette", { hint: "Enregistrer un paiement sur l'achat", legacy: "edit" }),
    edit("edit", "Modifier", { needs: ["edit", "create"] }),
    print("print", "Impressions", { hint: "Bon d'entrée, réception, fiche technique…" }),
    remove("delete", "Supprimer"),
    remove("deleteColor", "Supprimer une couleur", { hint: "Dans la liste des couleurs du formulaire" }),
  ],
  suppliers: [
    consult("details", "Voir"),
    consult("history", "Historique"),
    create("create", "Nouveau fournisseur"),
    create("settle", "Règlement propriétaire", { hint: "Payer le propriétaire d'un véhicule vendu", needs: ["create", "edit"], legacy: (has) => has("settlements", "create") || has("suppliers", "create") }),
    edit("edit", "Modifier"),
    print("printSettlement", "Imprimer un règlement", { legacy: "view" }),
    remove("delete", "Supprimer"),
  ],
  pos: [
    create("sell", "Vendre"),
    create("proforma", "Proforma", { hint: "Créer une facture proforma sans vendre", legacy: (has) => has("pos", "create") || has("proformas", "create") }),
    print("printProforma", "Imprimer la proforma", { hint: "Proposé juste après sa création", legacy: (has) => has("pos", "create") || has("proformas", "create") }),
  ],
  proformas: [
    consult("details", "Voir"),
    create("create", "Nouvelle proforma", { hint: "Ouvre le POS (bouton « Proforma » du POS requis)", legacy: (has) => has("pos", "create") || has("proformas", "create") }),
    edit("edit", "Modifier", { legacy: (has) => has("proformas", "edit") || has("pos", "edit") }),
    print("print", "Imprimer", { legacy: (has) => has("proformas", "print") || has("proformas", "view") }),
    remove("delete", "Supprimer"),
  ],
  sales: [
    consult("details", "Voir"),
    consult("versements", "Historique des versements"),
    create("versementCreate", "Créer un versement", { legacy: (has) => has("sales", "edit") || has("payments", "create") }),
    edit("edit", "Modifier la vente", { needs: ["edit", "create"] }),
    edit("versementEdit", "Modifier un versement", { hint: "Dans l'historique des versements", legacy: (has) => has("sales", "edit") || has("payments", "edit") }),
    print("print", "Impressions", { hint: "Factures, bon de versement, bon de sortie…" }),
    print("versementPrint", "Imprimer les versements", { legacy: "view" }),
    print("email", "Envoyer par email", { hint: "Envoyer les documents au client" }),
    remove("delete", "Supprimer la vente"),
    remove("versementDelete", "Supprimer un versement", { hint: "Dans l'historique des versements", legacy: (has) => has("sales", "delete") || has("payments", "delete") }),
  ],
  clients: [
    consult("details", "Voir"),
    consult("history", "Historique"),
    create("create", "Nouveau client"),
    edit("edit", "Modifier"),
    remove("delete", "Supprimer"),
  ],
  payments: [
    consult("details", "Voir"),
    create("create", "Nouveau paiement"),
    edit("edit", "Modifier"),
    print("print", "Imprimer"),
    remove("delete", "Supprimer"),
  ],
  caisse: [
    consult("details", "Voir"),
    create("deposit", "Nouveau dépôt"),
    create("withdrawal", "Nouveau retrait"),
    edit("edit", "Modifier un mouvement"),
    edit("editGain", "Modifier un bénéfice", { hint: "Corrige les prix de la vente et de l'achat" }),
    print("print", "Imprimer une ligne"),
    print("printPeriod", "Imprimer la période"),
    remove("delete", "Supprimer un dépôt / retrait"),
  ],
  expenses: [
    create("create", "Nouvelle dépense"),
    edit("edit", "Modifier"),
    print("print", "Imprimer"),
    remove("delete", "Supprimer"),
  ],
  workers: [
    consult("details", "Voir"),
    consult("history", "Historique"),
    create("create", "Nouvel employé"),
    create("createRole", "Créer un rôle", { hint: "Dans le formulaire employé" }),
    create("advance", "Acompte", { legacy: "edit" }),
    create("absence", "Absence", { legacy: "edit" }),
    create("payment", "Paiement de salaire", { needs: ["create", "edit"], legacy: "edit" }),
    edit("edit", "Modifier l'employé"),
    edit("permissions", "Permissions", { hint: "Peut changer les droits de tous les rôles", needs: ["edit", "create"] }),
    edit("lineEdit", "Modifier une opération", { hint: "Acompte, absence ou paiement" }),
    remove("delete", "Supprimer l'employé"),
    remove("lineDelete", "Supprimer une opération", { hint: "Acompte, absence ou paiement", needs: ["delete", "edit"] }),
  ],
  reports: [
    consult("details", "Détail d'une ligne"),
    print("printAll", "Imprimer tout le rapport"),
    print("printPart", "Imprimer une partie"),
  ],
  websiteSettings: [
    create("offerCreate", "Créer une offre spéciale"),
    edit("visibility", "Afficher / Masquer", { hint: "Visibilité des véhicules et des offres" }),
    edit("contacts", "Enregistrer les contacts"),
    remove("offerDelete", "Supprimer une offre"),
  ],
  websiteReservations: [
    edit("accept", "Accepter"),
    edit("cancel", "Annuler"),
  ],
  settings: [
    edit("showroom", "Enregistrer le showroom", { hint: "Nom, logo, coordonnées, NIF…" }),
    edit("account", "Enregistrer mon compte", { hint: "Son propre nom, email et mot de passe", needs: [], legacy: "view" }),
    // Exports every table: not part of "read only".
    print("backup", "Sauvegarder / Restaurer", { hint: "Exporter les données du showroom", needs: [], legacy: "view" }),
  ],
};

// Same grouping and order as the sidebar.
export const SECTION_GROUPS = [
  { key: "pilotage", label: "Pilotage", sections: ["dashboard", "reports"] },
  { key: "stock", label: "Stock & Achats", sections: ["showroom", "purchase", "suppliers"] },
  { key: "commerce", label: "Ventes", sections: ["pos", "proformas", "sales", "clients", "payments"] },
  { key: "finance", label: "Finance", sections: ["caisse", "expenses", "workers"] },
  { key: "web", label: "Site Web", sections: ["websiteSettings", "websiteReservations"] },
  { key: "system", label: "Système", sections: ["settings"] },
];

// Order in which the default landing page is looked for.
export const SECTIONS = [
  "dashboard", "showroom", "purchase", "suppliers", "pos", "proformas", "sales", "payments",
  "caisse", "websiteSettings", "websiteReservations", "clients",
  "workers", "expenses", "reports", "settings",
];

// Map a route path segment (e.g. "website-settings") to a permission section.
export const ROUTE_SECTION = {
  dashboard: "dashboard",
  showroom: "showroom",
  purchase: "purchase",
  suppliers: "suppliers",
  pos: "pos",
  proformas: "proformas",
  sales: "sales",
  payments: "payments",
  caisse: "caisse",
  "website-settings": "websiteSettings",
  "website-reservations": "websiteReservations",
  clients: "clients",
  workers: "workers",
  expenses: "expenses",
  reports: "reports",
  settings: "settings",
};

// Is this button (or "view" = the interface itself) allowed by the map?
function allowed(permissions, section, action) {
  const sec = permissions?.[section];
  if (action === "view") return !!sec?.view;
  if (sec?.buttons) return !!sec.view && !!sec.buttons[action];

  // Role saved before buttons were listed one by one.
  const has = (s, a) => !!permissions?.[s]?.[a];
  const button = SECTION_BUTTONS[section]?.find((b) => b.key === action);
  if (!button) return false;
  return typeof button.legacy === "function" ? button.legacy(has) : has(section, button.legacy);
}

// Core check. Admins can do everything; workers are limited to their role's map.
export function can(user, section, action = "view") {
  if (!user) return false;
  if (user.isAdmin) return true;
  return allowed(user.permissions, section, action);
}

// Stored map → editor state: { section: { view, buttons: { key: bool } } }
export function readPermissions(permissions) {
  return Object.fromEntries(SECTIONS.map((section) => {
    const view = allowed(permissions, section, "view");
    const buttons = Object.fromEntries(
      SECTION_BUTTONS[section].map((b) => [b.key, view && allowed(permissions, section, b.key)])
    );
    return [section, { view, buttons }];
  }));
}

// Editor state → stored map, with the database rights derived from the buttons.
export function buildPermissions(state) {
  const out = {};
  for (const section of SECTIONS) {
    const view = !!state[section]?.view;
    out[section] = {
      view, create: false, edit: false, delete: false, print: false,
      buttons: Object.fromEntries(
        SECTION_BUTTONS[section].map((b) => [b.key, view && !!state[section]?.buttons?.[b.key]])
      ),
    };
  }
  for (const section of SECTIONS) {
    for (const b of SECTION_BUTTONS[section]) {
      if (!out[section].buttons[b.key]) continue;
      b.needs.forEach((right) => { out[section][right] = true; });
      Object.entries(b.grants || {}).forEach(([other, rights]) => {
        rights.forEach((right) => { out[other][right] = true; });
      });
    }
  }
  return out;
}

// First sidebar section the user is allowed to view (used for default landing).
export function firstAllowedSection(user) {
  if (!user || user.isAdmin) return "dashboard";
  return SECTIONS.find((s) => can(user, s, "view")) || null;
}

// Hook: returns a `can(section, action)` bound to the current user, reactive to login.
export function useCan() {
  const user = useStore((s) => s.user);
  return (section, action = "view") => can(user, section, action);
}
