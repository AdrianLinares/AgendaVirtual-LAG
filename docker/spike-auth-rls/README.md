# Fase 0.2 — Auth and RLS contract spike

Disposable stack that proves the self-hosted auth/RLS contract the migration
depends on: a real GoTrue access token, carried as `request.jwt.claims` (the way
PostgREST carries it), makes `auth.uid()` return the token subject and makes the
source schema's RLS policies return the expected rows.

Outcome is recorded in `openspec/changes/migrate-to-vps-hybrid/adr-auth-rls-contract.md`.
This directory is evidence, not production configuration. Do not import it.

## What runs

| Service | Image | Purpose |
| --- | --- | --- |
| `db` | `supabase/postgres:15.19.0.018` | Provides `auth` schema, roles (`authenticator`, `anon`, `authenticated`, `service_role`) and Supabase default privileges. |
| `auth` | `supabase/gotrue:v2.195.0` | Runs the real GoTrue migrations, including the modern `auth.uid()` that reads `request.jwt.claims`, and issues the JWTs used as evidence. |

Only loopback ports are published. The database volume is removed on every run.

## Requirements

- Docker Engine with Compose v2, usable by the invoking user.
- `python3` to decode JWT payloads.
- The source schema at `../../../agenda-virtual-liceo/supabase-schema.sql` by
  default, or point `SOURCE_SCHEMA` at it.

## Run

```bash
docker/spike-auth-rls/run.sh
```

The runner:

1. snapshots the source `supabase-schema.sql`, records its SHA-256 and the
   source commit, and loads it only into the disposable database;
2. provisions the GoTrue role password as `supabase_admin` (the image demotes
   `postgres` and reserves `supabase_auth_admin`) and applies two documented
   compatibility fixes: `handle_new_user()`'s `search_path`, and the base-schema
   RLS recursion cycle on the join tables;
3. signs up five fixture users through GoTrue, relying on the source
   `on_auth_user_created` trigger to create their `profiles` rows;
4. logs each user in and decodes the real JWT payload;
5. runs `sql/verify.sql`, which asserts a policy-derived visibility matrix for
   `profiles`, `notas`, `asistencias`, `mensajes`, `anuncios`, `boletines` and
   `grados`, plus the `auth.uid()` identity check and an anonymous baseline;
6. runs `sql/write-checks.sql`, which asserts that a student cannot insert a
   grade or forge a message sender;
7. exits non-zero on any mismatch.

Artifacts land in `artifacts/` (`run-*.log`, `matrix-*.txt`,
`write-checks-*.txt`) and are gitignored.

## Deliberate limits

- Only the base `supabase-schema.sql` plus the two documented compatibility
  fixes is loaded. The ~30 later migrations are consolidated in
  Fase 0.3; parity with the hosted project after those migrations is out of
  scope here and must be re-checked then.
- The comparison with the hosted project is semantic (same policy definitions),
  not a live side-by-side query. No hosted credentials are used.
- Secrets are generated locally into `.env` and are never committed.

## Cleanup

```bash
docker compose -f docker/spike-auth-rls/docker-compose.yml down -v --remove-orphans
```
