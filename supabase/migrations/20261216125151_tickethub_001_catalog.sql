/*
# TicketHub 1. Catalog tables

1. New Tables
- `categories`  : ticket categories (bus, train, flight, movie, event) with slug, icon, blurb.
- `providers`   : operators (bus companies, airlines, cinemas, event organisers) per category.
- `locations`   : cities/stations/airports used in search, with a type.
- `routes`      : scheduled services for travel categories (bus/train/flight), with origin/destination,
                  departure/arrival times, duration, provider, and base fare.
- `venues`      : physical places for seated events (cinemas, auditoriums, stadiums, bus/train lounges).
- `offerings`   : the bookable item for a given date (a movie show, an event session, or a date-specific
                  instance of a route). Carries a JSON `layout` describing the seat map or quantity zones.
- `ticket_types`: priced ticket classes per offering (e.g. Silver, Gold, VIP, Sleeper, Economy).
2. Security
- Enable RLS on all six tables.
- Catalog data is public and read-only for the app: SELECT for `anon` + `authenticated`.
- Writes go through admin edge functions using `service_role` (bypasses RLS, but needs grants).
- `service_role` gets full CRUD grants for admin management functions.
*/
CREATE TABLE IF NOT EXISTS categories (
  id         serial PRIMARY KEY,
  slug       text NOT NULL UNIQUE,
  name       text NOT NULL,
  icon       text NOT NULL DEFAULT 'ticket',
  blurb      text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS providers (
  id           serial PRIMARY KEY,
  category_id  int NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
  name         text NOT NULL,
  logo_url     text,
  description  text NOT NULL DEFAULT '',
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_providers_category ON providers(category_id);

CREATE TABLE IF NOT EXISTS locations (
  id         serial PRIMARY KEY,
  name       text NOT NULL,
  type       text NOT NULL CHECK (type IN ('city','station','airport','venue')),
  state      text NOT NULL DEFAULT '',
  UNIQUE (name, type)
);
CREATE INDEX IF NOT EXISTS idx_locations_name ON locations(name);

CREATE TABLE IF NOT EXISTS routes (
  id                serial PRIMARY KEY,
  category_id       int NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
  provider_id       int NOT NULL REFERENCES providers(id) ON DELETE RESTRICT,
  origin_id         int NOT NULL REFERENCES locations(id) ON DELETE RESTRICT,
  destination_id    int NOT NULL REFERENCES locations(id) ON DELETE RESTRICT,
  code              text NOT NULL,
  name              text NOT NULL,
  vehicle_class     text NOT NULL DEFAULT 'Standard',
  departure_time    time NOT NULL,
  arrival_time      time NOT NULL,
  duration_minutes  int NOT NULL,
  base_fare         numeric(10,2) NOT NULL CHECK (base_fare >= 0),
  total_seats       int NOT NULL DEFAULT 0,
  days_of_week      text NOT NULL DEFAULT '1234567',
  created_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_routes_category ON routes(category_id);
CREATE INDEX IF NOT EXISTS idx_routes_origin_dest ON routes(origin_id, destination_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_routes_code ON routes(code);

CREATE TABLE IF NOT EXISTS venues (
  id          serial PRIMARY KEY,
  name        text NOT NULL,
  city_id     int NOT NULL REFERENCES locations(id) ON DELETE RESTRICT,
  address     text NOT NULL DEFAULT '',
  kind        text NOT NULL CHECK (kind IN ('cinema','hall','stadium','terminal')),
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_venues_city ON venues(city_id);

CREATE TABLE IF NOT EXISTS offerings (
  id             serial PRIMARY KEY,
  category_id    int NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
  route_id       int REFERENCES routes(id) ON DELETE SET NULL,
  venue_id       int REFERENCES venues(id) ON DELETE SET NULL,
  provider_id    int REFERENCES providers(id) ON DELETE SET NULL,
  title          text NOT NULL,
  subtitle       text NOT NULL DEFAULT '',
  starts_at      timestamptz NOT NULL,
  ends_at        timestamptz,
  status         text NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled','cancelled','completed')),
  layout         jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_offerings_category_starts ON offerings(category_id, starts_at);
CREATE INDEX IF NOT EXISTS idx_offerings_route ON offerings(route_id);

CREATE TABLE IF NOT EXISTS ticket_types (
  id          serial PRIMARY KEY,
  offering_id int NOT NULL REFERENCES offerings(id) ON DELETE CASCADE,
  name        text NOT NULL,
  price       numeric(10,2) NOT NULL CHECK (price >= 0),
  quantity    int NOT NULL DEFAULT 0,
  perks       text NOT NULL DEFAULT '',
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ticket_types_offering ON ticket_types(offering_id);

ALTER TABLE categories   ENABLE ROW LEVEL SECURITY;
ALTER TABLE providers    ENABLE ROW LEVEL SECURITY;
ALTER TABLE locations    ENABLE ROW LEVEL SECURITY;
ALTER TABLE routes       ENABLE ROW LEVEL SECURITY;
ALTER TABLE venues       ENABLE ROW LEVEL SECURITY;
ALTER TABLE offerings    ENABLE ROW LEVEL SECURITY;
ALTER TABLE ticket_types ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON categories, providers, locations, routes, venues, offerings, ticket_types TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON categories, providers, locations, routes, venues, offerings, ticket_types TO service_role;

DROP POLICY IF EXISTS "catalog_public_read" ON categories;
CREATE POLICY "catalog_public_read" ON categories FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "catalog_public_read" ON providers;
CREATE POLICY "catalog_public_read" ON providers FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "catalog_public_read" ON locations;
CREATE POLICY "catalog_public_read" ON locations FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "catalog_public_read" ON routes;
CREATE POLICY "catalog_public_read" ON routes FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "catalog_public_read" ON venues;
CREATE POLICY "catalog_public_read" ON venues FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "catalog_public_read" ON offerings;
CREATE POLICY "catalog_public_read" ON offerings FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "catalog_public_read" ON ticket_types;
CREATE POLICY "catalog_public_read" ON ticket_types FOR SELECT TO anon, authenticated USING (true);