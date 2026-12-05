-- Fase 0.2 evidence: auth.uid() contract and RLS visibility matrix.
--
-- Run as postgres after seed.sql. Claims are the decoded payloads of real
-- GoTrue access tokens, passed by run.sh. Expectations below are derived from
-- the base schema's CREATE POLICY definitions; any FAIL is a finding. Do not
-- edit the expectations to match observed output.
\set ON_ERROR_STOP on
\pset pager off

\echo '=== role attributes (contract surface) ==='
select rolname, rolbypassrls, rolcanlogin, rolinherit
from pg_roles
where rolname in ('postgres', 'authenticator', 'anon', 'authenticated', 'service_role', 'supabase_auth_admin')
order by rolname;

\echo ''
\echo '=== auth.uid() as installed by GoTrue migrations ==='
select pg_get_functiondef('auth.uid()'::regprocedure);

\echo ''
\echo '=== fixture ids (resolved as superuser) ==='
select id as admin_id      from auth.users where email = 'admin@spike.local'      \gset
select id as docente_id    from auth.users where email = 'docente@spike.local'    \gset
select id as estudiante_id from auth.users where email = 'estudiante@spike.local' \gset
select id as padre_id      from auth.users where email = 'padre@spike.local'      \gset
select id as otro_id       from auth.users where email = 'otro@spike.local'       \gset

select p.email, p.rol
from public.profiles p
order by p.email;

drop schema if exists spike cascade;
create schema spike;

create table spike.expected (
  scenario text primary key,
  uid_ok boolean not null,
  profiles integer not null,
  notas integer not null,
  asistencias integer not null,
  mensajes integer not null,
  anuncios integer not null,
  boletines integer not null,
  grados integer not null
);

create table spike.actual (like spike.expected including all);

-- Consolidated expectations (post base+29 migrations + Fase 0.2 compat fixes
-- + 20261205 hardening for T-18/T-21/T-22). Deltas vs base-schema verify.sql
-- and vs the pre-hardening matrix are documented per scenario.
insert into spike.expected values
  -- admin: +1 asistencias (20260307_fix_asistencias_admin_select.sql),
  --        +1 boletines (20260307_fix_boletines_admin_select.sql; otro's
  --        boletin exists because 20260307_sync_boletines_from_notas.sql
  --        auto-creates it from notas).
  ('admin',           true,  5, 3, 1, 0, 4, 2, 12),
  -- docente: staff keeps directory-wide messaging visibility, so 5.
  ('docente',         true,  5, 2, 1, 2, 2, 0, 12),
  -- estudiante: 5->2 after hardening (self + active docentes only; no more
  -- "Users can view active profiles for messaging" for every authenticated).
  ('estudiante',      true,  2, 2, 1, 1, 2, 1, 12),
  -- padre: 5->4 after hardening (self + own child + active docente/admin;
  -- unrelated students and parents are no longer visible).
  ('padre',           true,  4, 2, 1, 0, 1, 1, 12),
  -- otro_estudiante: 5->2 after hardening; boletines 0->1
  -- (sync trigger creates own boletin from nota).
  ('otro_estudiante', true,  2, 1, 0, 1, 2, 1, 12),
  -- anon: auth.uid() is null, so uid_ok is true. A1 is addressed to 'todos'
  -- and stays public for the home page; role-targeted and expired
  -- announcements stay hidden. grados 12->0 because the only SELECT policy is
  -- now scoped TO authenticated (RLS default-deny for anon).
  ('anon',            true,  0, 0, 0, 0, 1, 0, 0);

\echo ''
\echo '=== matrix: admin ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'admin_claims';
select
  (auth.uid() = :'admin_id'::uuid) as uid_ok,
  (select count(*) from public.profiles)    as profiles,
  (select count(*) from public.notas)       as notas,
  (select count(*) from public.asistencias) as asistencias,
  (select count(*) from public.mensajes)    as mensajes,
  (select count(*) from public.anuncios)    as anuncios,
  (select count(*) from public.boletines)   as boletines,
  (select count(*) from public.grados)      as grados
\gset admin_
rollback;
insert into spike.actual values ('admin', :'admin_uid_ok', :admin_profiles, :admin_notas, :admin_asistencias, :admin_mensajes, :admin_anuncios, :admin_boletines, :admin_grados);

\echo '=== matrix: docente ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'docente_claims';
select
  (auth.uid() = :'docente_id'::uuid) as uid_ok,
  (select count(*) from public.profiles)    as profiles,
  (select count(*) from public.notas)       as notas,
  (select count(*) from public.asistencias) as asistencias,
  (select count(*) from public.mensajes)    as mensajes,
  (select count(*) from public.anuncios)    as anuncios,
  (select count(*) from public.boletines)   as boletines,
  (select count(*) from public.grados)      as grados
