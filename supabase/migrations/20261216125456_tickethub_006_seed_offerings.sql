/*
# TicketHub 6. Seed offerings + layouts + seat inventory

Creates the bookable offerings:
- BUS: date-specific instances for the next 14 days for routes NB-1001 / NB-1002 / VR-2001,
       layout = 10 rows x 4 seats, 1-2 ticket types.
- TRAIN: 14 days for IR-12916 / DR-12607, 2 classes (Standard + Premium).
- FLIGHT: 14 days for IB-6E213 / AV-UK871, Economy and Premium.
- MOVIE: today + tomorrow, 3 shows per day at PVR Phoenix Mills (Mumbai), 10x12 layout,
         Silver (rows 1-5) / Gold (rows 6-8) / Recliner (rows 9-10) ticket types.
- EVENT: 4 upcoming events; one uses a real seat map, three use quantity-based ticket types.
Seats are generated from the layout into offering_seats. Runs only when offerings is empty.
*/
DO $$
DECLARE
  v_bus int; v_train int; v_flight int; v_movie int; v_event int;
  v_off int; v_tt_a int; v_tt_b int; v_tt_c int;
  r_route record;
  v_d date; v_dow int; v_day_offset int; v_show time; v_row int; v_col int; v_venue int;
  v_zone text; v_movie_title text; v_dep time; v_arr time;
  v_shows time[] := ARRAY[time '10:30', time '14:15', time '19:45'];
  v_titles text[] := ARRAY['Dune: Part Two','Oppenheimer'];
