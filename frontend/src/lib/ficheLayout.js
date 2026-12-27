// Lines the printed "Fiche technique" can show. The layout chosen by the user
// is simply the ordered list of the keys to print.
export const FICHE_FIELDS = [
  "brand", "model", "finition", "year", "engine", "gearbox", "fuel",
  "color", "mileage", "vehicle", "price", "plate", "vin", "seats", "keys", "transmission",
  "consumption", "wheelbase", "trunk", "weight", "tank", "dimensions",
];
export const DEFAULT_FICHE_LAYOUT = ["brand", "model", "finition", "year", "engine", "gearbox", "fuel"];
// The former default: a layout saved as exactly this follows the new default.
const OLD_DEFAULT = "color,mileage,year,engine,gearbox,fuel";

// Drops unknown / repeated keys; null when nothing usable is left.
export function normalizeFicheLayout(v) {
  if (!Array.isArray(v)) return null;
  const keys = [...new Set(v)].filter((k) => FICHE_FIELDS.includes(k));
  return keys.length && keys.join() !== OLD_DEFAULT ? keys : null;
}