\gset docente_
rollback;
insert into spike.actual values ('docente', :'docente_uid_ok', :docente_profiles, :docente_notas, :docente_asistencias, :docente_mensajes, :docente_anuncios, :docente_boletines, :docente_grados);

\echo '=== matrix: estudiante ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'estudiante_claims';
select
  (auth.uid() = :'estudiante_id'::uuid) as uid_ok,
  (select count(*) from public.profiles)    as profiles,
  (select count(*) from public.notas)       as notas,
  (select count(*) from public.asistencias) as asistencias,
  (select count(*) from public.mensajes)    as mensajes,
  (select count(*) from public.anuncios)    as anuncios,
  (select count(*) from public.boletines)   as boletines,
  (select count(*) from public.grados)      as grados
\gset estudiante_
rollback;
insert into spike.actual values ('estudiante', :'estudiante_uid_ok', :estudiante_profiles, :estudiante_notas, :estudiante_asistencias, :estudiante_mensajes, :estudiante_anuncios, :estudiante_boletines, :estudiante_grados);

\echo '=== matrix: padre ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'padre_claims';
select
  (auth.uid() = :'padre_id'::uuid) as uid_ok,
  (select count(*) from public.profiles)    as profiles,
  (select count(*) from public.notas)       as notas,
  (select count(*) from public.asistencias) as asistencias,
  (select count(*) from public.mensajes)    as mensajes,
  (select count(*) from public.anuncios)    as anuncios,
  (select count(*) from public.boletines)   as boletines,
  (select count(*) from public.grados)      as grados
\gset padre_
rollback;
insert into spike.actual values ('padre', :'padre_uid_ok', :padre_profiles, :padre_notas, :padre_asistencias, :padre_mensajes, :padre_anuncios, :padre_boletines, :padre_grados);

\echo '=== matrix: otro_estudiante ==='
begin;
set local role authenticated;
set local request.jwt.claims = :'otro_claims';
select
  (auth.uid() = :'otro_id'::uuid) as uid_ok,
  (select count(*) from public.profiles)    as profiles,
  (select count(*) from public.notas)       as notas,
  (select count(*) from public.asistencias) as asistencias,
  (select count(*) from public.mensajes)    as mensajes,
  (select count(*) from public.anuncios)    as anuncios,
  (select count(*) from public.boletines)   as boletines,
  (select count(*) from public.grados)      as grados
\gset otro_
rollback;
insert into spike.actual values ('otro_estudiante', :'otro_uid_ok', :otro_profiles, :otro_notas, :otro_asistencias, :otro_mensajes, :otro_anuncios, :otro_boletines, :otro_grados);

\echo '=== matrix: anon (no claims) ==='
begin;
set local role anon;
select
  (auth.uid() is null) as uid_ok,
  (select count(*) from public.profiles)    as profiles,
  (select count(*) from public.notas)       as notas,
  (select count(*) from public.asistencias) as asistencias,
  (select count(*) from public.mensajes)    as mensajes,
  (select count(*) from public.anuncios)    as anuncios,
  (select count(*) from public.boletines)   as boletines,
  (select count(*) from public.grados)      as grados
\gset anon_
rollback;
insert into spike.actual values ('anon', :'anon_uid_ok', :anon_profiles, :anon_notas, :anon_asistencias, :anon_mensajes, :anon_anuncios, :anon_boletines, :anon_grados);

\echo ''
\echo '=== comparison (expected derived from policy definitions) ==='
create view spike.comparison as
select e.scenario, m.metric, m.expected, m.actual,
       case when m.expected = m.actual then 'PASS' else 'FAIL' end as status
from spike.expected e
join spike.actual a using (scenario)
cross join lateral (values
  ('uid_ok',      e.uid_ok::text,      a.uid_ok::text),
  ('profiles',    e.profiles::text,    a.profiles::text),
  ('notas',       e.notas::text,       a.notas::text),
  ('asistencias', e.asistencias::text, a.asistencias::text),
  ('mensajes',    e.mensajes::text,    a.mensajes::text),
  ('anuncios',    e.anuncios::text,    a.anuncios::text),
  ('boletines',   e.boletines::text,   a.boletines::text),
  ('grados',      e.grados::text,      a.grados::text)
) as m(metric, expected, actual)
order by e.scenario, m.metric;

select * from spike.comparison;

\echo ''
\echo '=== summary ==='
select case
  when count(*) filter (where status = 'FAIL') = 0 then 'ALL CHECKS PASSED'
  else 'FAILURES: ' || count(*) filter (where status = 'FAIL')
end as summary
from spike.comparison;
