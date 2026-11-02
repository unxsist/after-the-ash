#!/usr/bin/env bash
# Rebuilds the Bloom village kit from source: textures (art/inbox/village_tex ->
# game/assets/textures/village), Blender models (game/assets/models/village/*.glb + kit.json), then a
# Godot import. Usage: art/blender/village/build.sh [--no-textures]
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [[ "${1:-}" != "--no-textures" ]]; then
	uv run -q art/tools/village_textures.py
fi
for s in huts props growth; do
	blender -b --python "art/blender/village/$s.py" 2>&1 | grep -E "^[a-z_]+: [0-9]+ tris" || true
done
(cd game && godot --headless --import >/dev/null 2>&1)
echo "done"
