-- Compatibility fix #2 discovered by the Fase 0.2 spike.
--
-- The base schema has a structural RLS cycle:
--   profiles."Parents view their children"        -> padres_estudiantes
--   padres_estudiantes."Admin modify ..."         -> profiles
-- and the same shape for estudiantes_grupos and asignaciones_docentes.
-- Any authenticated SELECT on public.profiles fails with:
--   ERROR: infinite recursion detected in policy for relation "profiles"
--
-- Replace the direct EXISTS-on-profiles admin checks with the schema's own
-- SECURITY DEFINER helper, preserving the administrador/administrativo
-- semantics. Fase 0.3 must fold this into the consolidated schema (or adopt
-- the anti-recursion helpers from the later source migrations).

begin;

drop policy if exists "Admin modify estudiantes_grupos" on public.estudiantes_grupos;
create policy "Admin modify estudiantes_grupos" on public.estudiantes_grupos
    for all
    using (coalesce(public.get_user_role() in ('administrador', 'administrativo'), false));

drop policy if exists "Admin modify padres_estudiantes" on public.padres_estudiantes;
create policy "Admin modify padres_estudiantes" on public.padres_estudiantes
    for all
    using (coalesce(public.get_user_role() in ('administrador', 'administrativo'), false));

drop policy if exists "Admin modify asignaciones" on public.asignaciones_docentes;
create policy "Admin modify asignaciones" on public.asignaciones_docentes
    for all
    using (coalesce(public.get_user_role() in ('administrador', 'administrativo'), false));

commit;
