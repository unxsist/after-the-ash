# art/blender/fauna

Build everything (from the repo root, about 1-4 minutes each; run the doe first: it writes the bone columns the stag shares; the fawn writes its own):

```powershell
$blender = "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe"
& $blender -b --factory-startup --python-exit-code 1 --python art\blender\fauna\deer.py -- --variant=doe --voxel=0.005
& $blender -b --factory-startup --python-exit-code 1 --python art\blender\fauna\deer.py -- --variant=stag --voxel=0.005
& $blender -b --factory-startup --python-exit-code 1 --python art\blender\fauna\deer.py -- --variant=fawn --voxel=0.005
```

Then `godot_console --headless --import` in `game\`. Add `--out=build/fauna/x` for a test build: everything then stays under that folder and `game/assets` isn't touched. `--no-sheet` skips the critique sheet.

| File | What |
|---|---|
| `deer.py` | The build: mesh, UV charts, bakes, paint, LODs, VAT, export. `--variant=doe\|stag\|fawn` |
| `deer_sculpt.py` | SDF lofts read off the concepts; `set_variant()` swaps the flesh (the fawn also moves its neck joints); the antlers |
| `deer_rig.py` | 31 bones and the clips, in numpy |
| `deer_skin.py` | Weights as a function of position, the same rule for every LOD |
| `deer_paint.py` | Projects the concept views into the UVs |
| `deer_fit.py` | Silhouette IoU, doe only. Gates: side 0.9, front 0.85 |
| `gait_check.py` | Foot slide in numpy. In the engine: `fauna_test.tscn -- --deer-gait` |
| `deer_clipsheet.py` | Contact sheets of the clips |
| `bird.py`, `small.py` | The older small fauna, not part of the premium pilot yet |

The recipe, the numbers and what still falls short are in the working notes.
