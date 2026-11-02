#!/usr/bin/env bash
# Build Linux, Windows and macOS exports and publish them as a GitHub pre-release.
#
#   tools/release.sh [docs/progress/<report>.md]
#
# - Tag: build-YYYY-MM-DD-<short sha> on the current HEAD (must be pushed already).
# - Notes: the first section of the given progress report (default: the newest one in
#   docs/progress/README.md), plus how to run each build.
# - Needs Godot 4.7.2 export templates in ~/.local/share/godot/export_templates/4.7.2.stable
#   (linux_release.x86_64, windows_release_x86_64.exe, macos.zip), the gh CLI and rcodesign
#   (apple-codesign, ~/.local/bin/rcodesign).
# - macOS: Godot's built-in signer truncated the executable once the project grew (Nov 2026), so the
#   preset exports unsigned and this script ad-hoc signs the bundle with rcodesign, then checks that the
#   universal binary is complete before anything is published.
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

# Only build/release is ours.
OUT="$ROOT/build/release"
rm -rf "$OUT" && mkdir -p "$OUT"/{linux,windows,macos,dist}
cd game
godot --headless --import >/dev/null 2>&1 || true
godot --headless --export-release "Linux" "$OUT/linux/AfterTheAsh.x86_64" >/dev/null 2>&1
godot --headless --export-release "Windows" "$OUT/windows/AfterTheAsh.exe" >/dev/null 2>&1
godot --headless --export-pack "macOS" "$OUT/macos/game.pck" >/dev/null 2>&1
cd "$OUT"
for f in linux/AfterTheAsh.x86_64 windows/AfterTheAsh.exe macos/game.pck; do
	[ -s "$f" ] || { echo "export failed: $f" >&2; exit 1; }
done
(cd linux && zip -q -9 "$OUT/dist/AfterTheAsh-linux-x86_64.zip" AfterTheAsh.x86_64)
(cd windows && zip -q -9 "$OUT/dist/AfterTheAsh-windows-x86_64.zip" AfterTheAsh.exe)
# Sign the macOS bundle (ad-hoc) and re-zip it, keeping the executable bit.
# The macOS bundle is assembled here, not by Godot: its macOS exporter stages the bundle somewhere that
# runs out of space once the pack passes ~350 MB (ERR_FILE_CANT_WRITE). Template binary + the bundle
# metadata in tools/macos/ (Info.plist, PkgInfo, icon, privacy manifest) + the exported pack.
rm -rf macos/app && mkdir -p "macos/app/After the Ash.app/Contents/MacOS" "macos/app/After the Ash.app/Contents/Resources"
APP="macos/app/After the Ash.app"
unzip -p "$HOME/.local/share/godot/export_templates/4.7.2.stable/macos.zip" \
	"macos_template.app/Contents/MacOS/godot_macos_release.universal" > "$APP/Contents/MacOS/After the Ash"
chmod +x "$APP/Contents/MacOS/After the Ash"
cp "$ROOT/tools/macos/Info.plist" "$ROOT/tools/macos/PkgInfo" "$APP/Contents/"
cp "$ROOT/tools/macos/icon.icns" "$ROOT/tools/macos/PrivacyInfo.xcprivacy" "$APP/Contents/Resources/"
mv macos/game.pck "$APP/Contents/Resources/After the Ash.pck"
python3 - "$APP/Contents/MacOS/After the Ash" <<'PY'
import os, struct, sys
path = sys.argv[1]
size = os.path.getsize(path)
head = open(path, "rb").read(4096)
assert struct.unpack(">I", head[:4])[0] == 0xcafebabe, "not a universal binary"
n = struct.unpack(">I", head[4:8])[0]
end = max(off + sz for _, _, off, sz, _ in (struct.unpack(">IIIII", head[8 + i * 20:28 + i * 20]) for i in range(n)))
assert size >= end, f"macOS executable is truncated: {size} bytes, slices need {end}"
print(f"macOS executable complete: {size} bytes, {n} architectures")
PY
rcodesign sign "$APP" >/dev/null
rcodesign print-signature-info "$APP/Contents/MacOS/After the Ash" | grep -q "ADHOC" || { echo "macOS signing failed" >&2; exit 1; }
(cd macos/app && zip -qry "$OUT/dist/AfterTheAsh-macos-universal.zip" "After the Ash.app")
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
	echo '| macOS | AfterTheAsh-macos-universal.zip | Unzip, right-click After the Ash.app > Open. If macOS says it is damaged, run `xattr -cr "After the Ash.app"` in Terminal and open it again |'
	echo
	echo "Development build of commit \`$SHA\`. Settings and saves live in the Godot user folder for \"After the Ash\"."
} > "$NOTES"

gh release create "$TAG" -R "$REPO" --target "$(git rev-parse HEAD)" --prerelease \
	--title "$TITLE ($DATE)" --notes-file "$NOTES" \
	"$OUT/dist/AfterTheAsh-linux-x86_64.zip" "$OUT/dist/AfterTheAsh-windows-x86_64.zip" "$OUT/dist/AfterTheAsh-macos-universal.zip"
echo "released $TAG"
