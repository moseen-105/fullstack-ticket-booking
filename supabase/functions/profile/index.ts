import { json, error, corsHeaders, userClient, adminClient } from "../shared.ts";

// GET  /profile -> own profile
// PUT  /profile { full_name, phone } -> update own name/phone only
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });
  try {
    const client = userClient(req);
    const { data: userData, error: uerr } = await client.auth.getUser();
    if (uerr || !userData?.user) return error("Sign in required", 401);
    const db = adminClient();

    if (req.method === "GET") {
      const { data: profile } = await db.from("profiles").select("*").eq("id", userData.user.id).maybeSingle();
      return json({ profile });
    }

    if (req.method === "PUT") {
      const body = await req.json();
      const update: Record<string, string> = {};
      if (typeof body.full_name === "string") update.full_name = body.full_name.slice(0, 120);
      if (typeof body.phone === "string") update.phone = body.phone.slice(0, 20);
      const { data, err } = await db
        .from("profiles")
        .update(update)
        .eq("id", userData.user.id)
        .select("*")
        .single();
      if (err) return error(err.message, 500);
      return json({ profile: data });
    }

    return error("Method not allowed", 405);
  } catch (e) {
    return error(e.message, 500);
  }
});
