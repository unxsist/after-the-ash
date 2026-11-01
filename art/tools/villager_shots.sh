#!/usr/bin/env bash
# Player-camera screenshots for the villager part: one main.tscn run per view, all under one
# machine-wide heavy lock (tools/heavy.sh), each with its own timeout.
#
#   [GAME_DIR=path/to/game] art/tools/villager_shots.sh PREFIX [VIEW...]
#     VIEW = name:main.tscn args separated by commas, e.g. plaza_dusk:--view=plaza,--hour=18.9
#   default views: plaza_dusk, village_day, plaza_day (the three the part is judged by)
#
# Writes build/villagers2/PREFIX_<name>.png (1280x720).
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PREFIX="$1"
shift
VIEWS=("$@")
if [ ${#VIEWS[@]} -eq 0 ]; then
	VIEWS=("plaza_dusk:--view=plaza,--hour=18.9" "village_day:--view=village,--hour=10" "plaza_day:--view=plaza,--hour=10")
fi
OUT="$ROOT/build/villagers2"
GAME_DIR="${GAME_DIR:-$ROOT/game}"
mkdir -p "$OUT"
export XDG_DATA_HOME=/tmp/xdg-villagers2
run_all() {
	cd "$GAME_DIR" || exit 1
	for v in "${VIEWS[@]}"; do
		name="${v%%:*}"
		IFS=',' read -r -a extra <<< "${v#*:}"
		echo "[villager_shots] $PREFIX $name: ${extra[*]}"
		start=$(date +%s)
		timeout 2400 godot --rendering-driver vulkan --fixed-fps 4 -- "${extra[@]}" \
			--shot="$OUT/${PREFIX}_${name}.png" --shot-size=1280x720 --mute > "/tmp/xdg-villagers2/shot_${PREFIX}_${name}.log" 2>&1
		code=$?
		echo "[villager_shots] $name done in $(( $(date +%s) - start )) s (exit $code)"
	done
}
export -f run_all
export ROOT PREFIX OUT GAME_DIR
VIEWS_STR="$(printf '%q ' "${VIEWS[@]}")"
tools/heavy.sh bash -c "VIEWS=($VIEWS_STR); $(declare -f run_all); run_all"
