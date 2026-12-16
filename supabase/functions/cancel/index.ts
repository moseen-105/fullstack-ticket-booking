import { json, error, adminClient, corsHeaders, userClient } from "../shared.ts";

// POST /cancel  { booking_id, reason }
// Cancels a confirmed booking: releases seat holds back to inventory (or returns quantity),
// marks booking cancelled, records a cancellation row, marks payment refunded.
// Cancellation allowed up to 2 hours before departure/showtime.
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });
  try {
    const client = userClient(req);
    const { data: userData, error: uerr } = await client.auth.getUser();
    if (uerr || !userData?.user) return error("Sign in required", 401);

    const { booking_id, reason } = await req.json();
    if (!booking_id) return error("Missing booking_id");
    const db = adminClient();

    const { data: booking } = await db
      .from("bookings")
      .select("id,user_id,status,offering_id,total_amount,convenience_fee,offering:offerings(starts_at)")
      .eq("id", booking_id)
      .maybeSingle();
    if (!booking) return error("Booking not found", 404);
    if (booking.user_id !== userData.user.id) return error("Not your booking", 403);
    if (booking.status !== "confirmed" && booking.status !== "pending_payment")
      return error("This booking can no longer be cancelled");

    const startsAt = booking.offering?.starts_at ? new Date(booking.offering.starts_at) : null;
    if (startsAt && startsAt.getTime() - Date.now() < 2 * 60 * 60 * 1000)
      return error("Cancellations close 2 hours before departure");

    // release seats
    await db
      .from("offering_seats")
      .update({ status: "available", hold_token: null, hold_expires_at: null, held_by: null })
      .eq("offering_id", booking.offering_id)
      .eq("held_by", booking_id as any);

    // return quantity inventory
    const { data: items } = await db
      .from("booking_items")
      .select("id,ticket_type_id,quantity,offering_seat_id")
      .eq("booking_id", booking_id);
    for (const item of items ?? []) {
      if (!item.offering_seat_id && item.ticket_type_id) {
        const { data: tt } = await db.from("ticket_types").select("quantity").eq("id", item.ticket_type_id).maybeSingle();
        if (tt) {
          await db
            .from("ticket_types")
            .update({ quantity: tt.quantity + item.quantity })
            .eq("id", item.ticket_type_id);
        }
      }
    }

    await db.from("bookings").update({ status: "cancelled" }).eq("id", booking_id);
    await db.from("payments").update({ status: "refunded" }).eq("booking_id", booking_id).eq("status", "paid");
    await db.from("tickets").delete().eq("booking_id", booking_id);
    await db.from("cancellations").insert({
      booking_id,
      reason: reason ?? "",
      refund_amount: Number(booking.total_amount) + Number(booking.convenience_fee),
      requested_by: userData.user.id,
    });

    return json({ cancelled: true, refund_amount: Number(booking.total_amount) + Number(booking.convenience_fee) });
  } catch (e) {
    return error(e.message, 500);
  }
});
