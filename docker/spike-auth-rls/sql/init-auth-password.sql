-- Equivalent to supabase/docker's volumes/db/roles.sql for this spike:
-- the image creates supabase_auth_admin but does not give it a password.
-- GoTrue connects with this role, so it must be set before GoTrue starts.
alter role supabase_auth_admin with password :'pgpass';
