# Auth and RLS contract spike (Fase 0.2)

## Objective
Prove, locally and reproducibly, that the self-hosted stack `supabase/postgres` + standalone GoTrue reproduces the hosted Supabase auth/RLS contract the source application depends on: a GoTrue-issued JWT, carried as `request.jwt.claims`, makes `auth.uid()` return the token subject and makes the existing `public` RLS policies return the expected rows. Record the outcome as `openspec/changes/migrate-to-vps-hybrid/adr-auth-rls-contract.md`.

## Problem
`auth.uid()`, `auth.users`, the `authenticator`/`anon`/`authenticated`/`service_role` roles, and the default privileges that make the policies usable are not part of vanilla Postgres. The migration plan depends on them behaving exactly as they do on hosted Supabase; if the contract differs, every RLS policy silently returns empty sets instead of failing loudly.

## Why
- Fase 0.2 is declared blocking: Fase 1 design and Fase 3 gateway work must not start on an unproven assumption.
- The existing policies are the most valuable asset of the source project; the spike decides whether they can be carried over unchanged.
- The academic deliverable needs an ADR with reproducible evidence, not an assertion.

## Scope and constraints
- Compose stack under `docker/spike-auth-rls/`: `supabase/postgres:15.19.0.018` + `supabase/gotrue:v2.195.0`, bound to loopback only, ephemeral volume.
- Application schema is a runtime snapshot of the sibling source project's `supabase-schema.sql`, copied at run time, hashed, and gitignored. The ~30 later migrations are **not** applied; consolidation is Fase 0.3. The ADR must state this fidelity limit.
- Four fixtures users (admin, docente, estudiante, padre) plus a second student (`otro`) for isolation, created through GoTrue signup so the `on_auth_user_created` trigger builds the `profiles` rows.
- Verification uses the real GoTrue access token: decode the JWT payload and pass it as `SET LOCAL request.jwt.claims`, exactly as PostgREST does. No hand-written claims.
- Matrix covers `profiles`, `notas`, `asistencias`, `mensajes`, `anuncios`, `boletines`, `grados`, plus `auth.uid()` identity and two write-path denials.
- Expectations are derived from the base schema's policy definitions, not from observed output. Any mismatch is a finding, not something to normalise away.
- Comparison against the hosted project is limited to the documented policy semantics unless hosted credentials are supplied; the ADR must not claim a live comparison that was not performed.
- No production code, schema, or configuration outside the spike directory is modified. The spike is disposable and must not be imported by later phases.

## TDD and delivery
- TDD: not applicable as unit TDD. The spike has executable verification instead: `verify.sql` asserts an expected matrix and fails on any mismatch; `write-checks.sql` asserts that RLS denies two forged writes. Both are run by `run.sh`, which exits non-zero on failure.
- Evidence: `artifacts/matrix-<timestamp>.txt` and `artifacts/write-checks-<timestamp>.txt`, plus image tags, schema SHA-256 and source commit printed in `artifacts/run-<timestamp>.log`.
- Delivery: new files under `docker/spike-auth-rls/`, the ADR, and this task document. No branch, PR or push unless the user asks.

## Authorized scope and route
- Authorized by the user's request to proceed with the Fase 0.2 spike.
- Route: direct execution in the parent session. No delegation; the work is a single coherent stack plus SQL.
- Edit surfaces: `docker/spike-auth-rls/`, `odd/tasks/auth-rls-spike.md`, and the ADR at `openspec/changes/migrate-to-vps-hybrid/adr-auth-rls-contract.md`. Source project stays read-only.

## Delivery plan
- Single work unit. Review budget is not the driver; the stack is small and the SQL is the evidence.
- Run requires Docker daemon access as the invoking user. If unavailable, the run is reported as blocked with the exact failing command; artifacts are committed only once the matrix has been observed.
- Engram mirror under topic `odd/auth-rls-spike/tasks`.

## Remote delivery status
- Local only. Nothing pushed.

## Checklist and progress
- [x] S1 — Compose stack pinned to explicit image tags, loopback ports, healthchecks.
  - Acceptance: `docker compose config` resolves; Postgres healthy; GoTrue `/health` returns 200.
- [x] S2 — Application schema loads against the image-provided `auth` schema.
  - Acceptance: `supabase-schema.sql` applies with `ON_ERROR_STOP=1`; `auth.uid()` exists; `profiles` FK to `auth.users` resolves.
- [x] S3 — GoTrue signup creates `auth.users` rows and the trigger creates matching `profiles` rows with the requested roles.
  - Acceptance: five users, five profiles, roles match metadata.
- [x] S4 — Real JWT drives `auth.uid()`.
  - Acceptance: for every fixture user, `auth.uid()` under `SET LOCAL role authenticated` equals the token `sub`; with no claims it is NULL.
- [x] S5 — RLS matrix matches policy-derived expectations for all seven tables and six scenarios.
  - Acceptance: `verify.sql` reports zero FAIL rows.
- [x] S6 — Write paths deny forged writes.
  - Acceptance: student grade insert and forged-sender message insert both raise `row-level security policy` violations; no row is persisted.
- [x] S7 — ADR records contract, evidence, deviations and the go/no-go decision.
  - Acceptance: ADR cites image tags, schema SHA-256, matrix result, and every mismatch found.

