-- Fase 0.2 fixture data.
-- Runs as postgres after the application schema and after GoTrue signup
-- created the auth.users and profiles rows.
\set ON_ERROR_STOP on

begin;

select id as admin_id      from auth.users where email = 'admin@spike.local'      \gset
select id as docente_id    from auth.users where email = 'docente@spike.local'    \gset
select id as estudiante_id from auth.users where email = 'estudiante@spike.local' \gset
select id as padre_id      from auth.users where email = 'padre@spike.local'      \gset
select id as otro_id       from auth.users where email = 'otro@spike.local'       \gset

select id as grado_id   from public.grados     where nombre = '6°'  \gset
select id as mat_id     from public.asignaturas where codigo = 'MAT' \gset
select id as esp_id     from public.asignaturas where codigo = 'ESP' \gset
select id as periodo_id from public.periodos    where numero = 1     \gset

insert into public.grupos (grado_id, nombre, año_academico, director_grupo_id)
values (:'grado_id', 'A', 2026, :'docente_id')
returning id as grupo_id \gset

insert into public.estudiantes_grupos (estudiante_id, grupo_id, año_academico, estado) values
  (:'estudiante_id', :'grupo_id', 2026, 'activo'),
  (:'otro_id',       :'grupo_id', 2026, 'activo');

insert into public.asignaciones_docentes (docente_id, grupo_id, asignatura_id, año_academico)
values (:'docente_id', :'grupo_id', :'mat_id', 2026);

insert into public.padres_estudiantes (padre_id, estudiante_id, parentesco, principal)
values (:'padre_id', :'estudiante_id', 'Padre', true);

insert into public.notas (estudiante_id, asignatura_id, periodo_id, grupo_id, docente_id, nota, observaciones) values
  (:'estudiante_id', :'mat_id', :'periodo_id', :'grupo_id', :'docente_id', 80, 'Matematicas'),
  (:'estudiante_id', :'esp_id', :'periodo_id', :'grupo_id', :'docente_id', 70, 'Espanol'),
  (:'otro_id',       :'mat_id', :'periodo_id', :'grupo_id', :'docente_id', 60, 'Matematicas');

insert into public.asistencias (estudiante_id, grupo_id, fecha, estado, asignatura_id, registrado_por) values
  (:'estudiante_id', :'grupo_id', date '2026-03-02', 'presente', :'mat_id', :'docente_id');

insert into public.mensajes (remitente_id, destinatario_id, asunto, contenido) values
  (:'docente_id', :'estudiante_id', 'Bienvenida', 'Mensaje del docente al estudiante'),
  (:'otro_id',    :'docente_id',    'Consulta',   'Mensaje del otro estudiante al docente');

insert into public.anuncios (titulo, contenido, autor_id, destinatarios, grupo_id, fecha_expiracion) values
  ('A1 todos',          'Anuncio para todos',                 :'admin_id',   array['todos'],      null,         null),
  ('A2 docentes',       'Anuncio para docentes',              :'admin_id',   array['docente'],    null,         null),
  ('A3 estudiantes 6A', 'Anuncio para estudiantes del grupo', :'docente_id', array['estudiante'], :'grupo_id',  null),
  ('A4 expirado',       'Anuncio vencido para todos',         :'admin_id',   array['todos'],      null,         now() - interval '1 day');

insert into public.boletines (estudiante_id, periodo_id, grupo_id, promedio_general, generado_por) values
  (:'estudiante_id', :'periodo_id', :'grupo_id', 75, :'docente_id')
on conflict (estudiante_id, periodo_id) do update
  set grupo_id = excluded.grupo_id,
      promedio_general = excluded.promedio_general,
      generado_por = coalesce(excluded.generado_por, public.boletines.generado_por);

commit;

\echo 'fixtures: 5 users, 1 grupo, 2 students, 1 parent link, 3 notas, 1 asistencia, 2 mensajes, 4 anuncios, 1 boletin'
