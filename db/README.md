# Database migrations (dbmate)

Consolidated, versioned, reproducible schema for the AgendaVirtual-LAG VPS migration. Tool: [dbmate](https://github.com/amacneil/dbmate).

## What's in here

- `migrations/20261104000000_baseline_consolidated.sql` — single baseline consolidating:
  - `agenda-virtual-liceo/supabase-schema.sql` (sha256 `0561b80a4e9b314bed8c513d387fdb89c6bea385eb57d996cb3d009d92007162`, source commit `a2d109c1fa173515893aa091d7061d8a0e32992e`)
  - 29 migrations from `agenda-virtual-liceo/migrations/` applied in normalized chronological order
  - Fase 0.2 spike compatibility fixes (see ADR `openspec/changes/migrate-to-vps-hybrid/adr-auth-rls-contract.md`):
    - F5: `public.handle_new_user()` `SET search_path = public`
    - F6: RLS recursion fix on `estudiantes_grupos`, `padres_estudiantes`, `asignaciones_docentes` admin-manage policies using `get_user_role()`

## Prerequisites

The target database must be a `supabase/postgres` instance with GoTrue already migrated (the `auth` schema, `auth.uid()`, roles `anon/authenticated/service_role/authenticator`, and GoTrue-managed tables must exist). This matches the Fase 0.2 contract.

## Usage

```bash
cp db/env.example db/.env
# edit DATABASE_URL

# Apply
dbmate --env-file db/.env up

# Status
dbmate --env-file db/.env status
```

The migrations table is `public.schema_migrations` (dbmate default). The baseline down migration preserves it while recreating `public`.

## Consolidation notes

Applying the original base+29 migrations on a clean stack exposed source inconsistencies that are resolved in this baseline:

- `20260225_anuncios_crud_rls.sql` did not drop `Staff create announcements` before recreating it (conflicts with base). Consolidated state includes the final policy.
- `20260322_perf_rls_initplan_phase2.sql` referenced `received_email_events` (not present in the source base/migrations). Guarded in consolidation; policy is omitted because the table does not exist.
- `20260410_fix_security_rls_notificaciones_and_function_search_path.sql` referenced `notificaciones` (not present). Guarded in consolidation.
- `20260426_add_drive_public_url_to_anuncios/eventos.sql` added singular `drive_public_url`, but the base schema already had plural `drive_public_urls TEXT[]`; `20260915_*` tried to rename singular->plural. Consolidated state keeps the base plural columns only.
- `20260930_mensajes_firma_titulo_profesional.sql` targets columns already present in base (`profiles.titulo_profesional`, `mensajes.firma`); idempotent.

These are recorded as consolidation findings; the baseline represents the final intended schema state.

## Verification

The Fase 0.2 RLS matrix is the regression oracle. Consolidated verification uses `docker/spike-auth-rls/sql/verify-consolidated.sql`, which re-derives expected counts for post-base policy changes (notably `Users can view active profiles for messaging` from `20260322_perf_rls_initplan_phase2.sql`, admin `asistencias`/`boletines` selects, and the `boletines` sync trigger).

Verified on 2026-11-05 against a clean `supabase/postgres:15.19.0.018` + `supabase/gotrue:v2.195.0` stack with `dbmate up`: **48/48 PASS, 2/2 write denials**. Evidence: `odd/tasks/consolidar-migraciones-dbmate.md`, `docker/spike-auth-rls/artifacts/matrix-consolidated.txt`, `docker/spike-auth-rls/artifacts/write-consolidated.txt` (gitignored).
