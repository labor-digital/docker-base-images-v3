#!/usr/bin/env bash
# Auto-lane check (.design-log/001 §4.1): may this PR merge without a human review?
#
#   renovate-guard.sh <files.json>
#
# <files.json> is the PR's file list from GET /repos/{repo}/pulls/{n}/files. The PR's code is never
# checked out or executed; only this diff text is read.
# Exit 0 only if the PR is a pure upstream update of existing lines in docker-bake.hcl (PHP: patch or digest,
# Node: minor, patch or digest, never into another line), and every new digest is exactly what Docker Hub serves
# for that tag right now. Exit 1 otherwise, with the reasons on stderr.
#
# Self-test: REGISTRY_FIXTURE=<file with "image:tag digest" lines> replaces the Docker Hub lookup.
set -euo pipefail

files_json="${1:?usage: renovate-guard.sh <files.json>}"
here="$(cd "$(dirname "$0")" && pwd)"

fail() { echo "needs review: $*" >&2; exit 1; }

lookup() {
  if [ -n "${REGISTRY_FIXTURE:-}" ]; then
    awk -v r="$1" '$1 == r {print $2; f=1} END {exit !f}' "$REGISTRY_FIXTURE"
  else
    "$here/registry-digest.sh" "$1"
  fi
}

# 1. Exactly one file, docker-bake.hcl, modified in place
[ "$(jq 'length' "$files_json")" -eq 1 ] || fail "the PR changes $(jq 'length' "$files_json") files, the auto lane allows only docker-bake.hcl"
[ "$(jq -r '.[0].filename' "$files_json")" = "docker-bake.hcl" ] || fail "the changed file is $(jq -r '.[0].filename' "$files_json"), not docker-bake.hcl"
[ "$(jq -r '.[0].status' "$files_json")" = "modified" ] || fail "docker-bake.hcl is $(jq -r '.[0].status' "$files_json"), not modified"
patch=$(jq -r '.[0].patch // empty' "$files_json")
[ -n "$patch" ] || fail "GitHub returned no diff for docker-bake.hcl"

# 2. Every changed line is a version row (same format Renovate's regex manager writes).
#    A PHP line is a minor ("8.4"), a Node line is a major ("22").
row='^[[:space:]]*\{ line = "([0-9]+(\.[0-9]+)?)", image = "(php|node)", tag = "([0-9]+\.[0-9]+\.[0-9]+)(-[a-z0-9.-]+)", digest = "(sha256:[a-f0-9]{64})" \},[[:space:]]*$'
declare -A old_version=() old_suffix=() old_image=() old_digest=()
added=()
while IFS= read -r line; do
  case "$line" in
    @@*|" "*|"") continue ;;
    "\\ No newline at end of file") continue ;;
    -*|+*)
      body="${line:1}"
      [[ "$body" =~ $row ]] || fail "changed line is not a version row: $body"
      id="${BASH_REMATCH[1]}"
      if [[ "$line" == -* ]]; then
        [ -z "${old_version[$id]:-}" ] || fail "line $id removed twice"
        old_image[$id]="${BASH_REMATCH[3]}"
        old_version[$id]="${BASH_REMATCH[4]}"
        old_suffix[$id]="${BASH_REMATCH[5]}"
        old_digest[$id]="${BASH_REMATCH[6]}"
      else
        added+=("$body")
      fi
      ;;
    *) fail "unexpected diff line: $line" ;;
  esac
done <<< "$patch"

[ "${#added[@]}" -gt 0 ] || fail "no version row was changed"
[ "${#added[@]}" -eq "${#old_version[@]}" ] || fail "${#old_version[@]} rows removed but ${#added[@]} added"

# 3. Each added row replaces the row of the same line: same image, version still inside the line, same variant,
#    version not lower, and the new digest is what the registry serves for the new tag
seen=()
for body in "${added[@]}"; do
  [[ "$body" =~ $row ]]
  id="${BASH_REMATCH[1]}" image="${BASH_REMATCH[3]}" version="${BASH_REMATCH[4]}" suffix="${BASH_REMATCH[5]}" digest="${BASH_REMATCH[6]}"
  tag="$version$suffix" old_tag="${old_version[$id]:-}${old_suffix[$id]:-}"

  [ -n "${old_version[$id]:-}" ] || fail "line $id is new, new lines need a review"
  [[ " ${seen[*]:-} " != *" $id "* ]] || fail "line $id added twice"
  seen+=("$id")
  [ "$image" = "${old_image[$id]}" ] || fail "line $id changes image ${old_image[$id]} -> $image"
  case "$image" in
    php) [[ "$id" == *.* ]] || fail "php line $id is not a minor" ;;
    node) [[ "$id" != *.* ]] || fail "node line $id is not a major" ;;
  esac
  [[ "$version" == "$id".* ]] || fail "line $id gets tag $tag from another line"
  [ "$suffix" = "${old_suffix[$id]}" ] || fail "line $id changes variant ${old_suffix[$id]} -> $suffix"
  [ "$(printf '%s\n%s\n' "${old_version[$id]}" "$version" | sort -V | tail -n1)" = "$version" ] \
    || fail "line $id goes back from $old_tag to $tag"
  [ "$tag:$digest" != "$old_tag:${old_digest[$id]}" ] || fail "line $id is unchanged"

  current=$(lookup "$image:$tag") || fail "could not look up $image:$tag on Docker Hub"
  [ "$current" = "$digest" ] || fail "$image:$tag is $current on Docker Hub, the PR pins $digest"
  echo "ok: $id $image $old_tag -> $tag ($digest)"
done
