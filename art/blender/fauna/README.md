# art/blender/fauna

Build everything (from the repo root, about 1-2 minutes each, any order; each writes its own bone columns):

```powershell
$blender = "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe"
& $blender -b --factory-startup --python-exit-code 1 --python art\blender\fauna\deer.py -- --variant=doe --voxel=0.005
& $blender -b --factory-startup --python-exit-code 1 --python art\blender\fauna\deer.py -- --variant=stag --voxel=0.005
& $blender -b --factory-startup --python-exit-code 1 --python art\blender\fauna\deer.py -- --variant=fawn --voxel=0.005
```

Then `godot_console --headless --import` in `game\`. Add `--out=build/fauna/x` for a test build: everything then stays under that folder and `game/assets` isn't touched. `--no-sheet` skips the critique sheet. `--views=DIR` also renders the flat under-drawings the paint-overs start from. Wave 2 flags: `--no-eyes`, `--old-nose`, `--old-rump`, `--post-neck=G` (the doe's default 0.88).

Birds: `& $blender -b --factory-startup --python-exit-code 1 --python art\blender\fauna\bird.py`. Butterflies and fish: `& $blender -b --factory-startup --python-exit-code 1 --python art\tools\sacred_textures.py -- butterflies fish`.

| File | What |
|---|---|
| `deer.py` | The build: mesh, UV charts, bakes, paint, LODs, VAT, export. `--variant=doe\|stag\|fawn` |
| `deer_sculpt.py` | SDF lofts read off the concepts; `set_variant()` swaps the frame, the joints and the flesh; the antlers |
| `deer_rig.py` | 31 bones and the clips, in numpy |
| `deer_skin.py` | Weights as a function of position, the same rule for every LOD |
| `deer_paint.py` | Projects the concept views into the UVs, then the paint-overs (`apply_jobs`) |
| `deer_views.py` | Flat orthographic under-drawings and their cameras |
| `deer_fit.py` | Silhouette IoU per deer against its paint-overs. Gates: side 0.9, front 0.85. It says the paint lands, not that the anatomy is right |
| `gait_check.py` | Foot slide in numpy. In the engine: `fauna_test.tscn -- --deer-gait` |
| `deer_clipsheet.py` | Contact sheets of the clips |
| `bird.py` | Premium wave 2: the flock bird (a lofted body under jointed card wings, 508 tris) and its 2048 px atlas from the relay's four top views. `-- --no-atlas` rebuilds only the mesh. The wingbeat is in `shaders/fauna/bird.gdshader` |
| `small.py` | The butterfly and fish meshes (wave 2b: the butterfly's wings hinge either side of a flat body strip, `HINGE` 0.022, with a keel card under it, vertex colour R = 1; the fish is unchanged). Their atlases come from `art/tools/sacred_textures.py -- butterflies fish` (wave 2: `fauna_r2_*`, strict key) |

The recipe, the numbers and what still falls short are in the working notes.
