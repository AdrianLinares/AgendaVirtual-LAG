# ADR: Auth and RLS contract on the self-hosted PostgreSQL + GoTrue stack

- Status: Accepted
- Date: 2026-11-04
- Change: `migrate-to-vps-hybrid`, Fase 0.2 (blocking)
- Evidence: `docker/spike-auth-rls/` and `odd/tasks/auth-rls-spike.md`
- Final run: `docker/spike-auth-rls/artifacts/run-20261105T012333Z.log`

## Context

The source application relies on hosted Supabase semantics that vanilla PostgreSQL does not provide: `auth.users`, `auth.uid()`, the `authenticator` / `anon` / `authenticated` / `service_role` roles, and default privileges that make the `public` RLS policies usable. Fase 1 (design) and Fase 3 (gateway) must not start on the assumption that these behave identically on a self-hosted stack.

The spike boots the two upstream images that a self-hosted deployment would use, loads the source application schema, creates users through GoTrue signup, and checks the policy-derived visibility matrix with real GoTrue access tokens. It is disposable: later phases must not import it.

## Decision

Adopt `supabase/postgres:15.19.0.018` + `supabase/gotrue:v2.195.0` as the auth/RLS substrate for the hybrid design, with GoTrue started before the application schema is loaded.

**GO** for Fase 0.3 (consolidate the ~30 source migrations), conditional on:

1. Folding the two base-schema compatibility fixes into the consolidated schema.
2. Re-running this matrix against the consolidated schema, because later migrations change policy surface (see Findings F8).
3. Deciding in Fase 5/6 whether anonymous reads of `anuncios` and `grados` are acceptable.

The base schema alone is not deployable: it fails signup and fails every authenticated read of `profiles`.

## Evidence

- Tooling: Docker 29.9.1, Compose 5.6.0.
- Postgres image: `supabase/postgres:15.19.0.018`.
- Auth image: `supabase/gotrue:v2.195.0`.
- Application schema: source `agenda-virtual-liceo/supabase-schema.sql`, SHA-256 `0561b80a4e9b314bed8c513d387fdb89c6bea385eb57d996cb3d009d92007162`, source commit `a2d109c1fa173515893aa091d7061d8a0e32992e`.
- Stack: loopback-bound, ephemeral volume, healthchecked; the runner resets the volume each run.
- `auth.uid()` after GoTrue migrations:

```sql
select coalesce(
  nullif(current_setting('request.jwt.claim.sub', true), ''),
  (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
)::uuid
```

- Matrix: 48/48 rows PASS. Values are admin / docente / estudiante / padre / otro / anon:

| table | expected and observed |
| --- | --- |
| `profiles` | 5 / 3 / 1 / 2 / 1 / 0 |
| `notas` | 3 / 2 / 2 / 2 / 1 / 0 |
| `asistencias` | 0 / 1 / 1 / 1 / 0 / 0 |
| `mensajes` | 0 / 2 / 1 / 0 / 1 / 0 |
| `anuncios` | 4 / 2 / 2 / 1 / 2 / 1 |
| `boletines` | 1 / 0 / 1 / 1 / 0 / 0 |
| `grados` | 12 / 12 / 12 / 12 / 12 / 12 |
| `auth.uid()` matches token `sub` | yes / yes / yes / yes / yes / null-is-ok |

- Write checks: 2/2 forged writes denied (`notas` grade insert, `mensajes` forged sender); no row persisted.
- JWT: real GoTrue access token, payload decoded and passed as `SET LOCAL request.jwt.claims`, exactly as PostgREST does.

## Findings

