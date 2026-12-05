# AgendaVirtual-LAG

Self-hosted reimplementation of the `agenda-virtual-liceo` school-management application, migrated from serverless (Cloudflare Pages/Workers + hosted Supabase) to a Docker Compose stack on a VPS.

The migration preserves the existing PostgreSQL RLS authorization model and adds a thin Node/TypeScript gateway in front of the database. The work is also an academic deliverable for the SENA *Tecnólogo en Análisis y Desarrollo de Software* productive stage, run under SDD (Spec-Driven Development) and strict TDD.

## Status

**Fase 0 (foundation) complete:**

- Auth/RLS contract proven on `supabase/postgres` + GoTrue (`openspec/changes/migrate-to-vps-hybrid/adr-auth-rls-contract.md`).
- Schema consolidated into a single dbmate baseline (`db/`).
- Requirements baseline and STRIDE threat model documented under `openspec/changes/migrate-to-vps-hybrid/`.
- Early hardening of the confirmed STRIDE findings T-18 (signup role injection), T-21 (overbroad profile visibility) and T-22 (anonymous reads): `db/migrations/20261205000000_harden_signup_and_profile_visibility.sql`, verified RED→GREEN (16/16 hardening checks, 48/48 RLS matrix, 2/2 write denials).

Next: Fase 1 (design per subsystem).

## Repository layout

| Path | Purpose |
|---|---|
| `apps/frontend/` | React + Vite + TypeScript SPA (target) |
| `apps/gateway/` | Node/TypeScript API gateway (target) |
| `db/` | dbmate migrations, env template, consolidation notes |
| `docker/` | Local reproducible stacks (auth/RLS spike) |
| `openspec/` | SDD artifacts: proposal, tasks, SRS, ADR, threat model |
| `odd/` | Task contracts and evidence (ODD) |

## Quick start

Auth/RLS spike (ephemeral, loopback-only):

```bash
cd docker/spike-auth-rls
cp env.example .env    # fill POSTGRES_PASSWORD and JWT_SECRET
./run.sh
```

Apply the database baseline to a `supabase/postgres` instance with GoTrue already migrated:

```bash
cp db/env.example db/.env
# edit DATABASE_URL
dbmate --env-file db/.env up
```

See `db/README.md` and `docker/spike-auth-rls/README.md` for prerequisites and details.

## Documentation

- `openspec/changes/migrate-to-vps-hybrid/proposal.md` — motivation, decisions, target architecture.
- `openspec/changes/migrate-to-vps-hybrid/tasks.md` — phase 0–8 backlog.
- `openspec/changes/migrate-to-vps-hybrid/01-analisis-levantamiento-requisitos/` — SRS (35 RF, 32 RNF).
- `openspec/changes/migrate-to-vps-hybrid/02-modelo-amenazas/` — STRIDE model, risk register, security decisions.
- `openspec/changes/migrate-to-vps-hybrid/adr-auth-rls-contract.md` — auth/RLS contract and Fase 0 evidence.

## Ground rules

- SDD per sub-change: `proposal → spec → design → tasks → apply → verify → sync → archive`.
- Strict TDD for implementation tasks: RED → GREEN → TRIANGULATE → REFACTOR, with evidence.
- Review budget: 300 changed lines per PR; split into chained PRs when exceeded.
- The source project `/home/adrian/Projects/agenda-virtual-liceo` is read-only reference.
- No secrets in the repository; only `VITE_*` values may reach the browser.
