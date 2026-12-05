-- Fase 0.5 hardening regression checks for T-18, T-21 and T-22.
--
-- These checks are intentionally written against the *desired* contract, not
-- against the current schema. Before the hardening migration they must FAIL
-- (RED); after it they must PASS (GREEN). Do not relax expectations to match
-- observed output.
--
-- Expected fixture state (created by the consolidated runner):
--   admin@spike.local       administrador
--   docente@spike.local     docente
--   estudiante@spike.local  estudiante
--   padre@spike.local       padre (linked to estudiante)
--   otro@spike.local        estudiante (unrelated to padre)
--   all activo = true
\set ON_ERROR_STOP on
\pset pager off

\echo '=== hardening: resolving fixture ids ==='
select id as admin_id      from auth.users where email = 'admin@spike.local'      \gset
select id as docente_id    from auth.users where email = 'docente@spike.local'    \gset
select id as estudiante_id from auth.users where email = 'estudiante@spike.local' \gset
select id as padre_id      from auth.users where email = 'padre@spike.local'      \gset
select id as otro_id       from auth.users where email = 'otro@spike.local'       \gset

drop schema if exists spike_hardening cascade;
create schema spike_hardening;
create table spike_hardening.results (
  check_id text primary key,
  description text not null,
  expected text not null,
  actual text not null,
  status text generated always as (
    case when expected = actual then 'PASS' else 'FAIL' end
  ) stored
);

-- H1: a public signup (user_metadata) cannot choose a privileged role.
\echo '=== H1: user_metadata.rol cannot grant a role ==='
begin;
insert into auth.users (id, email, raw_user_meta_data, raw_app_meta_data)
values (
  '00000000-0000-0000-0000-0000000000a1'::uuid,
  'inject-user-metadata@spike.local',
  '{"rol":"administrador"}'::jsonb,
  '{}'::jsonb
);
select rol::text from public.profiles
where id = '00000000-0000-0000-0000-0000000000a1'::uuid \gset h1_
rollback;
insert into spike_hardening.results values
  ('H1', 'user_metadata.rol is untrusted', 'estudiante', :'h1_rol');

-- H2: trusted app_metadata may carry an allowlisted role.
\echo '=== H2: app_metadata.rol is trusted and wins over user_metadata ==='
begin;
insert into auth.users (id, email, raw_user_meta_data, raw_app_meta_data)
values (
  '00000000-0000-0000-0000-0000000000a2'::uuid,
  'inject-app-metadata@spike.local',
  '{"rol":"administrador"}'::jsonb,
  '{"rol":"docente"}'::jsonb
);
select rol::text from public.profiles
where id = '00000000-0000-0000-0000-0000000000a2'::uuid \gset h2_
rollback;
insert into spike_hardening.results values
  ('H2', 'app_metadata.rol wins over user_metadata', 'docente', :'h2_rol');

-- H3: app_metadata is still allowlisted.
\echo '=== H3: app_metadata.rol allowlist falls back to estudiante ==='
begin;
insert into auth.users (id, email, raw_user_meta_data, raw_app_meta_data)
values (
  '00000000-0000-0000-0000-0000000000a3'::uuid,
  'inject-bad-app-metadata@spike.local',
  '{}'::jsonb,
  '{"rol":"root"}'::jsonb
);
select rol::text from public.profiles
where id = '00000000-0000-0000-0000-0000000000a3'::uuid \gset h3_
rollback;
insert into spike_hardening.results values
  ('H3', 'app_metadata.rol allowlist', 'estudiante', :'h3_rol');

-- H4: display name from metadata is still accepted (functional parity).
\echo '=== H4: nombre_completo from signup metadata is preserved ==='
begin;
insert into auth.users (id, email, raw_user_meta_data, raw_app_meta_data)
values (
  '00000000-0000-0000-0000-0000000000a4'::uuid,
  'inject-name@spike.local',
  '{"nombre_completo":"Nombre de Prueba"}'::jsonb,
  '{}'::jsonb
);
select nombre_completo from public.profiles
where id = '00000000-0000-0000-0000-0000000000a4'::uuid \gset h4_
rollback;
insert into spike_hardening.results values
  ('H4', 'signup display name preserved', 'Nombre de Prueba', :'h4_nombre_completo');

