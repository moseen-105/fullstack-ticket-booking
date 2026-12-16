import { json, error, adminClient, corsHeaders, userClient } from "../shared.ts";

// POST /tickets  { booking_id }
// Returns the authenticated user's confirmed booking + items + tickets (with seat keys).
// The QR payload is signed into the ticket record at issue time; PDFs are rendered client-side.
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });
  try {
    const client = userClient(req);
    const { data: userData, error: uerr } = await client.auth.getUser();
    if (uerr || !userData?.user) return error("Sign in required", 401);

    const bookingId = new URL(req.url).searchParams.get("booking_id");
    const db = adminClient();

    let query = db
      .from("bookings")
      .select(
        `id,reference,status,total_amount,convenience_fee,created_at,confirmed_at,
         offering:offerings(id,title,subtitle,starts_at,ends_at,layout,
           route:routes(code,name,vehicle_class,
             origin:locations!routes_origin_id_fkey(name),
             destination:locations!routes_destination_id_fkey(name)),
           venue:venues(name,address,city:locations(name))),
         category:categories(name,slug),
         booking_items(id,quantity,unit_price,attendee_name,attendee_age,attendee_gender,
           seat:offering_seats(seat_key,zone),
           ticket_type:ticket_types(name,perks)),
         tickets(id,ticket_code,qr_payload,issued_at),
         payments(order_id,payment_id,status,amount,method)`,
      )
      .eq("user_id", userData.user.id)
      .order("created_at", { ascending: false });

    if (bookingId) query = query.eq("id", bookingId);

    const { data, err } = await query;
    if (err) return error(err.message, 500);
    return json({ bookings: data ?? [] });
  } catch (e) {
    return error(e.message, 500);
  }
});
