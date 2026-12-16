import { json, error, adminClient, corsHeaders, userClient } from "../shared.ts";

// POST /pay/verify style endpoint: confirms a payment client-side after checkout.
// body: { order_id, payment_id, signature?, test_token? }
// - Real Razorpay flow: verifies HMAC-SHA256(order_id|payment_id, key_secret) matches signature.
// - Simulated test flow (no keys configured): verifies test_token issued by /pay.
async function hmacSha256Hex(secret: string, payload: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(payload));
  return Array.from(new Uint8Array(sig)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function sha256Hex(payload: string): Promise<string> {
  const h = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(payload));
  return Array.from(new Uint8Array(h)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });
  try {
    const client = userClient(req);
    const { data: userData, error: uerr } = await client.auth.getUser();
    if (uerr || !userData?.user) return error("Sign in required", 401);

    const { order_id, payment_id, signature, test_token } = await req.json();
    if (!order_id) return error("Missing order_id");
    const db = adminClient();

    const { data: payment } = await db
      .from("payments")
      .select("id,booking_id,status,amount,order_id")
      .eq("order_id", order_id)
      .maybeSingle();
    if (!payment) return error("Payment not found", 404);
    if (payment.status === "paid") return json({ verified: true, booking_id: payment.booking_id });

    const { data: booking } = await db.from("bookings").select("user_id").eq("id", payment.booking_id).maybeSingle();
    if (!booking || booking.user_id !== userData.user.id) return error("Not your booking", 403);

    const keySecret = Deno.env.get("RAZORPAY_KEY_SECRET");
    let verified = false;
    let method = "razorpay";
    let paymentId = payment_id ?? "";

    if (keySecret && signature) {
      const expected = await hmacSha256Hex(keySecret, `${order_id}|${payment_id}`);
      verified = expected === signature;
    } else if (order_id.startsWith("order_sim_") && test_token) {
      const expected = await sha256Hex(`${order_id}|${Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!.slice(0, 24)}`);
      verified = expected === test_token;
      method = "test-simulation";
      paymentId = paymentId || `pay_sim_${order_id.slice(10)}`;
    }

    if (!verified) {
      await db.from("payments").update({ status: "failed" }).eq("id", payment.id);
      return error("Payment verification failed", 402);
    }

    await db.from("payments").update({ status: "paid", payment_id: paymentId, method }).eq("id", payment.id);
    await db
      .from("bookings")
      .update({ status: "confirmed", confirmed_at: new Date().toISOString() })
      .eq("id", payment.booking_id)
      .eq("status", "pending_payment");

    // issue one ticket per paid unit
    const { data: items } = await db.from("booking_items").select("id,quantity,offering_seat_id").eq("booking_id", payment.booking_id);
    const { data: already } = await db.from("tickets").select("id").eq("booking_id", payment.booking_id);
    if (!already || already.length === 0) {
      for (const item of items ?? []) {
        for (let i = 0; i < item.quantity; i++) {
          const code = `THX-${crypto.randomUUID().replace(/-/g, "").slice(0, 10).toUpperCase()}`;
          await db.from("tickets").insert({
            booking_id: payment.booking_id,
            booking_item_id: item.id,
            offering_seat_id: i === 0 ? item.offering_seat_id : null,
            ticket_code: code,
            qr_payload: `TICKETHUB|${payment.booking_id}|${code}`,
          });
        }
      }
    }

    return json({ verified: true, booking_id: payment.booking_id });
  } catch (e) {
    return error(e.message, 500);
  }
});
