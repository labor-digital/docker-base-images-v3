#!/usr/bin/env bash
# Boilerplate test (.design-log/001 §5.6): starts boilerplates/php with docker compose, the way `lab up` does,
# on a locally built dev image, and checks HTTP, HTTPS and the dev hooks. CI runs it for the line the boilerplate defaults to.
#
#   tests/boilerplate.sh <dev-image-ref>
#   tests/boilerplate.sh labordigital/docker-base-images-v3:php-8.5.13-dev
#
# Needs ports 80 and 443 on 127.0.0.1. Pulls the boilerplate's other services (mysql, ubuntu, import-export) if missing.
set -euo pipefail

IMAGE="${1:?dev image ref, e.g. labordigital/docker-base-images-v3:php-8.5.13-dev}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$IMAGE" == *:*-dev ]] || { echo "expected a -dev image ref (repo:tag-dev), got $IMAGE" >&2; exit 1; }
# compose would otherwise pull the published tag from Docker Hub and test that instead
docker image inspect "$IMAGE" > /dev/null || { echo "$IMAGE is not built locally (docker buildx bake <target> --load)" >&2; exit 1; }

# Left behind on purpose: it holds files written by the container (vendor/, logs) that may belong to www-data
WORK="$(mktemp -d)"
APP="$WORK/app"
NAME="boilerplate-test-$$"
echo "Boilerplate test: boilerplates/php on $IMAGE in $WORK"

# What `lab init` and `lab up` create: the project in app/, data dirs next to it, .env from .env.template, .env.app
cp -R "$REPO_ROOT/boilerplates/php" "$APP"
jq -r '.replaceProjectNameIn[]' "$APP/lab.boilerplate.json" | while read -r f; do
  [ ! -f "$APP/$f" ] || NAME="$NAME" perl -pi -e 's/§PROJECT_(SHORT_)?NAME§|\{\{PROJECT_(SHORT_)?NAME\}\}/$ENV{NAME}/g' "$APP/$f"
done
mkdir "$WORK/data" "$WORK/logs" "$WORK/import" "$WORK/ssh"
# composer runs as www-data. Docker Desktop (macOS) bind mounts ignore ownership; on a Linux runner the copy
# belongs to the runner's uid, so www-data needs write access to write composer.lock and vendor/
chmod -R a+rwX "$APP/src"
: > "$APP/.env.app"
tag="${IMAGE##*:}"
values=(
  "DOCKER_BASE_IMAGE=${IMAGE%:*}"
  "DOCKER_BASE_TAG=${tag%-dev}"
  "COMPOSE_PROJECT_NAME=$NAME"
  "APP_IP=127.0.0.1"
  "APP_DOMAIN=localhost"
  "MYSQL_ROOT_PASSWORD=test-$$"
  "APP_WORKING_DIR=$APP/src"
  "APP_DATA_DIR=$WORK/data"
  "APP_LOG_DIR=$WORK/logs"
  "APP_IMPORT_DIR=$WORK/import"
  "APP_SSH_DIR=$WORK/ssh"
  "APP_OPT_DIR=$APP/opt"
  "APP_ROOT_DIR=$APP"
)
# Replace the value of every KEY= line in the template that we set, keep the rest
awk 'NR == FNR { split($0, kv, "="); v[kv[1]] = $0; next }
     { k = $0; sub(/=.*/, "", k) } k in v { print v[k]; next } { print }' \
  <(printf '%s\n' "${values[@]}") "$APP/.env.template" > "$APP/.env"

# No Doppler token in a test: start bootstrap directly, as the commented entrypoint in docker-compose.yml describes
printf 'services:\n  app:\n    entrypoint: ["/opt/bootstrap.sh"]\n' > "$WORK/no-doppler.yml"
compose() { docker compose --project-directory "$APP" -f "$APP/docker-compose.yml" -f "$WORK/no-doppler.yml" "$@"; }

cleanup() {
  [ "${ok:-0}" = 1 ] || compose logs --no-color app 2>&1 | tail -n 50 || true
  compose down -v --remove-orphans > /dev/null 2>&1 || true
}
trap cleanup EXIT

# --wait: until the compose health check (https://APP_DOMAIN/test.php inside the container) passes
compose up -d --quiet-pull --wait --wait-timeout 300 app

FAILURES=0
pass() { echo "  ok    $1"; }
fail() { echo "  FAIL  $1" >&2; FAILURES=$((FAILURES + 1)); }
expect() { local name="$1" want="$2"; shift 2; if "$@" 2>/dev/null | grep -qF "$want"; then pass "$name"; else fail "$name"; fi; }

expect "http://127.0.0.1/test.php answers OK" "OK" curl -fsS --max-time 10 http://127.0.0.1/test.php
expect "https://127.0.0.1/ serves the boilerplate (self-signed cert)" "Hello World" curl -fsSk --max-time 10 https://127.0.0.1/
expect "the certificate was generated in the container" "CN=localhost" \
  bash -c 'openssl s_client -connect 127.0.0.1:443 -servername localhost < /dev/null 2>/dev/null | openssl x509 -noout -subject -nameopt RFC2253'
# opt/development.sh is mounted to /opt/project/ and runs composer install at boot
if [ -f "$APP/src/vendor/autoload.php" ]; then pass "dev hook ran (composer install)"; else fail "dev hook ran (composer install)"; fi

if [ "$FAILURES" -gt 0 ]; then
  echo "$FAILURES check(s) failed for boilerplates/php on $IMAGE" >&2
  exit 1
fi
ok=1
echo "Boilerplate test passed for $IMAGE"
