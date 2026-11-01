#!/usr/bin/env bash
# Run a heavy job (a Godot render of the planet, a big Blender bake) under a machine-wide lock, so only
# one runs at a time. Two planet renders at once (4-5 GB each) plus Blender can use up a small machine's memory.
#
#   tools/heavy.sh godot --rendering-driver vulkan -- --shot=...
#   tools/heavy.sh blender -b --python art/blender/...
#
# Waits for the lock (prints once while waiting). Light jobs (--headless --import, --check-only) don't need it.
LOCK=/tmp/after-the-ash.heavy.lock
exec 9>"$LOCK"
if ! flock -n 9; then
	echo "[heavy] waiting for another heavy job to finish..." >&2
	flock 9
fi
"$@"
