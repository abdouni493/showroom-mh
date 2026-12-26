import { useEffect, useState } from "react";
import {
  Eye, Plus, Pencil, Printer, Trash2, Check, Lock, Users, ShieldCheck, ShieldOff,
  Gauge, PieChart, CarFront, ShoppingBag, Handshake, Calculator, FileText, Tag, Contact,
  Banknote, Vault, CircleDollarSign, Briefcase, MonitorSmartphone, CalendarClock, SlidersHorizontal,
} from "lucide-react";
import { Modal } from "./ui.jsx";
import {
  SECTIONS, SECTION_GROUPS, SECTION_BUTTONS, readPermissions, buildPermissions,
} from "../lib/permissions.js";
import { initials } from "../utils/format.js";

const SECTION_META = {
  dashboard: { label: "Tableau de bord", icon: Gauge },
  reports: { label: "Rapports", icon: PieChart },
  showroom: { label: "Showroom", icon: CarFront },
  purchase: { label: "Achats", icon: ShoppingBag },
  suppliers: { label: "Fournisseurs", icon: Handshake },
  pos: { label: "POS", icon: Calculator },
  proformas: { label: "Factures proforma", icon: FileText },
  sales: { label: "Ventes", icon: Tag },
  clients: { label: "Clients", icon: Contact },
  payments: { label: "Paiements", icon: Banknote },
  caisse: { label: "Caisse", icon: Vault },
  expenses: { label: "Dépenses", icon: CircleDollarSign },
  workers: { label: "Employés", icon: Briefcase },
  websiteSettings: { label: "Site Web", icon: MonitorSmartphone },
  websiteReservations: { label: "Réservations Site", icon: CalendarClock },
  settings: { label: "Paramètres", icon: SlidersHorizontal },
};

// One colour per kind of action, the same in every interface.
const KINDS = [
  { key: "consult", label: "Consultation", icon: Eye, hex: "#3b82f6" },
  { key: "create", label: "Ajout", icon: Plus, hex: "#10b981" },
  { key: "edit", label: "Modification", icon: Pencil, hex: "#f59e0b" },
  { key: "print", label: "Impression & export", icon: Printer, hex: "#8b5cf6" },
  { key: "delete", label: "Suppression", icon: Trash2, hex: "#f43f5e" },
];

const countOn = (sec) => Object.values(sec.buttons).filter(Boolean).length;
const setAll = (section, on) =>
  Object.fromEntries(SECTION_BUTTONS[section].map((b) => [b.key, typeof on === "function" ? on(b) : on]));

function Switch({ on, hex = "#10b981" }) {
  return (
    <span
      aria-hidden="true"
      className="relative inline-block w-10 h-[22px] rounded-full shrink-0 transition-colors"
      style={{ background: on ? hex : "rgba(148,163,184,0.35)" }}
    >
      <span
        className="absolute top-[3px] left-[3px] w-4 h-4 rounded-full bg-white shadow transition-transform"
        style={{ transform: on ? "translateX(18px)" : "none" }}
      />
    </span>
  );
}

/**
 * Permissions of a worker's role. Left: every interface with its number of
 * active buttons. Right: the access switch of the selected interface and the
 * action buttons that exist on it, grouped by kind.
 */
