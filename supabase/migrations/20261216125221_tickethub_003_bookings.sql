/*
# TicketHub 3. Booking, payments, tickets, cancellations

1. New Tables
- `bookings`       : one booking per checkout (references the app user, category, and totals).
                    `reference` is a unique human-readable code (e.g. TH-BUS-8K3QX2).
                    status: pending_payment | confirmed | cancelled | completed.
- `booking_items`  : the seats / quantities inside a booking. For seat-map categories one item per seat
                    (keeps `offering_seat_id`); for quantity categories one row per ticket type with `quantity`.
- `payments`       : Razorpay order/payment lifecycle rows. order_id unique, idempotent via UNIQUE(order_id).
- `tickets`        : one digital ticket per seat / per unit, with unique ticket_code + qr payload.
- `cancellations`  : audit row when a booking is cancelled (reason, refund amount, actor).
2. Security
- RLS on all. Users see ONLY their own bookings/payments/tickets/cancellations (auth.uid()).
- All writes go through service_role edge functions, never direct client inserts.
- service_role gets the grants those functions need.
*/
CREATE TABLE IF NOT EXISTS bookings (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id           uuid NOT NULL DEFAULT auth.uid(),
  reference         text NOT NULL UNIQUE,
  category_id       int NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
  offering_id       int NOT NULL REFERENCES offerings(id) ON DELETE RESTRICT,
  status            text NOT NULL DEFAULT 'pending_payment' CHECK (status IN ('pending_payment','confirmed','cancelled','completed')),
  total_amount      numeric(10,2) NOT NULL CHECK (total_amount >= 0),
  convenience_fee   numeric(10,2) NOT NULL DEFAULT 0,
  created_at        timestamptz NOT NULL DEFAULT now(),
  confirmed_at      timestamptz
);
CREATE INDEX IF NOT EXISTS idx_bookings_user ON bookings(user_id);
CREATE INDEX IF NOT EXISTS idx_bookings_offering ON bookings(offering_id);

CREATE TABLE IF NOT EXISTS booking_items (
  id                serial PRIMARY KEY,
  booking_id        uuid NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
  offering_seat_id  int REFERENCES offering_seats(id) ON DELETE SET NULL,
  ticket_type_id    int REFERENCES ticket_types(id) ON DELETE SET NULL,
  attendee_name     text NOT NULL DEFAULT '',
  attendee_age      int,
  attendee_gender   text NOT NULL DEFAULT '',
  quantity          int NOT NULL DEFAULT 1 CHECK (quantity > 0),
  unit_price        numeric(10,2) NOT NULL CHECK (unit_price >= 0)
);
CREATE INDEX IF NOT EXISTS idx_booking_items_booking ON booking_items(booking_id);

CREATE TABLE IF NOT EXISTS payments (
  id                serial PRIMARY KEY,
  booking_id        uuid NOT NULL REFERENCES bookings(id) ON DELETE RESTRICT,
  order_id          text NOT NULL UNIQUE,
  payment_id        text UNIQUE,
  amount            numeric(10,2) NOT NULL CHECK (amount >= 0),
  status            text NOT NULL DEFAULT 'created' CHECK (status IN ('created','paid','failed','refunded')),
  method            text NOT NULL DEFAULT '',
  idempotency_key   text UNIQUE,
  raw_event         jsonb,
  created_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_payments_booking ON payments(booking_id);

CREATE TABLE IF NOT EXISTS tickets (
  id                serial PRIMARY KEY,
  booking_id        uuid NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
  booking_item_id   int REFERENCES booking_items(id) ON DELETE SET NULL,
  offering_seat_id  int REFERENCES offering_seats(id) ON DELETE SET NULL,
  ticket_code       text NOT NULL UNIQUE,
  qr_payload        text NOT NULL,
  issued_at         timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_tickets_booking ON tickets(booking_id);

CREATE TABLE IF NOT EXISTS cancellations (
  id                serial PRIMARY KEY,
  booking_id        uuid NOT NULL REFERENCES bookings(id) ON DELETE RESTRICT,
  reason            text NOT NULL DEFAULT '',
  refund_amount     numeric(10,2) NOT NULL DEFAULT 0,
  requested_by      uuid,
  created_at        timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE bookings       ENABLE ROW LEVEL SECURITY;
ALTER TABLE booking_items  ENABLE ROW LEVEL SECURITY;
ALTER TABLE payments       ENABLE ROW LEVEL SECURITY;
ALTER TABLE tickets        ENABLE ROW LEVEL SECURITY;
ALTER TABLE cancellations  ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON bookings, payments, tickets, cancellations TO authenticated;
GRANT SELECT ON booking_items TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON bookings, booking_items, payments, tickets, cancellations TO service_role;

DROP POLICY IF EXISTS "bookings_own_read" ON bookings;
CREATE POLICY "bookings_own_read" ON bookings FOR SELECT TO authenticated USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "booking_items_own_read" ON booking_items;
CREATE POLICY "booking_items_own_read" ON booking_items FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM bookings b WHERE b.id = booking_id AND b.user_id = auth.uid()));

DROP POLICY IF EXISTS "payments_own_read" ON payments;
CREATE POLICY "payments_own_read" ON payments FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM bookings b WHERE b.id = booking_id AND b.user_id = auth.uid()));

DROP POLICY IF EXISTS "tickets_own_read" ON tickets;
CREATE POLICY "tickets_own_read" ON tickets FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM bookings b WHERE b.id = booking_id AND b.user_id = auth.uid()));

DROP POLICY IF EXISTS "cancellations_own_read" ON cancellations;
CREATE POLICY "cancellations_own_read" ON cancellations FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM bookings b WHERE b.id = booking_id AND b.user_id = auth.uid()));

DROP POLICY IF EXISTS "bookings_own_update" ON bookings;
CREATE POLICY "bookings_own_update" ON bookings FOR UPDATE TO authenticated
USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);