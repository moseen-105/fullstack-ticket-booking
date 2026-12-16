import { json, error, adminClient, corsHeaders, userClient } from "../shared.ts";

// POST /pay  { booking_id }
// Creates a Razorpay order for the booking total (test mode). The secret is only ever read here.
// Falls back to a simulated order when RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET are not configured,
// clearly flagged as test simulation (never a fake success - payment still must be verified).
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });
  try {
    const client = userClient(req);
    const { data: userData, error: uerr } = await client.auth.getUser();
    if (uerr || !userData?.user) return error("Sign in required", 401);

    const { booking_id } = await req.json();
    if (!booking_id) return error("Missing booking_id");
    const db = adminClient();

    const { data: booking } = await db
      .from("bookings")
      .select("id,reference,user_id,status,total_amount,convenience_fee")
      .eq("id", booking_id)
      .maybeSingle();
    if (!booking) return error("Booking not found", 404);
    if (booking.user_id !== userData.user.id) return error("Not your booking", 403);
    if (booking.status !== "pending_payment") return error("Booking is not awaiting payment");

    // Idempotency: return existing order if one was already created for this booking
    const { data: existing } = await db
      .from("payments")
      .select("order_id,amount,status")
      .eq("booking_id", booking_id)
      .eq("status", "created")
      .maybeSingle();
    if (existing) return json({ order_id: existing.order_id, amount: existing.amount, key_id: Deno.env.get("RAZORPAY_KEY_ID") ?? "" });

    const amountPaise = Math.round((Number(booking.total_amount) + Number(booking.convenience_fee)) * 100);
    const keyId = Deno.env.get("RAZORPAY_KEY_ID");
    const keySecret = Deno.env.get("RAZORPAY_KEY_SECRET");

    let orderId: string;
    let simulated = false;
    if (keyId && keySecret) {
      const res = await fetch("https://api.razorpay.com/v1/orders", {
        method: "POST",
        headers: {
          Authorization: `Basic ${btoa(`${keyId}:${keySecret}`)}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          amount: amountPaise,
          currency: "INR",
          receipt: booking.reference,
          notes: { booking_id: booking.id },
        }),
      });
      if (!res.ok) {
        const t = await res.text();
        return error(`Razorpay order failed: ${t}`, 502);
      }
      const order = await res.json();
      orderId = order.id;
    } else {
      // Test simulation: no Razorpay keys configured. The client still goes through /pay/verify,
      // which requires a valid HMAC signature - simulated orders get a server-issued test token.
      simulated = true;
      orderId = `order_sim_${crypto.randomUUID().replace(/-/g, "").slice(0, 14)}`;
    }

    await db.from("payments").insert({
      booking_id: booking.id,
      order_id: orderId,
      amount: amountPaise / 100,
      status: "created",
    });

    const test_token = simulated
      ? await crypto.subtle
        .digest("SHA-256", new TextEncoder().encode(`${orderId}|${Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!.slice(0, 24)}`))
        .then((h) => Array.from(new Uint8Array(h)).map((b) => b.toString(16).padStart(2, "0")).join(""))
      : undefined;

    return json({
      order_id: orderId,
      amount: amountPaise,
      currency: "INR",
      key_id: keyId ?? "",
      simulated,
      test_token,
    });
  } catch (e) {
    return error(e.message, 500);
  }
});
