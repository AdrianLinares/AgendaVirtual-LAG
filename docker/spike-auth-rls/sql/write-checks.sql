-- Fase 0.2 write-path checks: forged writes must be rejected by RLS.
-- run.sh expects exactly two "violates row-level security policy" errors and
-- no INSERT 0 1 tag in the output.
\set ON_ERROR_STOP on

select id as estudiante_id from auth.users where email = 'estudiante@spike.local' \gset
select id as docente_id    from auth.users where email = 'docente@spike.local'    \gset
select id as mat_id        from public.asignaturas where codigo = 'MAT' \gset
select id as periodo_id    from public.periodos where numero = 1 \gset
select id as grupo_id      from public.grupos where nombre = 'A' and año_academico = 2026 \gset

\echo '### W1: estudiante inserts a grade (must be denied)'
\set ON_ERROR_STOP off
begin;
set local role authenticated;
set local request.jwt.claims = :'estudiante_claims';
insert into public.notas (estudiante_id, asignatura_id, periodo_id, grupo_id, nota)
values (:'estudiante_id', :'mat_id', :'periodo_id', :'grupo_id', 55);
rollback;

\echo '### W2: estudiante forges the sender of a message (must be denied)'
begin;
set local role authenticated;
set local request.jwt.claims = :'estudiante_claims';
insert into public.mensajes (remitente_id, destinatario_id, asunto, contenido)
values (:'docente_id', :'estudiante_id', 'spoof', 'spoof');
rollback;
\set ON_ERROR_STOP on

\echo '### write checks finished'
