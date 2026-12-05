-- migrate:up
-- Fase 0.5 hardening for the STRIDE findings confirmed against the baseline:
--   T-18  signup role injection via user-controlled metadata
--   T-21  every active profile exposed to every authenticated user
--   T-22  anonymous reads of the grados catalog
--
-- Decisions applied (see 02-modelo-amenazas/04-registro-riesgos.md):
--   D1  The trigger no longer trusts raw_user_meta_data. Only raw_app_meta_data
--       (writable only with the service_role / Admin API) may carry a role, and
--       only from the allowlist; anything else becomes 'estudiante'. Public
--       signup stays disabled in production; admin provisioning keeps working
--       because it performs a privileged profiles upsert, not a metadata role.
--   D3  Profiles are visible only to their owner, their relationship scope
--       (own children, assigned students/parents) and the messaging
--       counterparts their send rules allow.
--   D4  Announcements addressed to 'todos' stay public for the anonymous home
--       page; grados has no anonymous consumer and becomes authenticated-only.

CREATE OR REPLACE FUNCTION public.handle_new_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
DECLARE
    trusted_role text := NEW.raw_app_meta_data->>'rol';
BEGIN
    INSERT INTO public.profiles (id, email, nombre_completo, rol)
    VALUES (
        NEW.id,
        NEW.email,
        COALESCE(NEW.raw_user_meta_data->>'nombre_completo', NEW.email),
        CASE
            WHEN trusted_role IN ('administrador', 'administrativo', 'docente', 'estudiante', 'padre')
                THEN trusted_role::public.user_role
            ELSE 'estudiante'::public.user_role
        END
    );
    RETURN NEW;
END;
$$;

-- T-21: replace the "any authenticated user sees every active profile" rule.
-- Staff keep directory-wide visibility because the current send rules allow
-- them to message anyone; students see only teachers, parents see only staff.
DROP POLICY IF EXISTS "Users can view active profiles for messaging" ON public.profiles;
DROP POLICY IF EXISTS "Users can view messaging counterpart profiles" ON public.profiles;

CREATE POLICY "Users can view messaging counterpart profiles"
ON public.profiles
FOR SELECT
TO authenticated
USING (
    activo = true
    AND (
        public.get_user_role() IN ('administrador', 'administrativo', 'docente')
        OR (public.get_user_role() = 'estudiante' AND rol = 'docente')
        OR (public.get_user_role() = 'padre' AND rol IN ('docente', 'administrativo', 'administrador'))
    )
);

-- T-22: grados is a reference catalog with no anonymous consumer. The table
-- grant stays for Supabase/PostgREST compatibility; scoping the only SELECT
-- policy to authenticated makes RLS default-deny the anon role (rolbypassrls
-- is false). A later defense-in-depth pass can also revoke anon's grant, but
-- that turns a denied read into a 42501 error instead of an empty result.
DROP POLICY IF EXISTS "Public read grados" ON public.grados;
DROP POLICY IF EXISTS "Authenticated read grados" ON public.grados;

CREATE POLICY "Authenticated read grados"
ON public.grados
FOR SELECT
TO authenticated
USING (true);

-- T-22: keep public announcements public by intent, not by omission. The
-- existing predicate already limits anon to 'todos'; the TO clause makes the
-- contract explicit and keeps the policy out of unrelated roles.
DROP POLICY IF EXISTS "Users view targeted active announcements" ON public.anuncios;

CREATE POLICY "Users view targeted active announcements"
ON public.anuncios
FOR SELECT
TO anon, authenticated
USING (
    ((fecha_expiracion IS NULL) OR (fecha_expiracion > now()))
    AND (
        destinatarios IS NULL
        OR array_length(destinatarios, 1) IS NULL
        OR destinatarios @> ARRAY['todos'::text]
        OR destinatarios @> ARRAY[(public.get_user_role())::text]
    )
);

-- migrate:down
-- Restore the pre-hardening surface. This reopens T-18/T-21/T-22 and exists
-- only for migration reversibility.

DROP POLICY IF EXISTS "Users view targeted active announcements" ON public.anuncios;

CREATE POLICY "Users view targeted active announcements"
ON public.anuncios
FOR SELECT
USING (
    ((fecha_expiracion IS NULL) OR (fecha_expiracion > now()))
    AND (
        destinatarios IS NULL
        OR array_length(destinatarios, 1) IS NULL
        OR destinatarios @> ARRAY['todos'::text]
        OR destinatarios @> ARRAY[(public.get_user_role())::text]
    )
);

DROP POLICY IF EXISTS "Authenticated read grados" ON public.grados;
CREATE POLICY "Public read grados" ON public.grados FOR SELECT USING (true);

DROP POLICY IF EXISTS "Users can view messaging counterpart profiles" ON public.profiles;
CREATE POLICY "Users can view active profiles for messaging"
ON public.profiles
FOR SELECT
USING (((SELECT auth.uid()) IS NOT NULL) AND activo = true);

CREATE OR REPLACE FUNCTION public.handle_new_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
BEGIN
    INSERT INTO public.profiles (id, email, nombre_completo, rol)
    VALUES (
        NEW.id,
        NEW.email,
        COALESCE(NEW.raw_user_meta_data->>'nombre_completo', NEW.email),
        COALESCE((NEW.raw_user_meta_data->>'rol')::public.user_role, 'estudiante')
    );
    RETURN NEW;
END;
$$;
