#!/usr/bin/env bash
# Player-camera shots for the vegetation part (before/after comparisons): one heavy job that
# builds the planet once and saves every view (gallery.gd's --gallery=views driver over main.tscn).
#   art/tools/veg_shots.sh GAME_DIR OUT_DIR PREFIX [view ...]
# Views: low mid village-far autumn high orbit village (default: low mid village-far autumn high).
# PNGs go to OUT_DIR/PREFIX_<view>.png. GAME_DIR needs this copy's src/dev/gallery.gd.
# Before and after in one lock acquisition:
#   tools/heavy.sh env VEG_SHOTS_LOCKED=1 bash -c 'art/tools/veg_shots.sh A out before; art/tools/veg_shots.sh B out after'
set -uo pipefail
GAME=$(realpath "$1"); OUT=$(realpath -m "$2"); PREFIX=$3; shift 3
VIEWS="$*"; [ -z "$VIEWS" ] && VIEWS="low mid village-far autumn high"
HEAVY=tools/heavy.sh
# Already inside the lock (several passes in one heavy job): VEG_SHOTS_LOCKED=1
[ "${VEG_SHOTS_LOCKED:-0}" = 1 ] && HEAVY=""
mkdir -p "$OUT"
export XDG_DATA_HOME=${XDG_DATA_HOME:-/tmp/xdg-veg2}
t=$(date +%s)
first=${VIEWS%% *}; first=${first%-autumn}; [ "$first" = autumn ] && first=village-far
(cd "$GAME" && $HEAVY timeout 3600 godot --rendering-driver vulkan res://scenes/gallery.tscn -- \
	--gallery=views --views="${VIEWS// /,}" --views-out="$OUT" --views-prefix="$PREFIX" \
	--view="$first" --hour=10 --timescale=0 --shot=/tmp/veg2-unused.png --shot-frames=1000000 \
	--shot-size=1280x720 ${SHOT_EXTRA:-} > "$OUT/${PREFIX}_views.log" 2>&1)
echo "$PREFIX: $(( $(date +%s) - t ))s; $(grep -h 'scatter:' "$OUT/${PREFIX}_views.log" | tail -1)"
grep -hE "Saved view|SCRIPT ERROR" "$OUT/${PREFIX}_views.log"
