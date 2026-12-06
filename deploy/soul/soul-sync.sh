#!/usr/bin/env bash
# soul-sync — keep the fleet-wide base prompt identical in every profile's SOUL.md.
#
# The base text lives in fleet-base.md next to this script. It is written as a
# managed block at the top of each SOUL.md, between two markers. Everything after
# the end marker is that bot's own role/personality and is never touched.
#
# Idempotent: safe to run on every engine start, and after a bot is created.
# Usage:  soul-sync.sh [--check]     (--check reports drift, changes nothing)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE="${SOUL_BASE_FILE:-$HERE/fleet-base.md}"
HOME_DIR="${HERMES_HOME:-/root/.hermes}"
START_MARK='<!-- fleet-base:start — managed by soul-sync, edits here are overwritten -->'
END_MARK='<!-- fleet-base:end -->'
CHECK=0
[ "${1:-}" = "--check" ] && CHECK=1

[ -f "$BASE" ] || { echo "soul-sync: missing $BASE" >&2; exit 1; }

block="$(printf '%s\n' "$START_MARK"; cat "$BASE"; printf '%s\n' "$END_MARK")"

targets=()
[ -f "$HOME_DIR/SOUL.md" ] && targets+=("$HOME_DIR/SOUL.md")
for d in "$HOME_DIR"/profiles/*/; do
  [ -d "$d" ] || continue
  targets+=("${d}SOUL.md")
done

changed=0; drift=0
for f in "${targets[@]}"; do
  cur=""
  [ -f "$f" ] && cur="$(cat "$f")"
  if printf '%s' "$cur" | grep -qF "$START_MARK"; then
    # replace the managed block in place, keep everything after the end marker
    new="$(printf '%s\n' "$cur" | awk -v s="$START_MARK" -v e="$END_MARK" -v b="$block" '
      $0==s {print b; inside=1; next}
      $0==e && inside {inside=0; next}
      inside {next}
      {print}')"
  else
    # no block yet: put it on top, preserving the rest
    if [ -n "$cur" ]; then new="$block"$'\n\n'"$cur"; else new="$block"; fi
  fi

  if [ "$new" = "$cur" ]; then continue; fi
  if [ "$CHECK" = "1" ]; then echo "drift: $f"; drift=$((drift+1)); continue; fi
  printf '%s\n' "$new" > "$f"
  changed=$((changed+1))
done

if [ "$CHECK" = "1" ]; then
  echo "soul-sync: $drift file(s) out of date (nothing changed)"
  exit 0
fi
echo "soul-sync: base prompt synced into $changed file(s) of ${#targets[@]}"