export default function PermissionsEditor({ worker, sharedWith = [], onClose, onSave }) {
  const [perms, setPerms] = useState(() => readPermissions(null));
  const [active, setActive] = useState(SECTIONS[0]);
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    if (!worker) return;
    const state = readPermissions(worker.role?.permissions);
    setPerms(state);
    setActive(SECTIONS.find((s) => state[s].view) || SECTIONS[0]);
    setSaving(false);
  }, [worker]);

  const update = (section, view, buttons) => setPerms((p) => ({ ...p, [section]: { view, buttons } }));
  // Closing an interface clears its buttons; ticking a button opens it.
  const toggleView = (section) => {
    const next = !perms[section].view;
    update(section, next, next ? setAll(section, (b) => b.kind === "consult") : setAll(section, false));
  };
  const toggleButton = (key) =>
    update(active, true, { ...perms[active].buttons, [key]: !perms[active].buttons[key] });
  const preset = (fn) => setPerms(Object.fromEntries(SECTIONS.map((s) => [s, fn(s)])));

  const save = async () => {
    setSaving(true);
    try {
      await onSave(buildPermissions(perms));
    } finally {
      setSaving(false);
    }
  };

  const openCount = SECTIONS.filter((s) => perms[s].view).length;
  const buttonCount = SECTIONS.reduce((a, s) => a + countOn(perms[s]), 0);
  const buttonTotal = SECTIONS.reduce((a, s) => a + SECTION_BUTTONS[s].length, 0);

  const current = perms[active];
  const meta = SECTION_META[active];
  const buttons = SECTION_BUTTONS[active];
  const on = countOn(current);

  return (
    <Modal
      open={!!worker}
      onClose={onClose}
      title="Permissions"
      size="xl"
      footer={
        <>
          <button className="btn-ghost" onClick={onClose}>Annuler</button>
          <button className="btn-primary" onClick={save} disabled={saving}>{saving ? "..." : "Enregistrer"}</button>
        </>
      }
    >
      {/* Who, and the shortcuts applied to every interface */}
      <div className="flex flex-col lg:flex-row lg:items-center gap-4 mb-4">
        <div className="flex items-center gap-3 min-w-0 flex-1">
          <div className="w-12 h-12 rounded-2xl bg-gradient-to-br from-red-600 to-red-900 text-white flex items-center justify-center font-black shrink-0">
            {initials(worker?.fullName || "")}
          </div>
          <div className="min-w-0">
            <p className="heading text-sm text-text-primary truncate">{worker?.fullName}</p>
            <p className="text-xs text-text-muted">
              {worker?.role?.name || "Sans rôle"} · {openCount}/{SECTIONS.length} interfaces · {buttonCount}/{buttonTotal} boutons
            </p>
          </div>
        </div>
        <div className="flex flex-wrap gap-2">
          <button type="button" className="chip inline-flex items-center gap-1.5" onClick={() => preset((s) => ({ view: true, buttons: setAll(s, true) }))}>
            <ShieldCheck size={13} /> Tout autoriser
          </button>
          <button type="button" className="chip inline-flex items-center gap-1.5" onClick={() => preset((s) => ({ view: true, buttons: setAll(s, (b) => b.kind === "consult") }))}>
            <Eye size={13} /> Lecture seule
          </button>
          <button type="button" className="chip inline-flex items-center gap-1.5" onClick={() => preset((s) => ({ view: false, buttons: setAll(s, false) }))}>
            <ShieldOff size={13} /> Tout retirer
          </button>
        </div>
      </div>

      {(sharedWith.length > 0 || (worker && !worker.role)) && (
        <div className="flex items-start gap-2 mb-4 px-3 py-2.5 rounded-xl border border-amber-500/40 bg-amber-500/5 text-xs text-text-primary">
          <Users size={15} className="text-amber-400 shrink-0" />
          <span>
            {worker?.role
              ? <>Ces permissions appartiennent au rôle <b>{worker.role.name}</b> et s'appliquent aussi à : {sharedWith.map((w) => w.fullName).join(", ")}.</>
              : "Cet employé n'a pas de rôle : un rôle à son nom sera créé à l'enregistrement."}
          </span>
        </div>
      )}

      <div className="grid grid-cols-1 md:grid-cols-[250px_minmax(0,1fr)] gap-4 items-start">
        {/* Interfaces */}
        <nav aria-label="Interfaces" className="rounded-2xl border border-red-600/20 p-2 max-h-52 md:max-h-[50vh] overflow-y-auto">
          {SECTION_GROUPS.map((g) => (
            <div key={g.key} className="mb-2 last:mb-0">
              <p className="label-caps px-2 pt-1.5 !mb-1">{g.label}</p>
              {g.sections.map((s) => {
                const { label, icon: Icon } = SECTION_META[s];
                const selected = s === active;
                const open = perms[s].view;
                return (
                  <button
                    key={s}
                    type="button"
                    aria-current={selected ? "true" : undefined}
                    onClick={() => setActive(s)}
                    className={`w-full flex items-center gap-2.5 px-2 py-2 rounded-xl text-sm text-left rtl:text-right transition-colors ${selected ? "" : "hover:bg-red-600/5"}`}
                    style={selected ? { background: "linear-gradient(135deg,#dc2626,#991b1b)" } : undefined}
                  >
                    <Icon size={16} className={`shrink-0 ${selected ? "" : open ? "text-emerald-400" : "text-text-muted"}`} style={selected ? { color: "#fff" } : undefined} />
                    <span className={`flex-1 truncate font-semibold ${selected ? "" : open ? "text-text-primary" : "text-text-muted"}`} style={selected ? { color: "#fff" } : undefined}>{label}</span>
                    <span className={`text-xs font-bold tabular-nums ${selected ? "" : open ? "text-emerald-400" : "text-text-muted"}`} style={selected ? { color: "#fff" } : undefined}>
                      {open ? `${countOn(perms[s])}/${SECTION_BUTTONS[s].length}` : <Lock size={13} />}
                    </span>
                  </button>
                );
              })}
            </div>
          ))}
        </nav>

        {/* Buttons of the selected interface */}
        <div className="rounded-2xl border border-red-600/20 overflow-hidden md:max-h-[50vh] md:overflow-y-auto">
          <button
            type="button"
            role="switch"
            aria-checked={current.view}
            onClick={() => toggleView(active)}
            className="w-full flex items-center gap-3 p-4 text-left rtl:text-right border-b border-red-600/20 bg-red-600/5"
          >
            <span className={`w-10 h-10 rounded-xl flex items-center justify-center shrink-0 ${current.view ? "bg-emerald-500/15 text-emerald-400" : "bg-white/5 text-text-muted"}`}>
              <meta.icon size={20} />
            </span>
            <span className="flex-1 min-w-0">
              <span className="block heading text-sm text-text-primary">{meta.label}</span>
              <span className="block text-xs text-text-muted">
                {current.view ? "Interface visible dans son menu" : "Interface masquée : activez-la pour choisir ses boutons"}
              </span>
            </span>
            <Switch on={current.view} />
          </button>

          <div className="p-4">
            <div className="flex items-center justify-between gap-2 mb-3">
              <p className="text-sm text-text-primary font-bold">Boutons d'action <span className="text-text-muted font-normal">({on}/{buttons.length})</span></p>
              <button
                type="button"
                className="text-xs font-bold text-red-400 hover:underline"
                onClick={() => update(active, true, setAll(active, on < buttons.length))}
              >
                {on < buttons.length ? "Tout cocher" : "Tout décocher"}
              </button>
            </div>

            <div className="space-y-4">
              {KINDS.map((k) => {
                const list = buttons.filter((b) => b.kind === k.key);
                if (!list.length) return null;
                return (
                  <div key={k.key}>
                    <p className="flex items-center gap-1.5 text-xs font-bold text-text-muted mb-2">
                      <k.icon size={13} style={{ color: k.hex }} /> {k.label}
                    </p>
                    <div className="grid grid-cols-1 lg:grid-cols-2 gap-2">
                      {list.map((b) => {
                        const checked = current.buttons[b.key];
                        return (
                          <button
                            key={b.key}
                            type="button"
                            role="checkbox"
                            aria-checked={checked}
                            onClick={() => toggleButton(b.key)}
                            className={`flex items-center gap-3 px-3 py-2.5 rounded-xl border text-left rtl:text-right transition-colors ${checked ? "" : "border-white/10"}`}
                            style={checked ? { borderColor: k.hex, background: `${k.hex}1f` } : undefined}
                          >
                            <span
                              className={`w-5 h-5 rounded-md border flex items-center justify-center shrink-0 ${checked ? "" : "border-white/20"}`}
                              style={checked ? { background: k.hex, borderColor: k.hex } : undefined}
                            >
                              {checked && <Check size={14} color="#fff" strokeWidth={3} />}
                            </span>
                            <span className="min-w-0">
                              <span className={`block text-sm font-semibold ${checked ? "text-text-primary" : "text-text-muted"}`}>{b.label}</span>
                              {b.hint && <span className="block text-xs text-text-muted">{b.hint}</span>}
                            </span>
                          </button>
                        );
                      })}
                    </div>
                  </div>
                );
              })}
            </div>
          </div>
        </div>
      </div>
    </Modal>
  );
}
