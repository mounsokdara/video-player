#!/usr/bin/env bash
# Adds the asset list to pubspec.yaml for a build. The list is never committed.
#   bash scripts/gen-assets.sh                             add it (CI, throwaway checkout)
#   bash scripts/gen-assets.sh flutter build apk <flags>   add it, build, then restore pubspec.yaml
set -euo pipefail

cd "$(dirname "$0")/.."
pubspec="pubspec.yaml"
anchor='^  uses-material-design:'

grep -q "$anchor" "$pubspec" || { echo "gen-assets: 'uses-material-design' not found in $pubspec" >&2; exit 1; }
if grep -q '^  assets:' "$pubspec" && ! grep -q '# BEGIN auto-assets' "$pubspec"; then
  echo "gen-assets: $pubspec already has a hand-written assets: list, remove it" >&2; exit 1
fi

backup="$(mktemp)"
block="$(mktemp)"
cp "$pubspec" "$backup"
if [ "$#" -gt 0 ]; then
  trap 'cp "$backup" "$pubspec"; rm -f "$backup" "$block"' EXIT
else
  trap 'rm -f "$backup" "$block"' EXIT
fi

{
  echo "  # BEGIN auto-assets"
  echo "  assets:"
  find assets -type f ! -path '*/.*' | sed 's#/[^/]*$#/#' | LC_ALL=C sort -u | sed 's/^/    - /'
  if [ -f LICENSE.md ]; then echo "    - LICENSE.md"; fi
  echo "  # END auto-assets"
} > "$block"

# drop an earlier generated block, then insert the fresh one
sed -e '/# BEGIN auto-assets/,/# END auto-assets/d' "$backup" | sed -e "/$anchor/r $block" > "$pubspec"
echo "gen-assets: added to $pubspec for this build:"
cat "$block"

if [ "$#" -gt 0 ]; then "$@"; fi
