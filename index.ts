// Better Self V2.5: KI-Coach über Supabase (Edge Function "coach")
// Prüft die Anmeldung, die Stufe (bs_plans) und das Wochenlimit, dann fragt sie die Claude-API.
// Geheimnisse (nie in config.js!): ANTHROPIC_API_KEY. Optional: AI_MODEL.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const CHAT_LIMIT: Record<string, number> = { free: 3, plus: 30 };      // premium und universe: ohne Limit
const OTHER_LIMIT: Record<string, number> = { free: 40, plus: 150, premium: 400, universe: 600 }; // Impulse, Pläne usw.
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

function isoWeek(d: Date) {
  const t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
  const day = t.getUTCDay() || 7;
  t.setUTCDate(t.getUTCDate() + 4 - day);
  const y = new Date(Date.UTC(t.getUTCFullYear(), 0, 1));
  const w = Math.ceil(((t.getTime() - y.getTime()) / 86400000 + 1) / 7);
  return t.getUTCFullYear() + "-W" + String(w).padStart(2, "0");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Nur POST." }, 405);
  try {
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
    const { data: u } = await admin.auth.getUser(token);
    if (!u?.user) return json({ error: "Bitte melde dich an." }, 401);
    const uid = u.user.id;

    const body = await req.json().catch(() => ({}));
    const prompt = String(body.prompt ?? "").slice(0, 30000);
    if (!prompt) return json({ error: "Leere Anfrage." }, 400);
    const chat = body.chat === true;

    // Stufe bestimmen (bezahlte Stufe oder laufende Testphase = Premium)
    const now = Date.now();
    const { data: pl } = await admin.from("bs_plans").select("plan,expires_at,trial_until").eq("user_id", uid).maybeSingle();
    let plan = "free";
    if (pl?.plan && pl.plan !== "free" && (!pl.expires_at || Date.parse(pl.expires_at) > now)) plan = pl.plan;
    else if (pl?.trial_until && Date.parse(pl.trial_until) > now) plan = "premium";

    // Wochenlimit prüfen und zählen
    const week = isoWeek(new Date());
    const { data: use } = await admin.from("bs_ai_usage").select("chat,other").eq("user_id", uid).eq("week", week).maybeSingle();
    const used = { chat: use?.chat ?? 0, other: use?.other ?? 0 };
    if (chat && CHAT_LIMIT[plan] !== undefined && used.chat >= CHAT_LIMIT[plan]) {
      return json({ error: "Deine Coach-Nachrichten für diese Woche sind aufgebraucht. Ab Montag geht es weiter, oder du holst dir mehr." }, 429);
    }
    if (!chat && used.other >= (OTHER_LIMIT[plan] ?? 40)) return json({ error: "Für diese Woche ist das Limit erreicht." }, 429);
    await admin.from("bs_ai_usage").upsert({ user_id: uid, week, chat: used.chat + (chat ? 1 : 0), other: used.other + (chat ? 0 : 1) });

    const r = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: { "x-api-key": Deno.env.get("ANTHROPIC_API_KEY")!, "anthropic-version": "2023-06-01", "content-type": "application/json" },
      body: JSON.stringify({
        model: Deno.env.get("AI_MODEL") ?? "claude-haiku-5-5",
        max_tokens: body.kind === "json" ? 2000 : 1000,
        messages: [{ role: "user", content: prompt }],
      }),
    });
    const j = await r.json();
    if (!r.ok) return json({ error: "Der Coach ist gerade nicht erreichbar. Versuche es gleich noch einmal." }, 502);
    const text = (j.content ?? []).filter((c: { type: string }) => c.type === "text").map((c: { text: string }) => c.text).join("");
    return json({ text });
  } catch (_e) {
    return json({ error: "Unerwarteter Fehler. Versuche es noch einmal." }, 500);
  }
});
