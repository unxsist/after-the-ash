#!/usr/bin/env bash
# Rebuilds the Bloom village kit from source: textures (art/inbox/village_tex ->
# game/assets/textures/village), Blender models (game/assets/models/village/*.glb + kit.json), then a
# Godot import. Usage: art/blender/village/build.sh [--no-textures]
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [[ "${1:-}" != "--no-textures" ]]; then
	uv run -q art/tools/village_textures.py
	# premium buildings: the hut kit's textures (art/inbox/buildings_*)
	blender -b --factory-startup --python-exit-code 1 --python art/tools/hut_textures.py -- panels turf trim cards straw curtain >/dev/null
fi
# (The premium props are not rebuilt here: they bake for minutes on a GPU. See pa_pottery.py, pa_carved.py, pa_totem.py, pa_wood.py and pa_gate_totems.py.)
for s in huts props growth; do
	blender -b --python "art/blender/village/$s.py" 2>&1 | grep -E "^[a-z_]+: [0-9]+ tris" || true
done
(cd game && godot --headless --import >/dev/null 2>&1)
echo "done"
