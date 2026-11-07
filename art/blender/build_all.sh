#!/usr/bin/env bash
# Rebuilds the whole vegetation / crystal / rock set from source:
#   textures (art/inbox -> game/assets/textures/vegetation), Blender models (glb + baked rock maps),
#   Godot materials / scenes / catalog.json, then a Godot import.
# Usage: art/blender/build_all.sh        (from anywhere; takes ~3 minutes plus the import; the sculpted
# rocks peak at ~0.6 GB, below tools/heavy.sh's threshold)
set -euo pipefail
cd "$(dirname "$0")/../.."
uv run -q art/tools/veg_process.py
for s in bloom_trees bloom_small ash_set rocks rocks_sdf; do
	blender -b --python "art/blender/$s.py" 2>&1 | grep -E "^(bloom|ash|rock)_[a-z_]+: [0-9a-z]" || true
done
# premium stone: the chiseled rocks (about 4 minutes; art/blender/sites/site_stone_chisel.py builds the standing stone the same way)
blender -b --python-exit-code 1 --python art/blender/rocks_premium.py -- --stage=full --ship --nosheet 2>&1 | grep -E "^rock_[a-z_]+: [0-9a-z]" || true
python3 art/tools/veg_godot.py
(cd game && godot --headless --import >/dev/null 2>&1)
# import settings (no LODs for cards, VRAM compression) are written into the .import files on the
# first pass; a second pass applies them to newly added files
python3 art/tools/veg_godot.py
(cd game && godot --headless --import >/dev/null 2>&1)
echo "done"