- **F1 — Legacy `auth.uid()` ships in the image.** The image's `auth` init script defines the old version reading only `request.jwt.claim.sub`. GoTrue's migration `20211202183645_update_auth_uid.up.sql` installs the modern fallback to `request.jwt.claims -> 'sub'`. Starting GoTrue before the app schema (and before any request) is load-bearing.
- **F2 — GoTrue's DB role has no usable password.** The image creates `supabase_auth_admin` but does not set its password; GoTrue fails with `password authentication failed`. The official `supabase/docker` stack solves this in `volumes/db/roles.sql`. The spike runs `ALTER ROLE supabase_auth_admin WITH PASSWORD ...` before starting GoTrue.
- **F3 — `postgres` is demoted; `supabase_admin` is the cluster admin.** `postgres` has `rolsuper=false` but `rolbypassrls=true`, `REFERENCES`/`TRIGGER` on `auth.users`, `CREATE` on `public`, and membership in `anon`/`authenticated`/`service_role`. It cannot alter reserved roles and is not a member of `supabase_admin`. Role password provisioning must connect as `supabase_admin` over TCP with `POSTGRES_PASSWORD`.
- **F4 — Readiness race during image init.** `pg_isready` over the unix socket reports ready against the temporary init server, before the init scripts create `supabase_auth_admin`. Readiness must require a TCP check on `127.0.0.1` plus the role's existence.
- **F5 — `handle_new_user()` breaks signup.** The base function casts to `user_role` without a pinned `search_path`; GoTrue connects as `supabase_auth_admin` with `search_path=auth`, so every signup returns HTTP 500 with `ERROR: type "user_role" does not exist`. Fix: `ALTER FUNCTION public.handle_new_user() SET search_path = public`. The later source migration `20260410` pins only four other functions.
- **F6 — RLS recursion on `profiles`.** Any authenticated `SELECT` on `profiles` fails with `ERROR: infinite recursion detected in policy for relation "profiles"`. The cycle is `profiles."Parents view their children"` → `padres_estudiantes` → `padres_estudiantes."Admin modify padres_estudiantes"` (direct `EXISTS` on `profiles`) → `profiles`, with the same shape for `estudiantes_grupos` and `asignaciones_docentes`. Fix: express those admin checks with the existing SECURITY DEFINER `get_user_role()` helper, preserving administrador/administrativo semantics. This defect is invisible in hosted Supabase only if the deployed schema differs from this snapshot.
- **F7 — Anonymous reads.** `anon` reads the active announcement addressed to `todos` (the policy has no `TO` clause and the image grants `anon` SELECT on `public`). `grados` is publicly readable by design. Decide in Fase 5/6 whether to revoke `anon` grants or scope the announcement policy.
- **F8 — Base-only fidelity limit and known gaps.** The matrix uses the base schema, not the deployed one. Later migrations change policy surface; for example `20260322_perf_rls_initplan_phase2.sql` adds `Users can view active profiles for messaging`, which would raise `profiles` visibility for authenticated users, and `20260307_fix_asistencias_admin_select.sql` adds the admin `asistencias` override the base lacks. `admin` also has no `mensajes` override. The matrix must be re-derived and re-run after Fase 0.3 consolidation; the observed values above describe the base schema only.

## Deviations from the base schema

The spike applies exactly two documented compatibility steps after loading the base schema and before signup. Both are recorded as required consolidation work, not as fixes to the source:

- `sql/compat-handle-new-user.sql`: pins `handle_new_user()`'s `search_path` (F5).
- `sql/compat-rls-recursion.sql`: rewrites the three `Admin modify ...` policies on `estudiantes_grupos`, `padres_estudiantes` and `asignaciones_docentes` to use `get_user_role()` (F6).

Everything else is the unmodified base schema plus seed fixtures. No source file, migration, or hosted configuration was modified.

## Consequences

- The auth contract transfers to the self-hosted stack: role model, `auth.users`, modern `auth.uid()`, JWT claims, policy semantics, and write denials all behave as the application expects.
- Fase 0.3 is now mandatory and has concrete inputs: the two compatibility fixes, the known base-schema gaps, and the later policy changes that alter visibility.
- The spike's matrix becomes the regression oracle for Fase 0.3 and for the Fase 5 security work.
- The deployment must provision the GoTrue role password and wait for real init completion; both are easy to get wrong and produce confusing fatal errors.
- Anonymous reads and the admin gaps need explicit product/security decisions; they are documented rather than silently normalized.

