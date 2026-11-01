#!/usr/bin/env bash
# Villager lineup renders (tribe_test --lineup: a patch of a 400 m planet, no world generation). Light
# (about 1 GB, half a minute each), so they run outside the heavy lock in a memory-capped scope.
# Each argument is NAME:ARGS with ARGS separated by spaces, e.g.
#   art/tools/villager_lineup.sh "row_day:--clip=idle --copies=1 --time=day --phase=0.3 --still"
# Writes art/work/villagers/lineup_NAME.png (1280x720 unless --shot-size is given in ARGS).
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export XDG_DATA_HOME=/tmp/xdg-villagers2
cd "$ROOT/game" || exit 1
for j in "$@"; do
	name="${j%%:*}"
	IFS=' ' read -r -a extra <<< "${j#*:}"
	start=$(date +%s)
	systemd-run --user --scope -q -p MemoryMax=1500M -p MemorySwapMax=200M timeout 600 \
		godot --rendering-driver vulkan res://scenes/dev/tribe_test.tscn -- --lineup --shot-size=1280x720 \
		--shot-frames=12 "${extra[@]}" --shot="$ROOT/art/work/villagers/lineup_${name}.png" \
		> "/tmp/xdg-villagers2/lineup_${name}.log" 2>&1
	ok=$(grep -c "Saved screenshot" "/tmp/xdg-villagers2/lineup_${name}.log")
	echo "[lineup] $name: saved=$ok in $(( $(date +%s) - start )) s"
done
