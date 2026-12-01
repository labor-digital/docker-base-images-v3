# shellcheck shell=bash disable=SC2154 # container, IMAGE, STAGE, ... are set by tests/smoke.sh, which sources this file
# PHP checks, sourced by tests/smoke.sh (uses its IMAGE, STAGE, EXPECTED_VERSION, container and helpers)

# --- static --------------------------------------------------------------------
actual_version="$(in_image 'php -r "echo PHP_VERSION;"')"
[ "$actual_version" = "$EXPECTED_VERSION" ] && pass "php version $actual_version" || fail "php version is $actual_version"

loaded="$(in_image 'php -r "echo strtolower(implode(PHP_EOL, array_merge(get_loaded_extensions(), get_loaded_extensions(true))));"')"
loaded="${loaded//zend opcache/opcache}"
# extensions.txt is what we install; the rest ship with the official image and projects rely on them
for ext in $(grep -vE '^\s*(#|$)' "$REPO_ROOT/images/php/extensions.txt") curl mbstring fileinfo iconv openssl sodium; do
  grep -qx "$ext" <<< "$loaded" && pass "extension $ext" || fail "extension $ext not loaded"
done

for feature in "JPEG Support" "WebP Support" "FreeType Support"; do
  check "gd $feature" in_image "php -r 'exit(gd_info()[\"$feature\"] ? 0 : 1);'"
done

if [ "$STAGE" = "dev" ]; then
  check "composer works" in_image '/usr/local/bin/composer.phar --version'
  check "composer wrapper defined" in_image 'source /root/.bashrc && declare -F composer'
  check "mysql client" in_image 'command -v mysql'
  check "dev php.ini (display_errors=On)" in_image '[ "$(php -r "echo ini_get(\"display_errors\");")" = 1 ]'
else
  check "display_errors off" in_image '[ -z "$(php -r "echo ini_get(\"display_errors\");")" ]'
fi

# --- runtime -------------------------------------------------------------------
docker exec "$container" bash -c 'echo "<?php echo \"smoke-ok\";" > /var/www/html/test.php'
if wait_for 'curl -fsS http://localhost/test.php | grep -q smoke-ok'; then pass "http serves php"; else fail "http serves php"; docker logs "$container" >&2 || true; fi
# Only valid at runtime: the vhost needs /var/cert/merged.crt, which bootstrap generates (nothing is baked in)
check "apache config valid (apachectl -t)" docker exec "$container" apachectl -t
check "https serves php (self-signed)" docker exec "$container" bash -c 'curl -fsSk https://localhost/test.php | grep -q smoke-ok'
check "generated cert is private (600)" docker exec "$container" bash -c '[ "$(stat -c %a /var/cert/merged.crt)" = 600 ]'
apache_users="$(process_users apache2)"
grep -qx www-data <<< "$apache_users" && pass "apache workers run as www-data" || fail "apache workers run as www-data (got: ${apache_users//$'\n'/ })"