BEGIN
  SELECT id INTO v_bus FROM categories WHERE slug='bus';
  SELECT id INTO v_train FROM categories WHERE slug='train';
  SELECT id INTO v_flight FROM categories WHERE slug='flight';
  SELECT id INTO v_movie FROM categories WHERE slug='movie';
  SELECT id INTO v_event FROM categories WHERE slug='event';

  IF (SELECT count(*) FROM offerings) > 0 THEN RETURN; END IF;

  -- BUS + TRAIN + FLIGHT: instances for next 14 days
  FOR r_route IN
    SELECT r.*, c.slug AS cat_slug FROM routes r JOIN categories c ON c.id = r.category_id
  LOOP
    v_dep := r_route.departure_time;
    v_arr := r_route.arrival_time;
    FOR v_day_offset IN 0..13 LOOP
      v_d := current_date + v_day_offset;
      v_dow := extract(dow from v_d)::int; -- 0=Sun..6=Sat
      v_dow := CASE WHEN v_dow = 0 THEN 7 ELSE v_dow END; -- 1=Mon..7=Sun
      IF position(v_dow::text in r_route.days_of_week) = 0 THEN CONTINUE; END IF;

      INSERT INTO offerings (category_id, route_id, provider_id, title, subtitle, starts_at, ends_at, layout)
      VALUES (
        r_route.category_id, r_route.id, r_route.provider_id,
        r_route.name || ' - ' || to_char(v_d, 'DD Mon'),
        (SELECT name FROM locations WHERE id = r_route.origin_id) || ' to ' ||
          (SELECT name FROM locations WHERE id = r_route.destination_id),
        (v_d + v_dep)::timestamptz, (v_d + v_arr)::timestamptz,
        jsonb_build_object(
          'kind', r_route.cat_slug,
          'rows', CASE r_route.category_id WHEN v_flight THEN 31 WHEN v_train THEN 12 ELSE 10 END,
          'cols', CASE r_route.category_id WHEN v_flight THEN 6 ELSE 4 END,
          'vehicle_code', r_route.code
        )
      ) RETURNING id INTO v_off;

      INSERT INTO ticket_types (offering_id, name, price, quantity, perks)
      VALUES (v_off, 'Standard', r_route.base_fare, r_route.total_seats, 'Seat booking + live tracking')
      RETURNING id INTO v_tt_a;

      IF r_route.category_id <> v_bus THEN
        INSERT INTO ticket_types (offering_id, name, price, quantity, perks)
        VALUES (v_off, 'Premium', round(r_route.base_fare * 1.5), GREATEST(r_route.total_seats / 4, 8), 'Extra legroom + priority boarding');
      END IF;

      IF r_route.category_id IN (v_bus, v_flight) THEN
        FOR v_row IN 1..5 LOOP
          FOR v_col IN 1..4 LOOP
            v_zone := CASE WHEN v_row <= 2 THEN 'front' ELSE 'rear' END;
            INSERT INTO offering_seats (offering_id, ticket_type_id, seat_key, zone)
            VALUES (v_off, v_tt_a, v_row || '-' || v_col, v_zone);
          END LOOP;
        END LOOP;
      END IF;
    END LOOP;
  END LOOP;

  -- MOVIE: PVR Phoenix Mills, 2 days x 3 shows x 2 movies
  SELECT id INTO v_venue FROM venues WHERE name='PVR Phoenix Mills';
  FOREACH v_d IN ARRAY ARRAY[current_date, current_date + 1] LOOP
    FOREACH v_show IN ARRAY v_shows LOOP
      FOREACH v_movie_title IN ARRAY v_titles LOOP
        INSERT INTO offerings (category_id, venue_id, provider_id, title, subtitle, starts_at, ends_at, layout)
        VALUES (
          v_movie, v_venue,
          (SELECT id FROM providers WHERE name='PVR Cinemas'),
          v_movie_title, 'PVR Phoenix Mills, Mumbai',
          (v_d + v_show)::timestamptz, (v_d + v_show + time '02:40')::timestamptz,
          jsonb_build_object('kind','movie','rows',10,'cols',12,'screen','Audi 3')
        ) RETURNING id INTO v_off;

        INSERT INTO ticket_types (offering_id, name, price, quantity, perks)
        VALUES (v_off, 'Silver', 220.00, 60, 'Standard viewing') RETURNING id INTO v_tt_a;
        INSERT INTO ticket_types (offering_id, name, price, quantity, perks)
        VALUES (v_off, 'Gold', 320.00, 30, 'Centre rows') RETURNING id INTO v_tt_b;
        INSERT INTO ticket_types (offering_id, name, price, quantity, perks)
        VALUES (v_off, 'Recliner', 550.00, 12, 'Luxury recliner') RETURNING id INTO v_tt_c;

        FOR v_row IN 1..10 LOOP
          FOR v_col IN 1..12 LOOP
            IF v_row <= 5 THEN
              INSERT INTO offering_seats (offering_id, ticket_type_id, seat_key, zone)
              VALUES (v_off, v_tt_a, chr(64+v_row) || v_col::text, 'silver');
            ELSIF v_row <= 8 THEN
              INSERT INTO offering_seats (offering_id, ticket_type_id, seat_key, zone)
              VALUES (v_off, v_tt_b, chr(64+v_row) || v_col::text, 'gold');
            ELSE
              INSERT INTO offering_seats (offering_id, ticket_type_id, seat_key, zone)
              VALUES (v_off, v_tt_c, 'R' || v_row || '-' || v_col::text, 'recliner');
            END IF;
          END LOOP;
        END LOOP;
      END LOOP;
    END LOOP;
  END LOOP;

  -- EVENT 1: seated concert
  INSERT INTO offerings (category_id, venue_id, provider_id, title, subtitle, starts_at, ends_at, layout)
  VALUES (v_event, (SELECT id FROM venues WHERE name='NSCI Dome Worli'),
          (SELECT id FROM providers WHERE name='BookMy Live'),
          'Sunburn Arena: Arijit Singh Live','Mumbai', now() + interval '6 days', now() + interval '6 days 5 hours',
          jsonb_build_object('kind','event','mode','seated','rows',6,'cols',20))
  RETURNING id INTO v_off;
  INSERT INTO ticket_types (offering_id, name, price, quantity, perks)
  VALUES (v_off, 'Silver Standing', 1500.00, 400, 'General admission');
  INSERT INTO ticket_types (offering_id, name, price, quantity, perks)
  VALUES (v_off, 'Gold Seated', 3500.00, 120, 'Reserved seat in Gold block') RETURNING id INTO v_tt_b;
  FOR v_row IN 1..6 LOOP
    FOR v_col IN 1..20 LOOP
      INSERT INTO offering_seats (offering_id, ticket_type_id, seat_key, zone)
      VALUES (v_off, v_tt_b, 'B' || v_row || '-' || v_col, 'gold');
    END LOOP;
  END LOOP;

  -- EVENTS 2-4: quantity-based
  INSERT INTO offerings (category_id, venue_id, provider_id, title, subtitle, starts_at, ends_at, layout)
  VALUES (v_event, (SELECT id FROM venues WHERE name='White Orchid Convention'),
          (SELECT id FROM providers WHERE name='Insider Events'),
          'Comic Con Bengaluru','Comedy and pop culture weekend', now() + interval '12 days', now() + interval '13 days',
          jsonb_build_object('kind','event','mode','quantity'))
  RETURNING id INTO v_off;
  INSERT INTO ticket_types (offering_id, name, price, quantity, perks) VALUES
    (v_off, 'Day Pass', 999.00, 250, 'One day access'),
    (v_off, 'Weekend Pass', 1799.00, 100, 'Both days + merch credit');

  INSERT INTO offerings (category_id, venue_id, provider_id, title, subtitle, starts_at, ends_at, layout)
  VALUES (v_event, (SELECT id FROM venues WHERE name='NSCI Dome Worli'),
          (SELECT id FROM providers WHERE name='BookMy Live'),
          'Pro Basketball League Finals','Mumbai', now() + interval '20 days', now() + interval '20 days 3 hours',
          jsonb_build_object('kind','event','mode','quantity'))
  RETURNING id INTO v_off;
  INSERT INTO ticket_types (offering_id, name, price, quantity, perks) VALUES
    (v_off, 'Courtside', 4999.00, 30, 'First row courtside'),
    (v_off, 'Upper Tier', 1299.00, 300, 'Panoramic view');

  INSERT INTO offerings (category_id, venue_id, provider_id, title, subtitle, starts_at, ends_at, layout)
  VALUES (v_event, (SELECT id FROM venues WHERE name='White Orchid Convention'),
          (SELECT id FROM providers WHERE name='Insider Events'),
          'Food and Wine Festival Bengaluru','Curated tastings', now() + interval '9 days', now() + interval '11 days',
          jsonb_build_object('kind','event','mode','quantity'))
  RETURNING id INTO v_off;
  INSERT INTO ticket_types (offering_id, name, price, quantity, perks) VALUES
    (v_off, 'Single Entry', 799.00, 200, 'Includes 5 tasting coupons'),
    (v_off, 'VIP Lounge', 2499.00, 60, 'Unlimited tastings + lounge');
END;
$$;