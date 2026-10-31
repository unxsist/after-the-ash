#!/usr/bin/env bash
# Build Linux, Windows and macOS exports and publish them as a GitHub pre-release.
#
#   tools/release.sh [docs/progress/<report>.md]
#
# - Tag: build-YYYY-MM-DD-<short sha> on the current HEAD (must be pushed already).
# - Notes: the first section of the given progress report (default: the newest one in
#   docs/progress/README.md), plus how to run each build.
# - Needs Godot 4.7.2 export templates in ~/.local/share/godot/export_templates/4.7.2.stable
#   (linux_release.x86_64, windows_release_x86_64.exe, macos.zip) and the gh CLI.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
REPO="unxsist/after-the-ash"

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
	echo "Working tree has uncommitted changes; commit and push first." >&2
	exit 1
fi
git fetch -q origin main
if [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]; then
	echo "HEAD is not origin/main; push first." >&2
	exit 1
fi

SHA="$(git rev-parse --short HEAD)"
DATE="$(date +%Y-%m-%d)"
TAG="build-$DATE-$SHA"
REPORT="${1:-}"
if [ -z "$REPORT" ]; then
	REPORT="docs/progress/$(grep -oE '\]\([0-9]{4}-[0-9]{2}-[0-9]{2}-[^)]+\.md\)' docs/progress/README.md | head -1 | tr -d '()]')"
fi
TITLE="$(head -1 "$REPORT" | sed 's/^# //')"

OUT="$ROOT/build"
rm -rf "$OUT" && mkdir -p "$OUT"/{linux,windows,macos,dist}
cd game
godot --headless --import >/dev/null 2>&1 || true
godot --headless --export-release "Linux" "$OUT/linux/AfterTheAsh.x86_64" >/dev/null 2>&1
godot --headless --export-release "Windows" "$OUT/windows/AfterTheAsh.exe" >/dev/null 2>&1
godot --headless --export-release "macOS" "$OUT/macos/AfterTheAsh.zip" >/dev/null 2>&1
cd "$OUT"
for f in linux/AfterTheAsh.x86_64 windows/AfterTheAsh.exe macos/AfterTheAsh.zip; do
	[ -s "$f" ] || { echo "export failed: $f" >&2; exit 1; }
done
(cd linux && zip -q -9 "$OUT/dist/AfterTheAsh-linux-x86_64.zip" AfterTheAsh.x86_64)
(cd windows && zip -q -9 "$OUT/dist/AfterTheAsh-windows-x86_64.zip" AfterTheAsh.exe)
cp macos/AfterTheAsh.zip "$OUT/dist/AfterTheAsh-macos-universal.zip"
cd "$ROOT"

NOTES="$OUT/notes.md"
{
	echo "**$TITLE**: full report with screenshots: [${REPORT#docs/progress/}](https://github.com/$REPO/blob/main/$REPORT)"
	echo
	# The report's intro, up to the first section heading.
	# Images and their italic captions (which can span lines) are left out.
	awk 'NR>1 && /^## /{exit} NR>1 && /^!\[/{next} NR>1 && /^\*[^*]/{cap=1} NR>1 && !cap{print} cap && /\*$/{cap=0}' "$REPORT" | cat -s
	echo
	echo "## Run it"
	echo
	echo "| Platform | Download | How to start |"
	echo "|---|---|---|"
	echo "| Linux | AfterTheAsh-linux-x86_64.zip | Unzip, \`chmod +x AfterTheAsh.x86_64\`, run it |"
	echo "| Windows | AfterTheAsh-windows-x86_64.zip | Unzip, run AfterTheAsh.exe (SmartScreen: More info, Run anyway) |"
	echo "| macOS | AfterTheAsh-macos-universal.zip | Unzip, right-click After the Ash.app > Open (unsigned build) |"
	echo
	echo "Development build of commit \`$SHA\`. Settings and saves live in the Godot user folder for \"After the Ash\"."
} > "$NOTES"

gh release create "$TAG" -R "$REPO" --target "$(git rev-parse HEAD)" --prerelease \
	--title "$TITLE ($DATE)" --notes-file "$NOTES" \
	"$OUT/dist/AfterTheAsh-linux-x86_64.zip" "$OUT/dist/AfterTheAsh-windows-x86_64.zip" "$OUT/dist/AfterTheAsh-macos-universal.zip"
echo "released $TAG"
