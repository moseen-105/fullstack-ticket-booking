/*
# TicketHub 2. Seat inventory

1. New Tables
- `offering_seats` : the seat inventory for one offering (one row per seat). A seat is identified by
  a stable `seat_key` (e.g. "S1-05") per offering. State machine:
    'available' -> 'held' (temporary hold with `hold_token` + `hold_expires_at`) -> 'sold' (after payment).
  `held_by` stores the booking uuid currently holding the seat so expired holds can be reclaimed.
2. Security
- RLS enabled. Inventory is readable by everyone (needed to render the seat map),
  but writes only happen through `service_role` edge functions / SQL functions (atomic booking logic).
*/
CREATE TABLE IF NOT EXISTS offering_seats (
  id               serial PRIMARY KEY,
  offering_id      int NOT NULL REFERENCES offerings(id) ON DELETE CASCADE,
  ticket_type_id   int NOT NULL REFERENCES ticket_types(id) ON DELETE RESTRICT,
  seat_key         text NOT NULL,
  zone             text NOT NULL DEFAULT '',
  status           text NOT NULL DEFAULT 'available' CHECK (status IN ('available','held','sold','blocked')),
  hold_token       uuid,
  hold_expires_at  timestamptz,
  held_by          uuid,
  created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_offering_seats_offering ON offering_seats(offering_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_offering_seats ON offering_seats(offering_id, seat_key);
CREATE INDEX IF NOT EXISTS idx_offering_seats_status ON offering_seats(offering_id, status);

ALTER TABLE offering_seats ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON offering_seats TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON offering_seats TO service_role;

DROP POLICY IF EXISTS "seats_public_read" ON offering_seats;
CREATE POLICY "seats_public_read" ON offering_seats FOR SELECT TO anon, authenticated USING (true);