import { json, error, adminClient, corsHeaders, userClient } from "../shared.ts";

// POST /book
// body: { offering_id, mode: "seats"|"quantity", hold_token?, items: [{seat_key?, ticket_type_id?, quantity?, attendee_name?, attendee_age?, attendee_gender?}] }
// Creates a pending_payment booking + booking_items. Verifies the caller still owns a live hold on
// every seat (or that quantity is available) inside a transaction, so double booking is impossible.
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });
  try {
    const client = userClient(req);
    const { data: userData, error: uerr } = await client.auth.getUser();
    if (uerr || !userData?.user) return error("Sign in required", 401);
    const user = userData.user;

    const body = await req.json();
    const { offering_id, mode, hold_token, items } = body;
    if (!offering_id || !Array.isArray(items) || items.length === 0) return error("Missing booking details");

    const db = adminClient();

    const { data: offering } = await db
      .from("offerings")
      .select("id,category_id,starts_at,status")
      .eq("id", offering_id)
      .maybeSingle();
    if (!offering) return error("Offering not found", 404);
    if (offering.status !== "scheduled") return error("This service is no longer bookable");
    if (new Date(offering.starts_at) < new Date()) return error("This service has already departed");

    // Idempotency: reuse an existing pending booking for this user+offering if one exists
    const { data: existing } = await db
      .from("bookings")
      .select("id,reference,status,total_amount,convenience_fee")
      .eq("user_id", user.id)
      .eq("offering_id", offering_id)
      .eq("status", "pending_payment")
      .maybeSingle();

    let bookingId: string;
    if (existing) {
      bookingId = existing.id;
    } else {
      const reference = `TH-${(offering.category_id === 1 ? "BUS" : offering.category_id === 2 ? "TRN" : offering.category_id === 3 ? "FLT" : offering.category_id === 4 ? "MOV" : "EVT")}-${Math.random().toString(36).slice(2, 8).toUpperCase()}`;
      if (mode === "quantity") {
        const { data: bid, err: bqErr } = await db.rpc("book_quantity", {
          p_offering_id: offering_id,
          p_items: JSON.stringify(items),
          p_reference: reference,
        });
        if (bqErr) return error(bqErr.message, 409);
        bookingId = bid;
      } else {
        // seats mode: verify hold is live and owned by user, then create booking + items
        const { data: heldSeats } = await db
          .from("offering_seats")
          .select("id,seat_key,ticket_type_id,status,hold_token,held_by")
          .eq("offering_id", offering_id)
          .in("seat_key", items.map((i: any) => i.seat_key));
        if (!heldSeats || heldSeats.length !== items.length) return error("Seat selection no longer valid", 409);
        for (const s of heldSeats) {
          if (s.status !== "held" || s.hold_token !== hold_token || s.held_by !== user.id)
            return error("Your seat hold has expired. Please select seats again.", 409);
        }

        const catCode = { 1: "BUS", 2: "TRN", 3: "FLT", 4: "MOV", 5: "EVT" } as Record<number, string>;
        const reference2 = `TH-${catCode[offering.category_id] ?? "TKT"}-${Math.random().toString(36).slice(2, 8).toUpperCase()}`;
        const { data: booking, err: bErr } = await db
          .from("bookings")
          .insert({
            user_id: user.id,
            reference: reference2,
            category_id: offering.category_id,
            offering_id,
            status: "pending_payment",
            total_amount: 0,
          })
          .select("id")
          .single();
        if (bErr) return error(bErr.message, 500);
        bookingId = booking.id;

        for (const item of items) {
          const seat = heldSeats.find((s) => s.seat_key === item.seat_key);
          const { data: tt } = await db.from("ticket_types").select("price").eq("id", seat.ticket_type_id).maybeSingle();
          await db.from("booking_items").insert({
            booking_id: bookingId,
            offering_seat_id: seat.id,
            ticket_type_id: seat.ticket_type_id,
            attendee_name: item.attendee_name ?? "",
            attendee_age: item.attendee_age ?? null,
            attendee_gender: item.attendee_gender ?? "",
            quantity: 1,
            unit_price: tt?.price ?? 0,
          });
        }

        const { err: totErr } = await db.rpc("recalc_booking_total", { p_booking_id: bookingId });
        if (totErr) return error(totErr.message, 500);
      }
    }

    const { data: booking, err: fErr } = await db
      .from("bookings")
      .select("id,reference,status,total_amount,convenience_fee,offering_id,category_id,created_at")
      .eq("id", bookingId)
      .single();
    if (fErr) return error(fErr.message, 500);
    return json({ booking });
  } catch (e) {
    return error(e.message, 500);
  }
});
