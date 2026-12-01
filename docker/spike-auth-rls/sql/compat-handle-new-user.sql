-- Compatibility fix discovered by the Fase 0.2 spike.
--
-- The base schema's public.handle_new_user() casts to user_role without
-- pinning search_path. GoTrue connects as supabase_auth_admin with
-- search_path=auth, so every signup fails with:
--   ERROR: type "user_role" does not exist
-- Pin the function to public, matching the pattern already used by
-- get_user_role(), is_admin() and is_docente() in the same schema.
alter function public.handle_new_user() set search_path = public;
