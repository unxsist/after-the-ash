#!/usr/bin/env bash
# Player-camera shots for the vegetation part (before/after comparisons), one heavy job each.
#   art/tools/veg_shots.sh GAME_DIR OUT_DIR PREFIX [view ...]
# Views: low mid village-far autumn high orbit (default: all). PNGs go to OUT_DIR/PREFIX_<view>.png.
set -uo pipefail
GAME=$(realpath "$1"); OUT=$(realpath -m "$2"); PREFIX=$3; shift 3
VIEWS=("$@"); [ ${#VIEWS[@]} -eq 0 ] && VIEWS=(low mid village-far autumn high orbit)
HEAVY=tools/heavy.sh
mkdir -p "$OUT"
export XDG_DATA_HOME=${XDG_DATA_HOME:-/tmp/xdg-veg2}
for v in "${VIEWS[@]}"; do
	case $v in
		autumn) args=(--view=village-far --hour=10 --season=0.6) ;;
		low-autumn) args=(--view=low --hour=10 --season=0.6) ;;
		*) args=(--view=$v --hour=10) ;;
	esac
	t=$(date +%s)
	(cd "$GAME" && $HEAVY timeout 2400 godot --rendering-driver vulkan -- "${args[@]}" \
		--shot="$OUT/${PREFIX}_$v.png" --shot-size=1280x720 ${SHOT_EXTRA:-} > "$OUT/${PREFIX}_$v.log" 2>&1)
	echo "$v: $(( $(date +%s) - t ))s $(grep -h 'scatter:' "$OUT/${PREFIX}_$v.log" | tail -1)"
done