## References

- `odd/tasks/auth-rls-spike.md` — task contract, S1–S7, execution findings.
- `docker/spike-auth-rls/README.md` — how to reproduce.
- `openspec/changes/migrate-to-vps-hybrid/tasks.md` — Fase 0.3 and downstream work.
- Source `agenda-virtual-liceo`: `supabase-schema.sql`, `migrations/20260307_fix_asistencias_admin_select.sql`, `migrations/20260322_perf_rls_initplan_phase2.sql`, `migrations/20260410_fix_security_rls_notificaciones_and_function_search_path.sql`.

## Fase 0.3 Consolidation outcome (2026-11-05)

The consolidated baseline `db/migrations/20261104000000_baseline_consolidated.sql` (dbmate) folds the base schema, 29 source migrations in normalized chronological order, and F5/F6 compatibility fixes. It was applied with `dbmate up` on a clean `supabase/postgres:15.19.0.018` + `supabase/gotrue:v2.195.0` stack.

The RLS regression matrix was re-derived for post-migration visibility and executed as `docker/spike-auth-rls/sql/verify-consolidated.sql`: **48/48 PASS, 2/2 write denials**. Artifacts: `docker/spike-auth-rls/artifacts/matrix-consolidated.txt`, `docker/spike-auth-rls/artifacts/write-consolidated.txt` (gitignored). Contract and evidence: `odd/tasks/consolidar-migraciones-dbmate.md`.

Expected deltas from the base matrix (F8) were confirmed: admin gains `asistencias`/`boletines` visibility from 20260307 migrations; all authenticated roles gain active-profile messaging visibility from 20260322 phase2; `otro_estudiante` gains own boletín from the 20260307 sync trigger. No unexpected RLS widening or write regression was observed.

Consolidation also resolved source inconsistencies (missing `Staff create announcements` drop; missing `received_email_events`/`notificaciones` tables referenced by later migrations; drive_public_url(s) shape conflict with base; schema-only dump omitting auth trigger and reference data). These are recorded in `db/README.md` and the ODD task.

## Fase 0.5 hardening of F7/F8 (2026-12-05)

The two open findings above were remediated at the database layer by `db/migrations/20261205000000_harden_signup_and_profile_visibility.sql`, before Fase 1:

- **F8 profile visibility (T-21).** `Users can view active profiles for messaging` (added by `20260322_perf_rls_initplan_phase2.sql`) is replaced by `Users can view messaging counterpart profiles`, scoped `TO authenticated`. Staff keep directory-wide visibility because the send rules let them message anyone; students see only teachers; parents see only teachers/administrative/admin. Own profile, own children and assigned students/parents keep their existing policies. The residual staff visibility is an accepted, documented product constraint.
- **F7 anonymous reads (T-22).** `grados` keeps its `anon` grant but its only SELECT policy is now `TO authenticated`, so RLS default-denies anonymous reads without turning them into a `42501` error (the PostgREST-compatible behavior). Announcements addressed to `todos` stay public by decision D4 because the anonymous home page consumes them; the policy now states `TO anon, authenticated` explicitly.
- **T-18 signup role injection.** `handle_new_user()` no longer reads `raw_user_meta_data->>'rol'`. It trusts only `raw_app_meta_data->>'rol'` (writable only through `service_role` / the Admin API) and only from the role allowlist; anything else becomes `estudiante`. `manage-users` is unaffected because it creates the user and then performs a privileged `profiles` upsert; the fixture flow was aligned to that path.

The RLS oracle was re-derived and re-run: RED (baseline only) 8 hardening failures + 4 matrix failures; GREEN 16/16 hardening checks, 48/48 matrix rows, 2/2 write denials; `dbmate down`/`up` round-trip verified. Evidence: `odd/tasks/endurecer-hallazgos-stride.md` and `docker/spike-auth-rls/artifacts/hardening-{red,green}-*.txt` (gitignored).
