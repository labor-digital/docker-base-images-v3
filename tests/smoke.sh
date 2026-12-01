#!/usr/bin/env bash
# Smoke test for one built image. Runs in CI for every target and locally before review.
#
#   tests/smoke.sh <image-ref> <base|dev> <expected-version>
#   tests/smoke.sh labordigital/docker-base-images-v3:php-8.4.28 base 8.4.28
#   tests/smoke.sh labordigital/docker-base-images-v3:node-22.23.5-dev dev 22.23.5
#
# Checks every stack shares live here; tests/smoke/<stack>.sh adds the stack's own (stack = tag prefix).
set -euo pipefail

IMAGE="${1:?image ref}"
STAGE="${2:?base|dev}"
EXPECTED_VERSION="${3:?expected version, e.g. 8.4.28}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REF="${IMAGE%@*}"; REF="${REF##*/}"          # drop a digest and the registry/repo path
STACK="${REF#*:}"; STACK="${STACK%%[-0-9.]*}"  # tag prefix: php-8.4.28 -> php, node22-dev -> node
FAILURES=0

[ -f "$REPO_ROOT/tests/smoke/$STACK.sh" ] || { echo "no smoke test for stack '$STACK' (from $IMAGE)" >&2; exit 1; }

pass() { echo "  ok    $1"; }
fail() { echo "  FAIL  $1" >&2; FAILURES=$((FAILURES + 1)); }
check() { local name="$1"; shift; if "$@" > /dev/null 2>&1; then pass "$name"; else fail "$name"; fi; }
in_image() { docker run --rm --entrypoint bash "$IMAGE" -c "$1"; }

echo "Smoke test: $IMAGE ($STACK $STAGE, expecting $EXPECTED_VERSION)"

# --- static checks shared by every stack ---------------------------------------
check "doppler cli present" in_image 'doppler --version'
check "timezone Europe/Berlin" in_image '[ "$(cat /etc/timezone)" = Europe/Berlin ] && [ "$(readlink -f /etc/localtime)" = /usr/share/zoneinfo/Europe/Berlin ]'
check "locales en_US + de_DE" in_image 'locale -a | grep -qx en_US.utf8 && locale -a | grep -qx de_DE.utf8'
check "curl present (project health checks use it)" in_image 'command -v curl'
check "helpers load (ensure_dir, set_permissions)" in_image 'source /root/.bashrc && declare -F ensure_dir && declare -F set_permissions'
check "no TLS key baked into the image" in_image '[ ! -e /var/cert/merged.crt ]'
if [ "$STAGE" = "dev" ]; then
  check "dev tools (sudo git)" in_image 'command -v sudo && command -v git'
else
  check "no sudo/vim/nano in production image" in_image '! command -v sudo && ! command -v vim && ! command -v nano'
fi

# --- boot it like production (without doppler) --------------------------------
container="smoke-$$"
trap 'docker rm -f "$container" > /dev/null 2>&1 || true' EXIT
docker run -d --name "$container" "$IMAGE" /opt/bootstrap.sh > /dev/null

# Waits up to 30 s for a command inside the container to succeed
wait_for() { for _ in $(seq 1 30); do docker exec "$container" bash -c "$1" > /dev/null 2>&1 && return 0; sleep 1; done; return 1; }
# Users of all processes whose program is one of the given names (e.g. apache2; node npm), one per line.
# Read from /proc/<pid>/cmdline, which root can read for every user (exe/comm can't be used: Docker drops ptrace,
# and Node renames its main thread). The images have no ps.
process_users() {
  docker exec "$container" bash -c 'for p in /proc/[0-9]*; do
    a0="$(tr "\0" "\n" < "$p/cmdline" 2>/dev/null | head -n1)"; a0="${a0%% *}"
    for n in "$@"; do [ "${a0##*/}" = "$n" ] && stat -c %U "$p"; done
  done; true' _ "$@" | sort -u
}

# --- stack specific static and runtime checks ---------------------------------
# shellcheck source=/dev/null
source "$REPO_ROOT/tests/smoke/$STACK.sh"

if [ "$FAILURES" -gt 0 ]; then
  echo "$FAILURES check(s) failed for $IMAGE" >&2
  exit 1
fi
echo "All checks passed for $IMAGE"
