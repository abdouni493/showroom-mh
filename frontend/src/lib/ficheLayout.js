// Lines the printed "Fiche technique" can show. The layout chosen by the user
// is simply the ordered list of the keys to print.
export const FICHE_FIELDS = [
  "color", "mileage", "year", "engine", "gearbox", "fuel",
  "vehicle", "price", "plate", "vin", "seats", "keys", "transmission",
  "consumption", "wheelbase", "trunk", "weight", "tank", "dimensions",
];
export const DEFAULT_FICHE_LAYOUT = ["color", "mileage", "year", "engine", "gearbox", "fuel"];

// Drops unknown / repeated keys; null when nothing usable is left.
export function normalizeFicheLayout(v) {
  if (!Array.isArray(v)) return null;
  const keys = [...new Set(v)].filter((k) => FICHE_FIELDS.includes(k));
  return keys.length ? keys : null;
}
