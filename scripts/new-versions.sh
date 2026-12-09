#!/usr/bin/env bash
# New PHP and Node lines (.design-log/001 §4.2). Edits docker-bake.hcl only, never anything else.
#
#   new-versions.sh > summary.md
#
# - Adds a line that is released (Node: also LTS), not EOL, missing from docker-bake.hcl, and whose official image
#   for the line's latest version exists on Docker Hub. The row gets that tag's digest and the stack's tag variant.
# - Removes the row of a line that is past EOL (no longer rebuilt, its published tags stay) and appends the line to
#   EOL_LINES, unless the line is in KEEP_LINES (humans only): then it is kept and reported.
# - Reports lines whose EOL is less than 90 days away.
# STACK=php or STACK=node limits the run to one stack (the workflow opens one PR per stack).
# stdout: line 1 is the PR title, the rest a Markdown body. docker-bake.hcl is unchanged if there is nothing to do.
# Any fetch or parse error exits non-zero ("new-versions: ..." on stderr) without touching the file.
#
# Self-test (tests/new-versions/): BAKE_FILE, PHP_FEED / NODE_FEED (local JSON files), TODAY (YYYY-MM-DD) and
# REGISTRY_FIXTURE (file with "image:tag digest" lines) replace the repo file, endoflife.date, the clock and Docker Hub.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
bake="${BAKE_FILE:-$here/../docker-bake.hcl}"
today="${TODAY:-$(date -u +%F)}"
soon=$(date -u -d "$today + 90 days" +%F)

die() { echo "new-versions: $*" >&2; exit 1; }
date_re='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
[[ "$today" =~ $date_re ]] || die "TODAY is not a date: $today"

feed() {
  local file="$1" url="$2"
  if [ -n "$file" ]; then cat "$file"; else curl -fsS --retry 3 "$url"; fi
}

# 0 = digest printed, 2 = tag not on Docker Hub, anything else = error (same contract as registry-digest.sh)
lookup() {
  if [ -n "${REGISTRY_FIXTURE:-}" ]; then
    awk -v r="$1" '$1 == r {print $2; f=1} END {exit f ? 0 : 2}' "$REGISTRY_FIXTURE"
  else
    "$here/registry-digest.sh" "$1"
  fi
}

# Same row format as renovate-guard.sh and Renovate's regex manager
row='^([[:space:]]*)\{ line = "([0-9]+(\.[0-9]+)?)", image = "(php|node)", tag = "([0-9]+\.[0-9]+\.[0-9]+)(-[a-z0-9.-]+)", digest = "(sha256:[a-f0-9]{64})" \},[[:space:]]*$'
new_bake=$(cat "$bake")
title_parts=() added=() removed=() eol_soon=() skipped=() kept=()

