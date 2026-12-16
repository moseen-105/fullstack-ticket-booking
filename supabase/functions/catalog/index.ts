import { json, error, adminClient } from "../shared.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeadersShared() });
  try {
    const db = adminClient();
    const { data, err } = await db.from("categories").select("*").order("id");
    if (err) return error(err.message, 500);
    const locations = await db.from("locations").select("*").order("name");
    return json({ categories: data, locations: locations.data ?? [] });
  } catch (e) {
    return error(e.message, 500);
  }
});

function corsHeadersShared() {
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
    "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
  };
}
