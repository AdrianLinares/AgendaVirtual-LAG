# Consolidar schema y migraciones con dbmate (Fase 0.3)

## Objective
Producir un set único, versionado y reproducible de la base de datos, consolidando `supabase-schema.sql` y las 29 migraciones del proyecto original, usando `dbmate`, con los dos fixes de compatibilidad del spike Fase 0.2 incorporados.

## Problem
El schema base y 29 migraciones viven como archivos sueltos en el repo original; el base solo no es desplegable (F5/F6 del ADR auth/RLS). La migración al VPS necesita una fuente de verdad reproducible.

## Why
- Fase 0.3 del backlog es prerequisito para Fase 1 (diseño) y Fase 2+ (infra/gateway).
- El spike 0.2 demostró que el base necesita dos fixes; consolidar sin ellos reproduciría los defectos.
- La entrega académica requiere artefactos versionados y reproducibles.

## Scope and constraints
- Herramienta: `dbmate` (SQL puro, up/down, Docker-friendly).
- Fuente: `../agenda-virtual-liceo/supabase-schema.sql` + `../agenda-virtual-liceo/migrations/*.sql` (29 archivos), solo lectura.
- Incorporar fixes del spike: `handle_new_user()` `search_path = public`; RLS recursion en `Admin modify ...` de `estudiantes_grupos`, `padres_estudiantes`, `asignaciones_docentes` vía `get_user_role()`.
- Reproducibilidad: el set debe poder aplicarse desde cero sobre `supabase/postgres` con GoTrue ya migrado (contrato Fase 0.2), en una base vacía.
- No modificar el repo original. No tocar app/frontend/gateway.
- Verificación: aplicar el set consolidado en un contenedor limpio y re-correr la matriz RLS del spike (adaptada a la visibilidad esperada post-consolidación).

## TDD and delivery
- TDD: no unitario; verificación ejecutable. La matriz RLS del spike es el oráculo de regresión. RED = baseline esperado post-migraciones; GREEN = matriz pasa sobre el schema consolidado.
- Evidence: log de `dbmate up`, diff/verificación de objetos, y resultado de la matriz RLS post-consolidación en `docker/spike-auth-rls/artifacts/` o evidencia equivalente.
- Delivery: `db/` con migraciones dbmate, config/env de ejemplo, README/uso, este task doc. Sin commit/push salvo pedido.

## Authorized scope and route
- Autorizado por pedido del usuario: "continuemos con la siguiente fase" + "dale con dbmate".
- Ruta: ejecución directa en sesión padre.
- Edit surfaces: `db/`, `odd/tasks/consolidar-migraciones-dbmate.md`, posiblemente `docker/spike-auth-rls/` solo si hace falta ajustar la matriz para la visibilidad post-consolidación (con evidencia). Repo original solo lectura.

## Delivery plan
- WU1: inventario y orden de migraciones; definir forma del set (baseline consolidado).
- WU2: generar/aplicar consolidación reproducible con dbmate; incorporar compat fixes.
- WU3: re-correr matriz RLS adaptada; registrar evidencia y desviaciones.
- WU4: ADR/nota de consolidación y cierre de checklist.

## Checklist and progress
- [x] C1 — Inventario completo de 29 migraciones, orden y dependencias; decisión de forma (baseline consolidado).
- [x] C2 — Set dbmate creado (`db/migrations/*`) aplicable desde cero con `dbmate up`.
- [x] C3 — Compat fixes F5/F6 incorporados y verificados en el schema resultante.
- [x] C4 — Matriz RLS re-ejecutada sobre schema consolidado; diferencias vs. base documentadas.
- [x] C5 — Documentación de uso y cierre de tarea.

