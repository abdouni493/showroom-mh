import { useState } from "react";
import { useTranslation } from "react-i18next";
import { ArrowDown, ArrowUp, Check, RotateCcw, SlidersHorizontal, ChevronDown } from "lucide-react";
import { useStore } from "../store/useStore.js";
import { FICHE_FIELDS, DEFAULT_FICHE_LAYOUT } from "../lib/ficheLayout.js";
import { ficheLabel } from "./PrintDocs.jsx";

/**
 * Chooses which information the "Fiche technique" prints, and in which order.
 * Every change is saved straight away and applies to all the vehicles.
 */
export default function FicheLayoutEditor() {
  const { t, i18n } = useTranslation();
  const { ficheLayout, ficheLayoutStatus, setFicheLayout } = useStore();
  const [open, setOpen] = useState(false);
  const lang = i18n.language?.startsWith("ar") ? "ar" : "fr";
  const others = FICHE_FIELDS.filter((k) => !ficheLayout.includes(k));

  const move = (i, step) => {
    const next = [...ficheLayout];
    [next[i], next[i + step]] = [next[i + step], next[i]];
    setFicheLayout(next);
  };

  const check = (on) => (
    <span className={`w-5 h-5 rounded-md flex items-center justify-center border shrink-0 ${on ? "bg-red-600 border-red-600 text-white" : "border-red-600/40 text-transparent"}`}>
      <Check size={13} />
    </span>
  );
  const arrow = "p-2 rounded-lg border border-red-600/30 text-red-400 disabled:opacity-25";

  return (
    <div className="pt-3">
      <button type="button" className="btn-ghost w-full justify-center text-xs" aria-expanded={open} onClick={() => setOpen((v) => !v)}>
        <SlidersHorizontal size={14} /> {t("print.ficheManage")}
        <ChevronDown size={14} className={`transition-transform ${open ? "rotate-180" : ""}`} />
      </button>

      {open && (
        <div className="mt-3 space-y-1.5">
          <p className="text-xs text-text-muted">{t("print.ficheManageHelp")}</p>

          <p className="label-caps !mb-0 pt-1">{t("print.ficheShown")} ({ficheLayout.length})</p>
          {ficheLayout.map((key, i) => (
            <div key={key} data-fiche-on={key} className="flex items-center gap-2 rounded-xl border border-red-600/40 bg-red-600/10 px-3 py-1.5">
              <button
                type="button" className="flex items-center gap-2.5 flex-1 min-w-0 py-1 text-left rtl:text-right"
                disabled={ficheLayout.length === 1} onClick={() => setFicheLayout(ficheLayout.filter((k) => k !== key))}
              >
                {check(true)}
                <span className="text-sm text-text-primary truncate">{i + 1}. {ficheLabel(key, lang)}</span>
              </button>
              <button type="button" className={arrow} aria-label={t("print.moveUp")} disabled={i === 0} onClick={() => move(i, -1)}><ArrowUp size={15} /></button>
              <button type="button" className={arrow} aria-label={t("print.moveDown")} disabled={i === ficheLayout.length - 1} onClick={() => move(i, 1)}><ArrowDown size={15} /></button>
            </div>
          ))}

          {others.length > 0 && <p className="label-caps !mb-0 pt-2">{t("print.ficheHidden")}</p>}
          {others.map((key) => (
            <button
              key={key} type="button" data-fiche-off={key} onClick={() => setFicheLayout([...ficheLayout, key])}
              className="flex items-center gap-2.5 w-full rounded-xl border border-red-600/15 px-3 py-2.5 text-left rtl:text-right"
            >
              {check(false)}
              <span className="text-sm text-text-muted truncate">{ficheLabel(key, lang)}</span>
            </button>
          ))}

          <div className="flex items-center justify-between gap-3 pt-2">
            <span className={`text-xs ${ficheLayoutStatus === "local" ? "text-amber-400" : "text-text-muted"}`} role="status">
              {ficheLayoutStatus && t(`print.ficheStatus_${ficheLayoutStatus}`)}
            </span>
            <button type="button" className="btn-ghost text-xs py-1.5 shrink-0" onClick={() => setFicheLayout(DEFAULT_FICHE_LAYOUT)}>
              <RotateCcw size={13} /> {t("print.ficheReset")}
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
