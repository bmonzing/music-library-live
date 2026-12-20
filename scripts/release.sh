#!/bin/bash
# Publishes the page in page/index.html as a signed update. Installed apps pick it
# up at their next launch (or within 6 hours) with no reinstall.
#
#   scripts/release.sh "What changed"          page update only
#   scripts/release.sh "What changed" --app    also attach a freshly built app zip,
#                                              for new installs or app-shell changes
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/common.sh

NOTES="${1:-}"; [ -n "$NOTES" ] || die 'Say what changed: scripts/release.sh "Added a Created column"'
WITH_APP="${2:-}"
command -v gh >/dev/null || die "Needs the GitHub CLI (brew install gh; gh auth login)."
[ -z "$(git status --porcelain -- page app tools scripts)" ] || die "Commit your changes first (git status shows uncommitted work)."
[ -s app/public-key.txt ] || die "No app/public-key.txt. Run scripts/setup-signing.sh first."

# Next version: one above the newest release, never below page/VERSION.
LATEST=$(gh release list --limit 100 --json tagName -q '.[].tagName' | sed -n 's/^page-v\([0-9][0-9]*\)$/\1/p' | sort -n | tail -1)
V=$(tr -d '[:space:]' < page/VERSION)
if [ -n "$LATEST" ] && [ "$V" -le "$LATEST" ]; then
  V=$((LATEST + 1))
  echo "$V" > page/VERSION
  git add page/VERSION
  git commit -q -m "Page version $V"
fi
MIN_SHELL=$(tr -d '[:space:]' < page/MIN_SHELL)

SIGN=$(sign_tool)
strip_page page/index.html > build/page.html
"$SIGN" sign build/page.html "$V" "$MIN_SHELL" build/page.json
"$SIGN" verify build/page.json "$(tr -d '[:space:]' < app/public-key.txt)"

ASSETS=(build/page.json)
if [ "$WITH_APP" = "--app" ]; then
  scripts/build-app.sh
  ASSETS+=("dist/Music Library Live.zip")
fi

git push -q origin HEAD
gh release create "page-v$V" "${ASSETS[@]}" --title "Page version $V" --notes "$NOTES" --latest
echo "Released page version $V. Installed apps will update at their next launch."
