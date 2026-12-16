/*
# TicketHub 5. Seed data: categories, locations, providers, routes, venues, offerings, ticket types

Inserts the sample inventory managed by the admin: 5 categories, 12 cities, providers
(2 bus, 2 train, 2 flight, 2 cinema chains, 2 event organisers), 12 travel routes,
2 venues, and 5 offerings (1 per category as a guaranteed bookable sample, plus extras).
References rows by stable unique values (slugs / codes) so replays stay safe.
*/
INSERT INTO categories (slug, name, icon, blurb) VALUES
  ('bus','Bus Tickets','bus','Comfortable intercity coaches, sleepers and Volvo AC buses'),
  ('train','Train Tickets','train','Reserved seats across express, superfast and premium trains'),
  ('flight','Flight Tickets','plane','Domestic flights from leading airlines at the best fares'),
  ('movie','Movie Tickets','film','Latest blockbusters in Dolby atmos theatres near you'),
  ('event','Event Tickets','mic','Concerts, sports, comedy shows and live experiences')
ON CONFLICT (slug) DO NOTHING;

INSERT INTO locations (name, type, state) VALUES
  ('Mumbai','city','Maharashtra'),('Delhi','city','Delhi'),('Bengaluru','city','Karnataka'),
  ('Chennai','city','Tamil Nadu'),('Hyderabad','city','Telangana'),('Pune','city','Maharashtra'),
  ('Jaipur','city','Rajasthan'),('Kolkata','city','West Bengal'),('Ahmedabad','city','Gujarat'),
  ('Goa','city','Goa'),('Coimbatore','city','Tamil Nadu'),('Kochi','city','Kerala')
ON CONFLICT (name, type) DO NOTHING;

INSERT INTO providers (category_id, name, description)
SELECT id, v.name, v.descr FROM (VALUES
  ('bus','Neeta Travels','Luxury AC sleeper and seater coaches since 1990'),
  ('bus','VRL Coaches','Wide network across south and west India'),
  ('train','Indian Rail Express','Reserved accommodation on premium expresses'),
  ('train','Deccan Rails','Regional superfast and passenger services'),
  ('flight','IndiBlue Airlines','Low cost domestic flights, on time every time'),
  ('flight','AirVistara India','Full service premium domestic carrier'),
  ('movie','PVR Cinemas','Indias largest multiplex chain with Dolby Atmos'),
  ('movie','INOX Leisure','Premium multiplex experience in major cities'),
  ('event','BookMy Live','Concerts, festivals and live experiences'),
  ('event','Insider Events','Comedy, sports and cultural events')
) AS v(cat, name, descr)
JOIN categories c ON c.slug = v.cat
WHERE NOT EXISTS (SELECT 1 FROM providers p WHERE p.name = v.name);

INSERT INTO routes (category_id, provider_id, origin_id, destination_id, code, name, vehicle_class, departure_time, arrival_time, duration_minutes, base_fare, total_seats, days_of_week)
SELECT c.id, p.id, lo.id, ld.id, v.code, v.name, v.vclass, v.dep::time, v.arr::time, v.dur, v.fare, v.seats, v.days
FROM (VALUES
  ('bus','Neeta Travels','Mumbai','Pune','NB-1001','Mumbai Pune Volvo AC','AC Sleeper','08:00','11:00',180,650.00,40,'1234567'),
  ('bus','Neeta Travels','Pune','Mumbai','NB-1002','Pune Mumbai Volvo AC','AC Sleeper','18:00','21:00',180,650.00,40,'1234567'),
  ('bus','VRL Coaches','Bengaluru','Chennai','VR-2001','Bengaluru Chennai Multi Axel','AC Seater','22:30','05:30',420,900.00,44,'1234567'),
  ('bus','VRL Coaches','Bengaluru','Goa','VR-2002','Bengaluru Goa Night Coach','AC Sleeper','21:00','10:00',780,1400.00,36,'156'),
  ('train','Indian Rail Express','Delhi','Jaipur','IR-12916','Ashram Express','3A AC','15:20','21:05',345,850.00,72,'1234567'),
  ('train','Indian Rail Express','Mumbai','Ahmedabad','IR-12009','Shatabdi Express','CC AC','06:25','13:05',400,1100.00,78,'12345'),
  ('train','Deccan Rails','Chennai','Bengaluru','DR-12607','Lalbagh Express','SL','06:30','11:45',315,320.00,120,'1234567'),
  ('train','Deccan Rails','Hyderabad','Bengaluru','DR-12779','Kacheguda Express','SL','19:00','05:15',615,480.00,110,'1234567'),
  ('flight','IndiBlue Airlines','Delhi','Mumbai','IB-6E213','Delhi Mumbai Direct','Economy','07:30','09:45',135,4200.00,180,'1234567'),
  ('flight','IndiBlue Airlines','Bengaluru','Delhi','IB-6E340','Bengaluru Delhi Direct','Economy','11:00','13:50',170,4600.00,180,'1234567'),
  ('flight','AirVistara India','Mumbai','Goa','AV-UK871','Mumbai Goa Direct','Premium Economy','09:15','10:50',95,3800.00,144,'246'),
  ('flight','AirVistara India','Delhi','Kolkata','AV-UK721','Delhi Kolkata Direct','Economy','16:30','18:45',135,3900.00,144,'1234567')
) AS v(cat, pname, orig, dest, code, name, vclass, dep, arr, dur, fare, seats, days)
JOIN categories c ON c.slug = v.cat
JOIN providers p ON p.name = v.pname
JOIN locations lo ON lo.name = v.orig AND lo.type = 'city'
JOIN locations ld ON ld.name = v.dest AND ld.type = 'city'
WHERE NOT EXISTS (SELECT 1 FROM routes r WHERE r.code = v.code);

INSERT INTO venues (name, city_id, address, kind)
SELECT v.name, l.id, v.addr, v.kind
FROM (VALUES
  ('PVR Phoenix Mills','Mumbai','Phoenix Marketcity, Kurla West','cinema'),
  ('PVR Nexus Vijaya','Chennai','Forum Vijaya Mall, Vadapalani','cinema'),
  ('INOX Nariman Point','Mumbai','Nirmal Building, Nariman Point','cinema'),
  ('INOX Gariahat','Kolkata','Gariahat Crossing','cinema'),
  ('NSCI Dome Worli','Mumbai','Lala Lajpatrai Marg, Worli','stadium'),
  ('White Orchid Convention','Bengaluru','Manyata Tech Park, Nagawara','hall')
) AS v(name, city, addr, kind)
JOIN locations l ON l.name = v.city AND l.type = 'city'
WHERE NOT EXISTS (SELECT 1 FROM venues x WHERE x.name = v.name);