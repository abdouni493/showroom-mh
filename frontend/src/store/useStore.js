import { create } from "zustand";
import { auth as authApi, settingsApi, settlementsApi, ficheLayoutApi } from "../lib/api.js";
import { DEFAULT_FICHE_LAYOUT } from "../lib/ficheLayout.js";

let ficheSaveTimer = null;
let ficheSaving = Promise.resolve();

export const useStore = create((set, get) => ({
  user: null,
  settings: null,
  language: localStorage.getItem("lang") || "fr",
  theme: localStorage.getItem("theme") || "light",
  authChecked: false,
  // Number of sold client vehicles whose owner has not been settled yet.
  // Feeds the dashboard alert, the sidebar badge and the Clients page banner.
  pendingSettlements: 0,

  setLanguage: (lang) => {
    localStorage.setItem("lang", lang);
    document.documentElement.lang = lang;
    document.documentElement.dir = lang === "ar" ? "rtl" : "ltr";
    set({ language: lang });
  },

  setTheme: (theme) => {
    localStorage.setItem("theme", theme);
    document.documentElement.setAttribute("data-theme", theme);
    set({ theme });
  },

  toggleTheme: () => get().setTheme(get().theme === "dark" ? "light" : "dark"),

  setPendingSettlements: (n) => set({ pendingSettlements: n }),

  async refreshSettlements() {
    try {
      const list = await settlementsApi.pending();
      set({ pendingSettlements: list.length });
      return list.length;
    } catch {
      return get().pendingSettlements;
    }
  },

  async loadMe() {
    try {
      const user = await authApi.getUser();
      set({ user, authChecked: true });
      if (user) {
        get().loadSettings();
        get().refreshSettlements();
      }
      return user;
    } catch {
      set({ user: null, authChecked: true });
      return null;
    }
  },

  async loadSettings() {
    try {
      const data = await settingsApi.get();
      if (data) set({ settings: data });
    } catch {
      /* settings are public; ignore failures */
    }
  },

  // Lines printed on the fiche technique, shared by all the vehicles.
  ficheLayout: DEFAULT_FICHE_LAYOUT,
  ficheLayoutStatus: null, // null | "saving" | "saved" | "local"
  async loadFicheLayout() {
    const layout = await ficheLayoutApi.get();
    // never replace a change made while this was loading
    if (layout && get().ficheLayoutStatus !== "saving") set({ ficheLayout: layout });
  },
  // Applied at once; saved shortly after, one save at a time and in order.
  setFicheLayout(layout) {
    set({ ficheLayout: layout, ficheLayoutStatus: "saving" });
    clearTimeout(ficheSaveTimer);
    ficheSaveTimer = setTimeout(() => {
      ficheSaving = ficheSaving.then(async () => {
        const ok = await ficheLayoutApi.save(layout);
        if (get().ficheLayout === layout) set({ ficheLayoutStatus: ok ? "saved" : "local" });
      });
    }, 400);
  },

  setUser: (user) => set({ user }),
  setSettings: (settings) => set({ settings }),

  async login(email, password) {
    const user = await authApi.login(email, password);
    set({ user });
    get().loadSettings();
    get().refreshSettlements();
    return user;
  },

  async register(payload) {
    const user = await authApi.register(payload);
    set({ user });
    get().loadSettings();
    return user;
  },

  async logout() {
    await authApi.logout();
    set({ user: null, pendingSettlements: 0 });
  },
}));
