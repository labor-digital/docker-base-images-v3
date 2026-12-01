# shellcheck shell=bash disable=SC2154 # container, IMAGE, STAGE, ... are set by tests/smoke.sh, which sources this file
# Node checks, sourced by tests/smoke.sh (uses its IMAGE, STAGE, EXPECTED_VERSION, container and helpers)

# --- static --------------------------------------------------------------------
actual_version="$(in_image 'node --version')"
[ "$actual_version" = "v$EXPECTED_VERSION" ] && pass "node version $actual_version" || fail "node version is $actual_version"
check "npm works" in_image 'npm --version'
check "runuser present (bootstrap drops to node with it)" in_image 'command -v runuser'
# Project hooks and /opt/build.sh call npm after sourcing .bashrc; like v2, that npm must run as node, not root
check "npm in hooks runs as the node user" in_image 'source /root/.bashrc && cd /var/www/html && [ "$(npm exec -c whoami)" = node ]'

if [ "$STAGE" = "dev" ]; then
  check "NODE_ENV=development" in_image '[ "$NODE_ENV" = development ]'
  check "nodemon and npm-check-updates" in_image 'nodemon --version && ncu --version'
  check "npm wrapper defined" in_image 'source /root/.bashrc && declare -F npm && declare -F n && declare -F ncu'
else
  check "NODE_ENV=production" in_image '[ "$NODE_ENV" = production ]'
fi

# --- runtime: the default app (/var/www/html/package.json) serves on 8000 ------
if wait_for 'curl -fsS http://localhost:8000/ | grep -q "Hello World"'; then pass "http serves the default app on 8000"; else fail "http serves the default app on 8000"; docker logs "$container" >&2 || true; fi
check "volume dirs writable for the app (owned by node)" docker exec "$container" bash -c '[ "$(stat -c %U /var/www/logs)" = node ] && [ "$(stat -c %U /var/www/html_data)" = node ]'
# npm and the app are both node processes; none of them may run as root
node_users="$(process_users node npm)"
[ "$node_users" = node ] && pass "npm and the app run as the node user" || fail "npm and the app run as the node user (got: ${node_users//$'\n'/ })"
