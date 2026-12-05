# Threat model STRIDE (Fase 0.5)

## Objective
Produce the initial threat model for the self-hosted VPS target, as a design input for Fase 1 and Fase 5, covering task 0.5 of `openspec/changes/migrate-to-vps-hybrid/tasks.md` and SENA security evidence tied to RNF-006..RNF-014.

## Problem
The migration changes the exposure model (internet-facing VPS, own gateway, own auth, Docker host) while preserving an RLS model built for hosted Supabase. Known source gaps (wildcard CORS, JWT in `localStorage`, no rate limiting/CAPTCHA/audit) and Fase 0 findings (anon reads, overbroad profile visibility, signup metadata) had no consolidated risk treatment, so design and implementation could silently carry them.

## Why
- Fase 1 design needs explicit security constraints, not implicit assumptions.
- Fase 5 needs a checklist of threats to verify adversarially rather than a generic OWASP pass.
- The signup-role and profile-visibility findings are exploitable as designed and must be decided before writing the gateway.
- The academic deliverable requires evidence for SENA point 6 and RNF-013.

## Scope and constraints
- Target architecture only: Nginx/TLS, SPA, gateway, GoTrue, PostgreSQL/RLS, email worker, Docker host, CI/CD.
- Inputs: SRS (`01-...`), proposal, tasks, ADR (`F1`–`F8`), consolidated baseline, source project read-only.
- Method: STRIDE per element and trust boundary; risk = likelihood × impact; stable `T-xx` IDs; explicit decisions `D-x`.
- No implementation, no pentest, no ASVS execution here; those belong to Fase 5.
- No source project modification. No changes to `proposal.md` or the SRS.

## TDD and delivery
- TDD: not applicable — documentation only, no executable behaviour. Verification is structural: threat IDs, STRIDE coverage, RNF mapping, and no orphan threats.
- Evidence: document set under `openspec/changes/migrate-to-vps-hybrid/02-modelo-amenazas/` plus the checked counts below.
- Delivery: 4 threat-model documents + this task doc + root `README.md`/`.gitignore` (Fase 0.1 closure). 459 lines across 7 files, all additive documentation; no PR split was made (same precedent as the SRS baseline), and no executable behaviour changed.

## Authorized scope and route
- Authorized by the user's request to continue with the next step after Fase 0.3.
- Route: direct execution in the parent session; documentation only.
- Edit surfaces: `openspec/changes/migrate-to-vps-hybrid/02-modelo-amenazas/` (new), `odd/tasks/modelo-amenazas-stride.md` (new), `openspec/changes/migrate-to-vps-hybrid/tasks.md` (checkboxes), root `README.md`/`.gitignore` (0.1). Source repo read-only.

## Delivery plan
- WU1: scope/method (`01`), assets/flows/boundaries (`02`).
- WU2: STRIDE tables (`03`) and risk register/decisions (`04`).
- WU3: close Fase 0 backlog (0.1, 0.4, 0.5) with evidence.
- WU4: mirror to Engram; commit only on user request.

## Checklist and progress
- [x] M1 — Scope, method, assumptions and limitations documented.
- [x] M2 — Assets, actors, data flows and trust boundaries enumerated.
- [x] M3 — STRIDE applied to every component and boundary crossing.
- [x] M4 — Risk register with likelihood/impact/severity and residual risk.
- [x] M5 — Decisions `D1`–`D7` with owner and phase deadline.
- [x] M6 — RNF-006..RNF-014 coverage and verification plan.

## Progress evidence
- Documents: `01-alcance-y-metodologia.md`, `02-activos-flujos-y-fronteras.md`, `03-modelo-stride.md`, `04-registro-riesgos.md`.
- Inventory: 10 assets (A-01..A-10), 8 data flows (DF-01..DF-08), 7 trust boundaries (TB-1..TB-7), 31 threats (T-01..T-31), 7 decisions (D1..D7).
- All six STRIDE categories present; every RNF-006..RNF-014 mapped to at least one threat and one verification activity.
- Findings confirmed against the consolidated baseline:
  - `handle_new_user()` reads `raw_user_meta_data->>'rol'` with no allowlist (baseline lines 178–192) → `T-18`, critical.
  - `Users can view active profiles for messaging` exposes every active profile to any authenticated user (baseline line 2134) → `T-21`.
  - Anonymous reads of announcements addressed to `todos` and of `grados` (ADR F7) → `T-22`.
  - Source gaps: `Access-Control-Allow-Origin: *` in both Edge Functions, JWT in `localStorage`, no rate limiting/CAPTCHA/audit → `T-04`, `T-09`, `T-15`, `T-17`.
- Fase 0.1 closure: root `README.md` (status, layout, quick start, documentation index) and `.gitignore` (deps, build, env/secrets, local artifacts).

## Findings
- The most severe threat is not infrastructure: it is authorization logic. Public signup plus role metadata equals self-service administrator creation. Disabling public signup is cheaper and stronger than trying to sanitize metadata later.
- Preserving RLS is necessary but not sufficient: the gateway must run as a non-`BYPASSRLS` role with per-transaction claims, or the security model is decorative.
- Two policies need product decisions, not code fixes: profile visibility (`D3`) and anonymous reads (`D4`). They are currently documented as findings, not silently normalized.
- Cookie-based sessions trade `localStorage` exfiltration risk for CSRF risk; both must be mitigated explicitly.
- Residual XSS impact and volumetric DDoS are accepted and stated, not hidden.

## Next step
Fase 1 (design), starting with 1.1 auth/gateway contract. Resolve `D1` and `D2` before Fase 3.2/3.3; `D3` before 4.3; `D4`/`D5` before Fase 5.3/5.5.
