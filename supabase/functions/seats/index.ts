import { json, error, adminClient, corsHeaders, userClient } from "../shared.ts";

// POST /seats  { offering_id, action: "hold" | "release", seat_keys: [], token?: uuid, minutes?: 10 }
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });
  try {
    const auth = req.headers.get("Authorization") ?? "";
    const client = userClient(req);
    const { data: userData, error: uerr } = await client.auth.getUser();
    if (uerr || !userData?.user) return error("Sign in required", 401);

    const { offering_id, action, seat_keys, token, minutes } = await req.json();
    if (!offering_id) return error("Missing offering_id");
    const db = adminClient();

    if (action === "hold") {
      if (!Array.isArray(seat_keys) || seat_keys.length === 0) return error("No seats selected");
      if (seat_keys.length > 10) return error("Maximum 10 seats per booking");
      const { data, err: rpcErr } = await db.rpc("hold_seats", {
        p_offering_id: offering_id,
        p_seat_keys: seat_keys,
        p_minutes: Math.min(Math.max(minutes ?? 10, 5), 15),
      });
      if (rpcErr) return error(rpcErr.message, 409);
      const result = data?.[0];
      if (!result?.ok) return error(result?.message ?? "Seats unavailable", 409);
      return json({ hold_token: result.hold_token, expires_in_minutes: minutes ?? 10 });
    }

    if (action === "release") {
      if (!token) return error("Missing hold token");
      await db.rpc("release_hold", { p_offering_id: offering_id, p_token: token });
      return json({ released: true });
    }

    return error("Unknown action");
  } catch (e) {
    return error(e.message, 500);
  }
});
