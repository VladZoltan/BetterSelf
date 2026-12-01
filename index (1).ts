// Better Self V2.5: Vorlage für den Stripe-Webhook (Edge Function "stripe-webhook")
// Erst einrichten, wenn du echte Zahlungen freischalten willst. Siehe ANLEITUNG.txt, Teil C.
// Geheimnisse: STRIPE_SECRET_KEY, STRIPE_WEBHOOK_SECRET und die 6 Preis-IDs:
// PRICE_PLUS_M, PRICE_PLUS_Y, PRICE_PREMIUM_M, PRICE_PREMIUM_Y, PRICE_UNIVERSE_M, PRICE_UNIVERSE_Y
import Stripe from "npm:stripe@14.25.0";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY")!, { apiVersion: "2023-10-16" });
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

function tierOf(priceId: string): string {
  const map: Record<string, string> = {};
  for (const [env, tier] of [["PRICE_PLUS_M", "plus"], ["PRICE_PLUS_Y", "plus"], ["PRICE_PREMIUM_M", "premium"], ["PRICE_PREMIUM_Y", "premium"], ["PRICE_UNIVERSE_M", "universe"], ["PRICE_UNIVERSE_Y", "universe"]]) {
    const id = Deno.env.get(env);
    if (id) map[id] = tier;
  }
  return map[priceId] ?? "free";
}

async function saveSub(sub: Stripe.Subscription, userId?: string | null) {
  const active = ["active", "trialing", "past_due"].includes(sub.status);
  const tier = active ? tierOf(sub.items.data[0]?.price.id ?? "") : "free";
  const row = {
    plan: tier,
    expires_at: new Date(sub.current_period_end * 1000).toISOString(),
    stripe_customer: String(sub.customer),
    stripe_sub: sub.id,
    updated_at: new Date().toISOString(),
  };
  if (userId) await admin.from("bs_plans").upsert({ user_id: userId, ...row });
  else await admin.from("bs_plans").update(row).eq("stripe_sub", sub.id);
  if (userId) await admin.from("bs_events").insert({ uid: userId, ev: "plan_" + tier });
}

Deno.serve(async (req) => {
  const sig = req.headers.get("stripe-signature") ?? "";
  const raw = await req.text();
  let event: Stripe.Event;
  try {
    event = await stripe.webhooks.constructEventAsync(raw, sig, Deno.env.get("STRIPE_WEBHOOK_SECRET")!, undefined, Stripe.createSubtleCryptoProvider());
  } catch (_e) {
    return new Response("Ungültige Signatur", { status: 400 });
  }
  try {
    if (event.type === "checkout.session.completed") {
      const s = event.data.object as Stripe.Checkout.Session;
      if (s.subscription && s.client_reference_id) {
        const sub = await stripe.subscriptions.retrieve(String(s.subscription));
        await saveSub(sub, s.client_reference_id);
      }
    } else if (event.type === "customer.subscription.updated" || event.type === "customer.subscription.deleted") {
      await saveSub(event.data.object as Stripe.Subscription, null);
    }
  } catch (_e) {
    return new Response("Fehler", { status: 500 });
  }
  return new Response("ok", { status: 200 });
});
