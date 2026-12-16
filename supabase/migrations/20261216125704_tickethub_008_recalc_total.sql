/*
# TicketHub 8. Booking total recalculation

1. Functions
- `recalc_booking_total(p_booking_id uuid)` : recomputes a booking's total from its items and
  applies a 2% convenience fee. Used after booking items are inserted.
2. Security
- SECURITY DEFINER, execute granted to service_role only (called from edge functions).
*/
CREATE OR REPLACE FUNCTION recalc_booking_total(p_booking_id uuid)
RETURNS numeric
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_total numeric;
BEGIN
  SELECT COALESCE(SUM(quantity * unit_price), 0) INTO v_total
    FROM booking_items WHERE booking_id = p_booking_id;
  UPDATE bookings
     SET total_amount = v_total, convenience_fee = round(v_total * 0.02, 2)
   WHERE id = p_booking_id;
  RETURN v_total;
END;
$$;

REVOKE EXECUTE ON FUNCTION recalc_booking_total(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION recalc_booking_total(uuid) TO service_role;