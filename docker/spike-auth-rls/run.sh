#!/usr/bin/env bash
# Fase 0.2 spike runner: proves the self-hosted auth.uid() + RLS contract.
# Every run starts from an empty volume and exits non-zero on any mismatch.
set -euo pipefail

cd "$(dirname "$0")"

SPIKE_PASSWORD="${SPIKE_PASSWORD:-SpikePass!2026}"
SOURCE_SCHEMA="${SOURCE_SCHEMA:-../../../agenda-virtual-liceo/supabase-schema.sql}"
ARTIFACT_DIR="artifacts"
TS="$(date -u +%Y%m%dT%H%M%SZ)"
LOG="$ARTIFACT_DIR/run-$TS.log"
MATRIX="$ARTIFACT_DIR/matrix-$TS.txt"
WRITES="$ARTIFACT_DIR/write-checks-$TS.txt"

mkdir -p "$ARTIFACT_DIR"
exec > >(tee -a "$LOG") 2>&1

say() { printf '\n== %s ==\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 2; }

command -v docker >/dev/null 2>&1 || die "docker is not installed"
command -v python3 >/dev/null 2>&1 || die "python3 is required to decode GoTrue JWTs"
docker info >/dev/null 2>&1 || die "cannot reach the Docker daemon (add your user to the docker group, or start the daemon)"
[ -f "$SOURCE_SCHEMA" ] || die "source schema not found: $SOURCE_SCHEMA (set SOURCE_SCHEMA=/path/to/supabase-schema.sql)"

if [ ! -f .env ]; then
  umask 077
  {
    printf 'POSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 24)"
    printf 'JWT_SECRET=%s\n' "$(openssl rand -hex 32)"
  } > .env
  say "generated .env with random local secrets"
fi

set -a
# shellcheck disable=SC1091
. ./.env
set +a

AUTH_PORT="${SPIKE_AUTH_PORT:-9999}"
AUTH_URL="http://127.0.0.1:${AUTH_PORT}"

say "stack versions"
docker --version
docker compose version
echo "postgres image: supabase/postgres:15.19.0.018"
echo "auth image:     supabase/gotrue:v2.195.0"

say "schema provenance"
cp "$SOURCE_SCHEMA" sql/schema.snapshot.sql
echo "source path:   $SOURCE_SCHEMA"
echo "schema sha256: $(sha256sum sql/schema.snapshot.sql | awk '{print $1}')"
echo "source commit: $(git -C "$(cd "$(dirname "$SOURCE_SCHEMA")" && pwd)" rev-parse HEAD 2>/dev/null || echo unknown)"

say "reset stack (ephemeral volume)"
docker compose down -v --remove-orphans

say "start postgres"
docker compose up -d db
ready=0
for _ in $(seq 1 120); do
  # -h 127.0.0.1 skips the temporary init server (listen_addresses=''), and the
  # role check proves the image init scripts have actually run.
  if docker compose exec -T db pg_isready -h 127.0.0.1 -p 5432 -U postgres -d postgres >/dev/null 2>&1; then
    exists="$(docker compose exec -T db psql -U postgres -d postgres -tAc "select count(*) from pg_roles where rolname = 'supabase_auth_admin'" 2>/dev/null || true)"
    if [ "$exists" = "1" ]; then ready=1; break; fi
  fi
  sleep 1
done
[ "$ready" -eq 1 ] || { docker compose logs --no-color db | tail -80; die "postgres init did not complete"; }

say "provision gotrue role password (supabase/docker roles.sql equivalent)"
# postgres is demoted in this image, and supabase_auth_admin is a reserved role,
# so this must run as the real cluster superuser over TCP.
docker compose exec -T -e PGPASSWORD="$POSTGRES_PASSWORD" db psql -h 127.0.0.1 -U supabase_admin -d postgres \
  -v ON_ERROR_STOP=1 -q -v pgpass="$POSTGRES_PASSWORD" -f /spike/init-auth-password.sql

say "start gotrue (runs auth migrations, including the auth.uid() update)"
docker compose up -d auth
ready=0
for _ in $(seq 1 120); do
  if curl -fsS "$AUTH_URL/health" >/dev/null 2>&1; then ready=1; break; fi
  sleep 1
done
[ "$ready" -eq 1 ] || { docker compose logs --no-color auth | tail -80; die "gotrue never became healthy"; }
curl -fsS "$AUTH_URL/health"; echo

say "load application schema"
docker compose exec -T db psql -U postgres -d postgres -v ON_ERROR_STOP=1 -q -f /spike/schema.snapshot.sql

say "record auth.uid() definition installed by gotrue"
docker compose exec -T db psql -U postgres -d postgres -c "select pg_get_functiondef('auth.uid()'::regprocedure);"

say "apply base-schema compatibility fix for self-hosted GoTrue"
docker compose exec -T db psql -U postgres -d postgres -v ON_ERROR_STOP=1 -q -f /spike/compat-handle-new-user.sql

say "apply base-schema compatibility fix for the RLS recursion cycle"
docker compose exec -T db psql -U postgres -d postgres -v ON_ERROR_STOP=1 -q -f /spike/compat-rls-recursion.sql

say "create fixture users through gotrue signup"
signup() {
  local email="$1" name="$2" role="$3" code
  code="$(curl -sS -o "$ARTIFACT_DIR/signup.json" -w '%{http_code}' \
    -X POST "$AUTH_URL/signup" \
    -H 'Content-Type: application/json' \
    -d "{\"email\":\"$email\",\"password\":\"$SPIKE_PASSWORD\",\"data\":{\"nombre_completo\":\"$name\",\"rol\":\"$role\"}}")"
  [ "$code" = "200" ] || { cat "$ARTIFACT_DIR/signup.json"; die "signup failed for $email (HTTP $code)"; }
  echo "  $email -> $role"
}
signup admin@spike.local      "Admin Spike"      administrador
signup docente@spike.local    "Docente Spike"    docente
signup estudiante@spike.local "Estudiante Spike" estudiante
signup padre@spike.local      "Padre Spike"      padre
signup otro@spike.local       "Otro Estudiante"  estudiante

say "seed academic fixtures"
docker compose exec -T db psql -U postgres -d postgres -v ON_ERROR_STOP=1 -q -f /spike/seed.sql

claims_for() {
  local email="$1" token
  token="$(curl -fsS -X POST "$AUTH_URL/token?grant_type=password" \
    -H 'Content-Type: application/json' \
    -d "{\"email\":\"$email\",\"password\":\"$SPIKE_PASSWORD\"}" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')"
  TOKEN="$token" python3 -c 'import base64,os; p=os.environ["TOKEN"].split(".")[1]; p+="="*(-len(p)%4); print(base64.urlsafe_b64decode(p).decode())'
}

say "login and decode real gotrue JWTs"
ADMIN_CLAIMS="$(claims_for admin@spike.local)"
DOCENTE_CLAIMS="$(claims_for docente@spike.local)"
ESTUDIANTE_CLAIMS="$(claims_for estudiante@spike.local)"
PADRE_CLAIMS="$(claims_for padre@spike.local)"
OTRO_CLAIMS="$(claims_for otro@spike.local)"
echo "admin claims: $ADMIN_CLAIMS"

say "run RLS matrix"
docker compose exec -T db psql -U postgres -d postgres -v ON_ERROR_STOP=1 \
  -v admin_claims="$ADMIN_CLAIMS" \
  -v docente_claims="$DOCENTE_CLAIMS" \
  -v estudiante_claims="$ESTUDIANTE_CLAIMS" \
  -v padre_claims="$PADRE_CLAIMS" \
  -v otro_claims="$OTRO_CLAIMS" \
  -f /spike/verify.sql | tee "$MATRIX"

say "run write-path denial checks"
set +e
docker compose exec -T db psql -U postgres -d postgres \
  -v estudiante_claims="$ESTUDIANTE_CLAIMS" \
  -f /spike/write-checks.sql 2>&1 | tee "$WRITES"
set -e

say "verdict"
fail=0
if grep -q 'FAIL' "$MATRIX"; then
  echo "RLS matrix: FAIL"
  fail=1
else
  echo "RLS matrix: PASS"
fi

denials="$(grep -c 'violates row-level security policy' "$WRITES" || true)"
if [ "$denials" -ne 2 ]; then
  echo "write checks: expected 2 RLS denials, observed $denials"
  fail=1
elif grep -q 'INSERT 0 1' "$WRITES"; then
  echo "write checks: a forged write was accepted"
  fail=1
else
  echo "write checks: PASS (2 denials, no row persisted)"
fi

echo
echo "logs:   $LOG"
echo "matrix: $MATRIX"
echo "writes: $WRITES"
if [ "$fail" -eq 0 ]; then
  echo "SPIKE RESULT: PASS"
else
  echo "SPIKE RESULT: FAIL"
fi
exit "$fail"