-- H16: an invalid app_metadata role cannot be rescued by user_metadata.
\echo '=== H16: user_metadata cannot override an invalid app_metadata role ==='
begin;
insert into auth.users (id, email, raw_user_meta_data, raw_app_meta_data)
values (
  '00000000-0000-0000-0000-0000000000a5'::uuid,
  'inject-both@spike.local',
  '{"rol":"administrador"}'::jsonb,
  '{"rol":"root"}'::jsonb
);
select rol::text from public.profiles
where id = '00000000-0000-0000-0000-0000000000a5'::uuid \gset h16_
rollback;
insert into spike_hardening.results values
  ('H16', 'user_metadata cannot override invalid app_metadata',
   'estudiante', :'h16_rol');

-- H5: a student only sees teachers (plus self), not other students/parents/admin.
\echo '=== H5: estudiante profile visibility ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'estudiante_claims';
select coalesce(string_agg(email, ',' order by email), '') as visible_emails
from public.profiles \gset h5_
rollback;
insert into spike_hardening.results values
  ('H5', 'estudiante sees self and teachers only',
   'docente@spike.local,estudiante@spike.local', :'h5_visible_emails');

\echo '=== H6: estudiante cannot see unrelated profiles ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'estudiante_claims';
select count(*) from public.profiles
where email in ('admin@spike.local', 'padre@spike.local', 'otro@spike.local') \gset h6_
rollback;
insert into spike_hardening.results values
  ('H6', 'estudiante cannot see unrelated profiles', '0', :'h6_count');

-- H7: a parent sees staff plus their own child, not other families.
\echo '=== H7: padre profile visibility ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'padre_claims';
select coalesce(string_agg(email, ',' order by email), '') as visible_emails
from public.profiles \gset h7_
rollback;
insert into spike_hardening.results values
  ('H7', 'padre sees staff and own child only',
   'admin@spike.local,docente@spike.local,estudiante@spike.local,padre@spike.local',
   :'h7_visible_emails');

\echo '=== H8: padre cannot see unrelated students ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'padre_claims';
select count(*) from public.profiles where email = 'otro@spike.local' \gset h8_
rollback;
insert into spike_hardening.results values
  ('H8', 'padre cannot see unrelated students', '0', :'h8_count');

-- H9/H10: staff keep the directory they need to message anyone.
\echo '=== H9: docente keeps directory-wide messaging visibility ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'docente_claims';
select count(*) from public.profiles \gset h9_
rollback;
insert into spike_hardening.results values
  ('H9', 'docente sees all active profiles', '5', :'h9_count');

\echo '=== H10: admin keeps directory-wide visibility ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'admin_claims';
select count(*) from public.profiles \gset h10_
rollback;
insert into spike_hardening.results values
  ('H10', 'admin sees all active profiles', '5', :'h10_count');

-- H11: anonymous callers see no profiles.
\echo '=== H11: anon cannot read profiles ==='
begin;
set local role anon;
select count(*) from public.profiles \gset h11_
rollback;
insert into spike_hardening.results values
  ('H11', 'anon sees no profiles', '0', :'h11_count');

-- H12: anonymous callers cannot read the grados catalog.
\echo '=== H12: anon cannot read grados ==='
begin;
set local role anon;
select count(*) from public.grados \gset h12_
rollback;
insert into spike_hardening.results values
  ('H12', 'anon sees no grados', '0', :'h12_count');

\echo '=== H13: authenticated callers keep the grados catalog ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'admin_claims';
select count(*) from public.grados \gset h13_
rollback;
insert into spike_hardening.results values
  ('H13', 'authenticated sees grados', '12', :'h13_count');

-- H14: only the 'todos' announcement is public; role-targeted and expired
-- announcements stay hidden from anon.
\echo '=== H14: anon sees only public announcements ==='
begin;
set local role anon;
select coalesce(string_agg(titulo, ',' order by titulo), '') as visible_titles
from public.anuncios \gset h14_
rollback;
insert into spike_hardening.results values
  ('H14', 'anon sees only the todos announcement', 'A1 todos', :'h14_visible_titles');

\echo '=== H15: anon cannot see role-targeted or expired announcements ==='
begin;
set local role anon;
select count(*) from public.anuncios
where titulo in ('A2 docentes', 'A3 estudiantes 6A', 'A4 expirado') \gset h15_
rollback;
insert into spike_hardening.results values
  ('H15', 'anon cannot see targeted or expired announcements', '0', :'h15_count');

\echo ''
\echo '=== hardening comparison ==='
select check_id, description, expected, actual, status
from spike_hardening.results
order by check_id;

\echo ''
\echo '=== hardening summary ==='
select case
  when count(*) filter (where status = 'FAIL') = 0 then 'ALL HARDENING CHECKS PASSED'
  else 'FAILURES: ' || count(*) filter (where status = 'FAIL')
end as summary
from spike_hardening.results;
