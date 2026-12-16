/*
# TicketHub 7. Auto-create profile on signup

1. Functions
- `handle_new_user()` : trigger on auth.users INSERT. Creates a matching `profiles` row using the
  new user's id, email and name metadata. Every new signup automatically becomes a 'user' role.
2. Security
- SECURITY DEFINER so the trigger can write to profiles despite RLS; execute revoked from public.
*/
CREATE OR REPLACE FUNCTION handle_new_user()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  INSERT INTO profiles (id, email, full_name)
  VALUES (NEW.id, NEW.email, COALESCE(NEW.raw_user_meta_data->>'full_name', ''));
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
AFTER INSERT ON auth.users
FOR EACH ROW EXECUTE FUNCTION handle_new_user();

REVOKE EXECUTE ON FUNCTION handle_new_user() FROM PUBLIC, anon;