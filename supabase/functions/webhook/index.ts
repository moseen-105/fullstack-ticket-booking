import { json, error, adminClient, corsHeaders } from "../shared.ts";

// POST /webhook  (Razorpay payment_link / payment events)
// Verifies X-Razorpay-Signature HMAC-SHA256 against RAZORPAY_WEBHOOK_SECRET, then marks the
// payment + booking paid. Idempotent: a payment_id can only ever be recorded once (UNIQUE).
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

async function confirmBooking(db: ReturnType<typeof adminClient>, orderId: string, paymentId: string, method: string) {
  const { data: payment } = await db.from("payments").select("id,booking_id,status").eq("order_id", orderId).maybeSingle();
  if (!payment) return;
  if (payment.status === "paid") return; // idempotent
  await db.from("payments").update({ status: "paid", payment_id: paymentId, method }).eq("id", payment.id);
  await db
    .from("bookings")
    .update({ status: "confirmed", confirmed_at: new Date().toISOString() })
    .eq("id", payment.booking_id)
    .eq("status", "pending_payment");
  // issue one ticket per paid item
  const { data: items } = await db.from("booking_items").select("id,quantity,offering_seat_id").eq("booking_id", payment.booking_id);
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

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });
  try {
    const raw = await req.text();
    const sig = req.headers.get("X-Razorpay-Signature") ?? "";
    const secret = Deno.env.get("RAZORPAY_WEBHOOK_SECRET") ?? "";
    if (!secret) return json({ note: "webhook secret not configured, event ignored" });

    const expected = await hmacSha256Hex(secret, raw);
    if (expected !== sig) return error("Invalid signature", 401);

    const event = JSON.parse(raw);
    const type = event.event ?? "";
    const db = adminClient();

    if (type === "payment.captured" || type === "order.paid") {
      const entity = event.payload?.payment?.entity ?? event.payload?.order?.entity;
      const orderId = entity?.order_id ?? entity?.id;
      const paymentId = entity?.id ?? "";
      if (orderId) await confirmBooking(db, orderId, paymentId, entity?.method ?? "razorpay");
    } else if (type === "payment.failed") {
      const entity = event.payload?.payment?.entity;
      if (entity?.order_id) {
        await db.from("payments").update({ status: "failed" }).eq("order_id", entity.order_id);
      }
    }
    return json({ received: true });
  } catch (e) {
    return error(e.message, 500);
  }
});
