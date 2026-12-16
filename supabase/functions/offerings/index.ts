import { json, error, adminClient, corsHeaders } from "../shared.ts";

// GET /offerings?id=123  -> offering detail + ticket types + seat map summary
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });
  try {
    const id = Number(new URL(req.url).searchParams.get("id"));
    if (!id) return error("Missing offering id");
    const db = adminClient();

    const { data: offering, err } = await db
      .from("offerings")
      .select(
        `id,title,subtitle,starts_at,ends_at,status,layout,
         category:categories(slug,name),
         route:routes(code,name,vehicle_class,base_fare,
           origin:locations!routes_origin_id_fkey(name),
           destination:locations!routes_destination_id_fkey(name),
           provider:providers(name)),
         venue:venues(name,address,city:locations(name)),
         provider:providers(name),
         ticket_types(id,name,price,quantity,perks)`,
      )
      .eq("id", id)
      .maybeSingle();
    if (err) return error(err.message, 500);
    if (!offering) return error("Offering not found", 404);

    const { data: seats } = await db
      .from("offering_seats")
      .select("id,seat_key,zone,status,ticket_type_id")
      .eq("offering_id", id)
      .order("id");

    return json({ offering, seats: seats ?? [] });
  } catch (e) {
    return error(e.message, 500);
  }
});