## Progress evidence
- Inventario: 29 archivos en `agenda-virtual-liceo/migrations/` ordenados por fecha normalizada (`YYYYMMDD`), con `2026-04-27_notas_count_and_admin_rls.sql` ubicado después de `20260426_*` por orden cronológico real (el nombre con guiones lo hacía parecer anterior en orden lexicográfico).
- Consolidación: baseline único `db/migrations/20261104000000_baseline_consolidated.sql` generado por aplicar base + 29 migraciones en orden normalizado sobre `supabase/postgres:15.19.0.018` + `supabase/gotrue:v2.195.0`, aplicar F5/F6, `pg_dump --schema-only --schema=public --no-owner --no-privileges`, y envolver en migración dbmate up/down. Se re-agregaron trigger cross-schema `on_auth_user_created` y datos de referencia (grados/asignaturas/periodos) omitidos por el dump schema-only.
- dbmate: `dbmate up` aplicado en stack limpio (`agenda-consolidate`) con `ghcr.io/amacneil/dbmate:2`; `public.schema_migrations` contiene `20261104000000`. Aplicación observada en ~880ms.
- Compat F5/F6 en schema final: `handle_new_user()` tiene `prosecdef=true` y `proconfig={search_path=public}`; políticas `Admin modify ...` de `estudiantes_grupos`, `padres_estudiantes`, `asignaciones_docentes` usan `get_user_role()` (sin recursión RLS).
- Matriz RLS consolidada: `docker/spike-auth-rls/sql/verify-consolidated.sql` ejecutada por `/tmp/opencode/verify-consolidated.sh` contra stack limpio con baseline dbmate. Resultado: **48/48 PASS, ALL CHECKS PASSED**. Write checks: **2/2 denials** (`notas` insert y `mensajes` sender spoof). Artefactos copiados a `docker/spike-auth-rls/artifacts/matrix-consolidated.txt` y `docker/spike-auth-rls/artifacts/write-consolidated.txt` (gitignored).
- Deltas esperados vs `verify.sql` base (documentados en `verify-consolidated.sql`): `admin.asistencias 0→1` (20260307 admin select), `admin.boletines 1→2` (20260307 admin select + sync trigger crea boletín de `otro` desde nota), `docente/estudiante/padre/otro_estudiante.profiles 1|2|3→5` (20260322 "Users can view active profiles for messaging"), `otro_estudiante.boletines 0→1` (sync trigger).

## Findings
- `20260225_anuncios_crud_rls.sql` no hace `DROP POLICY IF EXISTS "Staff create announcements"` antes de crearla; la base ya la tiene. Consolidado conserva la política final.
- `20260322_perf_rls_initplan_phase2.sql` referencia `received_email_events`, inexistente en base/migraciones fuente. Se omitió por guardia en consolidación (tabla ausente).
- `20260410_fix_security_rls_notificaciones_and_function_search_path.sql` referencia `notificaciones`, inexistente. Se omitió por guardia en consolidación.
- `20260426_add_drive_public_url_to_anuncios/eventos.sql` + `20260915_drive_public_urls_array_*` conflictan con la base que ya define `drive_public_urls TEXT[]`. Consolidado conserva solo la forma plural de base.
- `20260930_mensajes_firma_titulo_profesional.sql` es idempotente sobre columnas ya presentes en base.
- `pg_dump --schema-only --schema=public` omite el trigger `on_auth_user_created` sobre `auth.users` y los datos de referencia; el baseline los repone explícitamente.
- La tabla de tracking dbmate se mantiene en `public.schema_migrations` (default); el down del baseline la preserva mediante schema temporal `_dbmate_preserve`.
- El puerto host-mapeado 127.0.0.1:9999 de GoTrue fue inestable en este entorno (TCP conecta, HTTP no responde); las verificaciones usan curl en red Docker (`curlimages/curl`) contra `auth:9999`.

## Next step
Fase 0.3 cerrada. Siguiente fase del backlog: 0.4 SRS mínimo formalizado o 0.5 modelo de amenazas, según prioridad de `openspec/changes/migrate-to-vps-hybrid/tasks.md`.
