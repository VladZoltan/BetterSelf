// So sieht deine config.js ab Version 2.5 aus.
// Behalte deine bisherigen zwei Werte (URL und Publishable Key) und ergänze nur die neuen Zeilen.
// Niemals den service_role- oder Secret-Key hier eintragen!
window.BS_CONFIG = {
  supabaseUrl: "https://wxgkfdoxgrkxczlqpjdr.supabase.co",
  supabaseAnonKey: "HIER_DEIN_BISHERIGER_PUBLISHABLE_KEY",

  // KI-Coach auf GitHub: erst auf true stellen, wenn die Edge Function "coach" läuft (Anleitung Teil B).
  ai: false,

  // Später für echte Zahlungen (Anleitung Teil C). Bis dahin weglassen oder null lassen.
  stripe: null
  // stripe: {
  //   plus_m: "https://buy.stripe.com/...",     plus_y: "https://buy.stripe.com/...",
  //   premium_m: "https://buy.stripe.com/...",  premium_y: "https://buy.stripe.com/...",
  //   universe_m: "https://buy.stripe.com/...", universe_y: "https://buy.stripe.com/...",
  //   portal: "https://billing.stripe.com/p/login/..."   // Link zum Kundenportal (Abo kündigen)
  // }
};
