#!/usr/bin/env bash
# Gallery shots for the vegetation set (light: no planet), printing time and peak memory.
#   art/tools/veg_gallery.sh OUT.png [gallery args...]   e.g. -- --gallery=trees --focus=bloom_willow
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
OUT=$(realpath -m "$1"); shift
export XDG_DATA_HOME=${XDG_DATA_HOME:-/tmp/xdg-veg2}
cd "$ROOT/game"
t=$(date +%s)
timeout 900 godot --rendering-driver vulkan res://scenes/gallery.tscn -- --fast --shot="$OUT" \
	--shot-size=${SIZE:-960x540} --shot-frames=${FRAMES:-8} "$@" > /tmp/veg2-gallery.log 2>&1 &
pid=$!
peak=0
while kill -0 $pid 2>/dev/null; do
	c=$(pgrep -P $pid | head -1)
	m=$(grep VmHWM /proc/${c:-$pid}/status 2>/dev/null | awk '{print $2}')
	[ -n "$m" ] && peak=$m
	sleep 1
done
wait $pid 2>/dev/null
grep -iE "SCRIPT ERROR|^ERROR" /tmp/veg2-gallery.log | head -5
echo "$(basename "$OUT"): $(( $(date +%s) - t ))s, peak $(( peak / 1024 )) MB"
