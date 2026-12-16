import { json, error, adminClient, corsHeaders } from "../shared.ts";

// GET /search?category=bus&from=Mumbai&to=Pune&date=2026-12-20&query=
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });
  try {
    const url = new URL(req.url);
    const category = url.searchParams.get("category") ?? "";
    const from = url.searchParams.get("from") ?? "";
    const to = url.searchParams.get("to") ?? "";
    const date = url.searchParams.get("date") ?? "";
    const q = url.searchParams.get("query") ?? "";
    const db = adminClient();

    const { data: cat } = await db.from("categories").select("id").eq("slug", category).maybeSingle();
    if (!cat) return json({ results: [] });

    let query = db
      .from("offerings")
      .select(
        `id,title,subtitle,starts_at,ends_at,status,layout,
         route:routes(code,name,vehicle_class,base_fare,
           origin:locations!routes_origin_id_fkey(name),
           destination:locations!routes_destination_id_fkey(name),
           provider:providers(name)),
         venue:venues(name,city:locations(name)),
         provider:providers(name),
         ticket_types(id,name,price,quantity,perks)`,
      )
      .eq("category_id", cat.id)
      .eq("status", "scheduled")
      .order("starts_at")
      .limit(60);

    if (category === "bus" || category === "train" || category === "flight") {
      if (from) query = query.eq("routes.origin_id", null); // replaced below
    }

    // Fetch broader result set and filter in-memory for flexibility
    const { data: all, err } = await db
      .from("offerings")
      .select(
        `id,title,subtitle,starts_at,ends_at,status,layout,category_id,
         route:routes(id,code,name,vehicle_class,base_fare,
           origin:locations!routes_origin_id_fkey(id,name),
           destination:locations!routes_destination_id_fkey(id,name),
           provider:providers(name)),
         venue:venues(id,name,city:locations(name)),
         provider:providers(name),
         ticket_types(id,name,price,quantity,perks)`,
      )
      .eq("category_id", cat.id)
      .eq("status", "scheduled")
      .gte("starts_at", date ? `${date}T00:00:00Z` : new Date().toISOString())
      .order("starts_at")
      .limit(200);
    if (err) return error(err.message, 500);

    let results = all ?? [];
    const norm = (s: string) => (s ?? "").toLowerCase();
    if (category === "bus" || category === "train" || category === "flight") {
      const { data: locs } = await db.from("locations").select("id,name").eq("type", "city");
      const locMap = new Map((locs ?? []).map((l) => [norm(l.name), l.id]));
      const fromId = from ? locMap.get(norm(from)) : null;
      const toId = to ? locMap.get(norm(to)) : null;
      results = results.filter((o: any) => {
        if (!o.route) return false;
        if (fromId && o.route.origin?.id !== fromId) return false;
        if (toId && o.route.destination?.id !== toId) return false;
        if (date && !o.starts_at?.startsWith(date)) return false;
        return true;
      });
    } else if (category === "movie" || category === "event") {
      results = results.filter((o: any) => {
        if (date && !o.starts_at?.startsWith(date)) return false;
        if (q && !norm(o.title).includes(norm(q)) && !norm(o.subtitle).includes(norm(q))) return false;
        return true;
      });
    }

    return json({ results: results.slice(0, 60) });
  } catch (e) {
    return error(e.message, 500);
  }
});
