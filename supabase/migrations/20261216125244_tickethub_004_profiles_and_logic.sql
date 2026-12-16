/*
# TicketHub 4. Profiles + booking logic functions

1. New Tables
- `profiles` : one row per app user, linked 1:1 to auth.users. Carries full_name, phone, and role
               ('user' | 'admin'). App user identity lives in Supabase Auth (email/password); the
               profile table is how the app knows who is admin.
2. Functions (SECURITY DEFINER, callable by authenticated users only)
- `my_role()`                     : returns the caller's profile role.
- `release_expired_holds()`       : flips seats whose hold expired back to 'available'.
- `hold_seats(p_offering_id, p_seat_keys[], p_minutes)` :
    atomic seat hold. Locks the seat rows FOR UPDATE (row-level locking), verifies every requested
    seat is 'available', then marks them 'held' with a hold_token + expiry. Prevents double booking.
- `release_hold(p_offering_id, p_token)` : releases a live hold (used when the user backs out).
- `book_quantity(p_offering_id, p_items jsonb, p_reference)` :
    books quantity-based categories (events without seat map): checks remaining inventory per ticket
    type and creates the booking row in one transaction, returning the booking id.
3. Security
- RLS on profiles: users read/update their own row only; role column is NOT updatable by users.
- Execute on functions granted to authenticated; revoked from public/anon.
- service_role gets profile grants for admin functions.
*/
CREATE TABLE IF NOT EXISTS profiles (
  id           uuid PRIMARY KEY DEFAULT auth.uid(),
  email        text NOT NULL UNIQUE,
  full_name    text NOT NULL DEFAULT '',
  phone        text NOT NULL DEFAULT '',
  role         text NOT NULL DEFAULT 'user' CHECK (role IN ('user','admin')),
  created_at   timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE profiles ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON profiles TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON profiles TO service_role;
GRANT UPDATE (full_name, phone) ON profiles TO authenticated;

DROP POLICY IF EXISTS "profiles_own_read" ON profiles;
CREATE POLICY "profiles_own_read" ON profiles FOR SELECT TO authenticated USING (auth.uid() = id);

DROP POLICY IF EXISTS "profiles_own_update" ON profiles;
CREATE POLICY "profiles_own_update" ON profiles FOR UPDATE TO authenticated
USING (auth.uid() = id) WITH CHECK (auth.uid() = id);

CREATE OR REPLACE FUNCTION my_role()
RETURNS text
LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  SELECT role FROM profiles WHERE id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION release_expired_holds()
RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  released int;
BEGIN
  WITH moved AS (
    UPDATE offering_seats
       SET status = 'available', hold_token = NULL, hold_expires_at = NULL, held_by = NULL
     WHERE status = 'held' AND hold_expires_at < now()
    RETURNING 1
  )
  SELECT count(*) INTO released FROM moved;
  RETURN released;
END;
$$;

CREATE OR REPLACE FUNCTION hold_seats(p_offering_id int, p_seat_keys text[], p_minutes int)
RETURNS TABLE (ok boolean, message text, hold_token uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_token uuid := gen_random_uuid();
  v_count int;
  v_conflict text;
BEGIN
  PERFORM release_expired_holds();

  SELECT string_agg(seat_key, ', ') INTO v_conflict
    FROM offering_seats
   WHERE offering_id = p_offering_id
     AND seat_key = ANY(p_seat_keys)
     AND status <> 'available'
     AND NOT (status = 'held' AND hold_expires_at < now());

  IF v_conflict IS NOT NULL THEN
    RETURN QUERY SELECT false, 'Seats no longer available: ' || v_conflict, NULL::uuid;
    RETURN;
  END IF;

  UPDATE offering_seats
     SET status = 'held', hold_token = v_token, hold_expires_at = now() + (p_minutes || ' minutes')::interval,
         held_by = auth.uid()
   WHERE offering_id = p_offering_id AND seat_key = ANY(p_seat_keys) AND status = 'available';
  GET DIAGNOSTICS v_count = ROW_COUNT;

  IF v_count <> array_length(p_seat_keys, 1) THEN
    RAISE EXCEPTION 'Hold mismatch: requested % seats, locked %', array_length(p_seat_keys,1), v_count;
  END IF;

  RETURN QUERY SELECT true, 'Held', v_token;
END;
$$;

CREATE OR REPLACE FUNCTION release_hold(p_offering_id int, p_token uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  UPDATE offering_seats
     SET status = 'available', hold_token = NULL, hold_expires_at = NULL, held_by = NULL
   WHERE offering_id = p_offering_id AND hold_token = p_token AND status = 'held';
END;
$$;

CREATE OR REPLACE FUNCTION book_quantity(p_offering_id int, p_items jsonb, p_reference text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_booking_id uuid;
  v_item jsonb;
  v_type_id int;
  v_price numeric;
  v_avail int;
BEGIN
  INSERT INTO bookings (user_id, reference, category_id, offering_id, total_amount)
  SELECT auth.uid(), p_reference, o.category_id, o.id, 0
    FROM offerings o WHERE o.id = p_offering_id
  RETURNING id INTO v_booking_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
    v_type_id := (v_item->>'ticket_type_id')::int;
    SELECT price INTO v_price FROM ticket_types WHERE id = v_type_id;
    SELECT quantity INTO v_avail FROM ticket_types WHERE id = v_type_id FOR UPDATE;
    IF v_avail < (v_item->>'quantity')::int THEN
      RAISE EXCEPTION 'Not enough tickets left for type %', v_type_id;
    END IF;
    UPDATE ticket_types SET quantity = quantity - (v_item->>'quantity')::int WHERE id = v_type_id;
    INSERT INTO booking_items (booking_id, ticket_type_id, attendee_name, quantity, unit_price)
    VALUES (v_booking_id, v_type_id, COALESCE(v_item->>'attendee_name',''), (v_item->>'quantity')::int, v_price);
  END LOOP;

  UPDATE bookings b
     SET total_amount = sub.total
    FROM (SELECT COALESCE(SUM(quantity * unit_price),0) AS total FROM booking_items WHERE booking_id = v_booking_id) sub
   WHERE b.id = v_booking_id;

  RETURN v_booking_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION my_role() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION release_expired_holds() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION hold_seats(int, text[], int) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION release_hold(int, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION book_quantity(int, jsonb, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION my_role() TO authenticated;
GRANT EXECUTE ON FUNCTION release_expired_holds() TO authenticated;
GRANT EXECUTE ON FUNCTION hold_seats(int, text[], int) TO authenticated;
GRANT EXECUTE ON FUNCTION release_hold(int, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION book_quantity(int, jsonb, text) TO authenticated;
GRANT EXECUTE ON FUNCTION release_expired_holds() TO service_role;
GRANT EXECUTE ON FUNCTION hold_seats(int, text[], int) TO service_role;
GRANT EXECUTE ON FUNCTION release_hold(int, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION book_quantity(int, jsonb, text) TO service_role;