# Entries ("<stack> <line>") of a list variable in docker-bake.hcl, written one entry per line:
#   variable "EOL_LINES" {
#     default = [
#       "php 8.1",
#     ]
#   }
list_re='^[[:space:]]*"(php|node) ([0-9]+(\.[0-9]+)?)",[[:space:]]*$'
list_entries() {
  local body l
  body=$(awk -v h="variable \"$1\" {" '$0 == h {s = 1; next}
    s == 1 { if ($0 ~ /^[[:space:]]*default = \[[[:space:]]*$/) { s = 2; next } else exit }
    s == 2 && /^[[:space:]]*\][[:space:]]*$/ { s = 3; exit }
    s == 2 { print }
    END { exit s == 3 ? 0 : 1 }' <<< "$new_bake") || die "variable $1 is missing or not a one-entry-per-line list"
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    [[ "$l" =~ $list_re ]] || die "$1 entry is not '\"<php|node> <line>\",': $l"
    echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
  done <<< "$body"
}
keep_lines=$(list_entries KEEP_LINES)
eol_lines=$(list_entries EOL_LINES)
# LISTS_ONLY=1 only validates both lists: pr.yml runs it on the real file, so a malformed KEEP_LINES edit fails the PR
[ -z "${LISTS_ONLY:-}" ] || exit 0

stacks="${STACK:-php node}"
[[ "$stacks" =~ ^(php|node|php\ node)$ ]] || die "STACK must be php or node"
for stack in $stacks; do
  case "$stack" in
    php) name=PHP line_re='^[0-9]+\.[0-9]+$' url=https://endoflife.date/api/php.json file="${PHP_FEED:-}" ;;
    node) name=Node line_re='^[0-9]+$' url=https://endoflife.date/api/nodejs.json file="${NODE_FEED:-}" ;;
  esac

  # Existing rows of this stack: contiguous, one variant
  mapfile -t rows < <(grep -E "image = \"$stack\"" <<< "$new_bake" || true)
  [ "${#rows[@]}" -gt 0 ] || die "no $stack rows in $bake"
  indent="" suffix="" lines=()
  for r in "${rows[@]}"; do
    [[ "$r" =~ $row ]] || die "not a version row: $r"
    indent="${BASH_REMATCH[1]}"
    [ -z "$suffix" ] || [ "$suffix" = "${BASH_REMATCH[6]}" ] || die "$stack rows use different variants"
    suffix="${BASH_REMATCH[6]}"
    lines+=("${BASH_REMATCH[2]}")
  done
  first=$(grep -nE "image = \"$stack\"" <<< "$new_bake" | head -n1 | cut -d: -f1)
  last=$(grep -nE "image = \"$stack\"" <<< "$new_bake" | tail -n1 | cut -d: -f1)
  [ $((last - first + 1)) -eq "${#rows[@]}" ] || die "$stack rows are not contiguous"

  json=$(feed "$file" "$url") || die "could not fetch $url"
  tsv=$(jq -er 'if type == "array" and length > 0 then .[] else error("not a list of cycles") end
    | [.cycle, .releaseDate, (.eol | tostring), (.latest // "" | tostring), (.lts // false | tostring)] | @tsv' <<< "$json") \
    || die "could not parse the $stack feed"

  keep=("${rows[@]}")
  while IFS=$'\t' read -r cycle released eol latest lts; do
    # Fields are validated only for rows in the bake file and lines that could be added, so a malformed
    # entry of an ancient line (e.g. node 0.8) can't stop the run
    in_bake=false; [[ " ${lines[*]} " == *" $cycle "* ]] && in_bake=true
    [ "$in_bake" = true ] || [[ "$cycle" =~ $line_re ]] || continue
    past=false
    if [ "$eol" = true ] || { [[ "$eol" =~ $date_re ]] && [[ "$eol" < "$today" ]]; }; then
      past=true
    else
      [[ "$eol" =~ $date_re || "$eol" == false ]] || die "$stack $cycle: eol is '$eol'"
    fi

    if [ "$in_bake" = true ]; then
      if [ "$past" = true ] && grep -qxF "$stack $cycle" <<< "$keep_lines"; then
        kept+=("- $name $cycle: past end of life since $eol, still built because it is in KEEP_LINES.")
      elif [ "$past" = true ]; then
        mapfile -t keep < <(printf '%s\n' "${keep[@]}" | grep -vF "line = \"$cycle\"," || true)
        removed+=("$name $cycle")
        title_parts+=("$stack|drop $name $cycle (EOL)")
      elif [ "$eol" != false ] && [[ "$eol" < "$soon" ]]; then
        eol_soon+=("- $name $cycle reaches end of life on $eol. After that, this workflow removes its row unless it is in KEEP_LINES.")
      fi
      continue
    fi

    # Missing line: not EOL, released, Node also LTS
    [ "$past" = false ] || continue
    [[ "$released" =~ $date_re ]] || die "$stack $cycle: releaseDate is '$released'"
    [[ ! "$released" > "$today" ]] || continue
    if [ "$stack" = node ]; then
      [[ "$lts" =~ $date_re || "$lts" == true || "$lts" == false ]] || die "node $cycle: lts is '$lts'"
      [[ "$lts" == true || ( "$lts" =~ $date_re && ! "$lts" > "$today" ) ]] || continue
    fi
    [[ "$latest" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$latest" == "$cycle".* ]] || die "$stack $cycle: latest is '$latest'"

    tag="$latest$suffix" rc=0
    digest=$(lookup "$stack:$tag") || rc=$?
    case "$rc" in
      0) [[ "$digest" =~ ^sha256:[a-f0-9]{64}$ ]] || die "bad digest for $stack:$tag: $digest" ;;
      2) skipped+=("- $name $cycle: \`$stack:$tag\` is not on Docker Hub yet, retried next run."); continue ;;
      *) die "could not look up $stack:$tag on Docker Hub" ;;
    esac
    keep+=("$indent{ line = \"$cycle\", image = \"$stack\", tag = \"$tag\", digest = \"$digest\" },")
    added+=("- $name $cycle: \`$stack:$tag@$digest\`")
    title_parts+=("$stack|add $name $cycle")
  done <<< "$tsv"

  [ "${#keep[@]}" -gt 0 ] || die "every $stack line would be removed"
  # Rows sorted by line (the value between the first pair of quotes)
  block=$(printf '%s\n' "${keep[@]}" | sort -t'"' -k2,2V)
  new_bake=$(head -n $((first - 1)) <<< "$new_bake"; echo "$block"; tail -n +$((last + 1)) <<< "$new_bake")
done

# Removed lines are recorded in EOL_LINES (appended before the list's closing bracket)
# A line already listed (its row was re-added by hand) is not listed twice
entries=""
for r in "${removed[@]}"; do
  r=$(tr '[:upper:]' '[:lower:]' <<< "$r")
  grep -qxF "$r" <<< "$eol_lines" || entries+="    \"$r\","$'\n'
done
if [ -n "$entries" ]; then
  entries=${entries%$'\n'}
  new_bake=$(awk -v h='variable "EOL_LINES" {' -v e="$entries" '$0 == h {s = 1}
    s == 1 && /^[[:space:]]*\][[:space:]]*$/ {print e; s = 0} {print}' <<< "$new_bake")
fi

# Write only on a change, so a no-op leaves no diff (not even whitespace)
[ "$new_bake" = "$(cat "$bake")" ] || printf '%s\n' "$new_bake" > "$bake"

if [ "${#title_parts[@]}" -eq 0 ]; then
  echo "No new or end-of-life lines"
else
  scopes=$(printf '%s\n' "${title_parts[@]}" | cut -d'|' -f1 | sort -u)
  scope=""; [ "$(wc -l <<< "$scopes")" -eq 1 ] && scope="($scopes)"
  echo "feat$scope: $(printf '%s\n' "${title_parts[@]}" | cut -d'|' -f2 | paste -sd, | sed 's/,/, /g')"
fi
echo
echo "Opened by \`.github/workflows/new-versions.yml\` (\`scripts/new-versions.sh\`, data from endoflife.date). Needs a review."
[ "${#added[@]}" -eq 0 ] || printf '\n### New lines\n\n%s\n' "$(printf '%s\n' "${added[@]}")"
[ "${#removed[@]}" -eq 0 ] || printf '\n### Past end of life: row removed\n\nNo longer rebuilt; the published tags stay as they are. Recorded in EOL_LINES; to keep building a line, add it to KEEP_LINES instead.\n\n%s\n' \
  "$(printf -- '- %s\n' "${removed[@]}")"
[ "${#kept[@]}" -eq 0 ] || printf '\n### Kept past end of life\n\n%s\n' "$(printf '%s\n' "${kept[@]}")"
[ "${#eol_soon[@]}" -eq 0 ] || printf '\n### End of life in less than 90 days\n\n%s\n' "$(printf '%s\n' "${eol_soon[@]}")"
[ "${#skipped[@]}" -eq 0 ] || printf '\n### Skipped\n\n%s\n' "$(printf '%s\n' "${skipped[@]}")"
[ "${#added[@]}" -eq 0 ] || printf '\nBefore merging: check the boilerplates and any line-specific code (e.g. in `images/*/Dockerfile`) for new lines.\n'