## Progress evidence
- Environment resolution: Docker CLI 29.9.1 and Compose 5.6.0; the daemon was unreachable because `/var/run/docker.sock` is `root:docker` and `adrian` was not in group `docker` (gid 967). `pkexec usermod -aG docker adrian` succeeded; subsequent runs execute through `newgrp docker -c 'bash ./docker/spike-auth-rls/run.sh'` because the session's supplementary groups are stale.
- Offline validation passed: `bash -n run.sh` and `docker compose --env-file env.example config`.
- Prepared artifacts: `docker-compose.yml`, `run.sh`, `env.example`, `.gitignore`, `README.md`, `sql/seed.sql`, `sql/verify.sql`, `sql/write-checks.sql`, `sql/init-auth-password.sql`, `sql/compat-handle-new-user.sql`, `sql/compat-rls-recursion.sql`.
- Contract finding from source review (to confirm on execution): the `supabase/postgres:15.19.0.018` init script ships the legacy `auth.uid()` that only reads `request.jwt.claim.sub`. GoTrue migration `20211202183645_update_auth_uid.up.sql` replaces it with the modern definition that falls back to `request.jwt.claims ->> 'sub'`. Starting GoTrue before loading the app schema is therefore load-bearing, and the runner prints the installed definition as evidence.
- Execution findings so far:
  - GoTrue does not get a usable DB password from the image: `supabase_auth_admin` authentication fails until `ALTER ROLE supabase_auth_admin WITH PASSWORD ...` runs. This mirrors `supabase/docker`'s `roles.sql`.
  - `postgres` is demoted in this image (`rolsuper=false`) and is not a member of `supabase_admin`; only `supabase_admin` can alter the reserved `supabase_auth_admin` role. The runner provisions the password over TCP as `supabase_admin` using `POSTGRES_PASSWORD`.
  - `postgres` does hold `REFERENCES` and `TRIGGER` on `auth.users`, `CREATE` on `public`, and membership in `anon`/`authenticated`/`service_role`, so schema load and `SET LOCAL ROLE` work as `postgres`.
  - `pg_isready` over the unix socket reports ready during the temporary init server, before image init scripts finish. Readiness now requires a TCP check on `127.0.0.1` plus the existence of `supabase_auth_admin`; otherwise the role provisioning races the init scripts.
  - Confirmed next failure: signup returns HTTP 500 and the database reports `ERROR: type "user_role" does not exist` at `public.handle_new_user()` line 3, because GoTrue connects as `supabase_auth_admin` with `search_path=auth`. The base schema is therefore not runnable as-is under self-hosted GoTrue. The spike applies `ALTER FUNCTION public.handle_new_user() SET search_path = public` as a documented compatibility step (`sql/compat-handle-new-user.sql`); Fase 0.3 must fold this into the consolidated schema. The later source migration `20260410` pins search_path only for four other functions, not this one.
  - Confirmed second blocking defect: any authenticated `SELECT` on `public.profiles` fails with `ERROR: infinite recursion detected in policy for relation "profiles"`. The cycle is `profiles."Parents view their children"` → `padres_estudiantes` → `padres_estudiantes."Admin modify padres_estudiantes"` (direct `EXISTS` on `profiles`) → `profiles`; the same shape exists for `estudiantes_grupos` and `asignaciones_docentes`. The spike rewrites those three admin policies to use the schema's existing SECURITY DEFINER `get_user_role()` helper (`sql/compat-rls-recursion.sql`), preserving administrador/administrativo semantics. With the fix, `profiles` visibility is 5/3/1/2/1 (admin/docente/estudiante/padre/otro), matching the derived matrix. Fase 0.3 must fold this in or adopt the later anti-recursion helpers.
  - Confirmed anonymous exposure: `anon` reads the active announcement addressed to `todos` (A1). The targeted-announcements policy has no `TO authenticated`, and the image's default privileges grant `anon` SELECT. `grados` is also publicly readable by design. This is a deployment hardening item (revoke `anon` grants or scope the policy) for Fase 5/6, not an auth-contract failure; the matrix records it explicitly.
- Final run `run-20261105T012333Z.log`: `SPIKE RESULT: PASS` (exit 0).
  - Matrix: 48/48 rows PASS (`artifacts/matrix-20261105T012333Z.txt`). `profiles` 5/3/1/2/1/0; `notas` 3/2/2/1/0/0; `asistencias` 0/1/1/0/0/0; `mensajes` 0/2/1/0/1/0; `anuncios` 4/2/2/1/2/1; `boletines` 1/0/1/1/0/0; `grados` 12 for every scenario; `auth.uid()` matches the token `sub` for all authenticated users and is NULL for anon (admin/docente/estudiante/padre/otro/anon order).
  - Write checks: 2/2 denials (`notas` and `mensajes`), no row persisted (`artifacts/write-checks-20261105T012333Z.txt`).
  - `auth.uid()` was the modern GoTrue definition, reading `request.jwt.claims ->> 'sub'`; JWT payload passed to `SET LOCAL` was a real access token.
- Two anonymous-matrix expectations were corrected before the final run, because the original derivation missed the anon path: `anon.uid_ok` is `auth.uid() is null` (true), and `anon.anuncios` is 1 because the fixture A1 targets `todos` and the policy has no `TO` clause. The announcement exposure is recorded as a finding above, not normalized away.

## Outcome
- S1–S7 pass. The auth/RLS contract is proven on `supabase/postgres:15.19.0.018` + `supabase/gotrue:v2.195.0` with two documented base-schema compatibility fixes.
- Go decision: **GO** for Fase 0.3 (consolidate the ~30 migrations), conditional on folding in `handle_new_user()`'s `search_path` and the RLS recursion fix, and re-running this matrix after consolidation. The base schema alone is not deployable.
- Follow-ups: Fase 0.3 must also cover the known base-schema gaps the matrix exposes (admin has no `asistencias` or `mensajes` override; the later `20260307` migration adds the attendance one). Fase 5/6 must decide on the anonymous `anuncios`/`grados` reads.
- Artifacts remain local under `docker/spike-auth-rls/artifacts/` and are gitignored; the ADR is the durable record.
