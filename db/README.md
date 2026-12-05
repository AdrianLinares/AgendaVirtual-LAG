# Database migrations (dbmate)

Consolidated, versioned, reproducible schema for the AgendaVirtual-LAG VPS migration. Tool: [dbmate](https://github.com/amacneil/dbmate).

## What's in here

- `migrations/20261104000000_baseline_consolidated.sql` — single baseline consolidating:
  - `agenda-virtual-liceo/supabase-schema.sql` (sha256 `0561b80a4e9b314bed8c513d387fdb89c6bea385eb57d996cb3d009d92007162`, source commit `a2d109c1fa173515893aa091d7061d8a0e32992e`)
  - 29 migrations from `agenda-virtual-liceo/migrations/` applied in normalized chronological order
  - Fase 0.2 spike compatibility fixes (see ADR `openspec/changes/migrate-to-vps-hybrid/adr-auth-rls-contract.md`):
    - F5: `public.handle_new_user()` `SET search_path = public`
    - F6: RLS recursion fix on `estudiantes_grupos`, `padres_estudiantes`, `asignaciones_docentes` admin-manage policies using `get_user_role()`
- `migrations/20261205000000_harden_signup_and_profile_visibility.sql` — Fase 0.5 hardening for the STRIDE findings T-18, T-21 and T-22 (see below).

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

## Security hardening (Fase 0.5)

The threat model confirmed three exploitable findings in the consolidated schema. `20261205000000_harden_signup_and_profile_visibility.sql` fixes them at the database layer and applies decisions D1, D3 and D4:

| Finding | Before | After |
|---|---|---|
| **T-18** signup role injection | `handle_new_user()` trusted `raw_user_meta_data->>'rol'`; `rol=administrador` on signup created an admin. | Trusts only `raw_app_meta_data->>'rol'` (service_role/Admin API) and only from the allowlist; everything else becomes `estudiante`. Public signup must still be disabled in production (D1, Fase 3). |
| **T-21** overbroad profile visibility | Every authenticated user could read every `activo=true` profile. | `Users can view messaging counterpart profiles`: staff see active profiles; students see teachers; parents see teachers/administrative/admin. Own profile, own children and assigned students/parents keep their existing policies. |
| **T-22** anonymous reads | `anon` read `grados` and `anuncios` addressed to `todos`. | `grados` policy is `TO authenticated` (RLS default-deny for `anon`); announcements to `todos` remain public by decision D4 because the public home page needs them. |

Staff keep directory-wide profile visibility because the current send rules allow staff to message anyone. Removing that residual requires a product change to the messaging rules, not just a policy edit.

## Verification

The Fase 0.2 RLS matrix is the regression oracle. Consolidated verification uses `docker/spike-auth-rls/sql/verify-consolidated.sql`, which re-derives expected counts for post-base policy changes (notably the messaging profile policy, admin `asistencias`/`boletines` selects, and the `boletines` sync trigger). The hardening has its own oracle, `docker/spike-auth-rls/sql/verify-hardening.sql` (16 checks H1–H16).

Verified on 2026-11-05 against a clean `supabase/postgres:15.19.0.018` + `supabase/gotrue:v2.195.0` stack with `dbmate up`: **48/48 PASS, 2/2 write denials** (pre-hardening composition). Evidence: `odd/tasks/consolidar-migraciones-dbmate.md`, `docker/spike-auth-rls/artifacts/matrix-consolidated.txt`, `docker/spike-auth-rls/artifacts/write-consolidated.txt` (gitignored).

Re-verified on 2026-12-05 with the hardening migration included:

- **RED** (baseline only, hardening held out): 8 hardening failures and 4 matrix failures (`estudiante`, `padre`, `otro_estudiante` profile counts and `anon.grados`); write denials 2/2.
- **GREEN** (baseline + hardening from a clean stack): **16/16 hardening checks, 48/48 matrix rows, 2/2 write denials**.
- Matrix deltas vs the pre-hardening composition: `estudiante.profiles 5→2`, `padre.profiles 5→4`, `otro_estudiante.profiles 5→2`, `anon.grados 12→0`.
- `dbmate down`/`up` round-trip verified.
- Evidence: `odd/tasks/endurecer-hallazgos-stride.md` and `docker/spike-auth-rls/artifacts/hardening-{red,green}-*.txt` (gitignored).
