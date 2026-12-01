#!/usr/bin/env bash
# Runs scripts/new-versions.sh against every case folder here, without network access.
# A case has bake.hcl (input), today, expect (lines its output must contain) and optionally expected.hcl (the
# result; missing = must stay unchanged), stack (STACK for the run) and its own php.json / node.json / registry.txt
# instead of the shared ones.
# fail-* cases must stop with a deliberate "new-versions: " error and leave the file unchanged.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
failures=0

for dir in "$here"/*/; do
  name=$(basename "$dir")
  pick() { if [ -f "$dir/$1" ]; then echo "$dir/$1"; else echo "$here/$1"; fi; }
  cp "$dir/bake.hcl" "$tmp/$name.hcl"
  rc=0
  stack=""; [ ! -f "$dir/stack" ] || stack=$(cat "$dir/stack")
  out=$(STACK="$stack" BAKE_FILE="$tmp/$name.hcl" TODAY=$(cat "$dir/today") PHP_FEED=$(pick php.json) NODE_FEED=$(pick node.json) \
    REGISTRY_FIXTURE=$(pick registry.txt) "$here/../../scripts/new-versions.sh" 2>&1) || rc=$?

  problems=()
  case "$name" in
    fail-*) [ "$rc" -ne 0 ] && grep -q "^new-versions: " <<< "$out" || problems+=("expected a deliberate failure, got exit $rc") ;;
    *) [ "$rc" -eq 0 ] || problems+=("exit $rc") ;;
  esac
  expected="$dir/expected.hcl"; [ -f "$expected" ] || expected="$dir/bake.hcl"
  diff -u "$expected" "$tmp/$name.hcl" > "$tmp/diff" || problems+=("docker-bake.hcl differs: $(cat "$tmp/diff")")
  while IFS= read -r want; do
    grep -qxF -- "$want" <<< "$out" || problems+=("missing output line: $want")
  done < "$dir/expect"

  if [ "${#problems[@]}" -eq 0 ]; then
    echo "ok    $name: $(head -n1 <<< "$out")"
  else
    printf 'FAIL  %s:\n%s\n--- output:\n%s\n' "$name" "$(printf '  %s\n' "${problems[@]}")" "$out"
    failures=$((failures + 1))
  fi
done

[ "$failures" -eq 0 ] || { echo "$failures new-versions self-test case(s) failed" >&2; exit 1; }
