# The heroine

Everything in `game/assets/models/heroine/heroine.glb` is built from source by scripts. Model from the
concept in `art/inbox/heroine_concept/` (turnaround, face, staff, key image). All 2D art is GPT image:
`art/inbox/heroine_tex/`).

## Rebuild

```sh
# 1. Skin, clothes and hair as signed distance fields, meshed with marching cubes (~1.5 min)
uv run --with numpy --with scipy --with scikit-image python art/blender/heroine/sdf_body.py [part ...]
# 2. Blender: decimate, dress, braid, staff, rig, weights, animations, glTF export (~1-2 min)
blender -b --python art/blender/heroine/build.py -- [--blend art/work/heroine/heroine.blend] [--reproc] [--no-anim]
# 3. Textures for Godot (face/skin colour match, normal maps, trim band, leaf kit)
uv run --with pillow --with numpy --with scipy python art/tools/heroine_textures.py
cd game && godot --headless --import && cd ..
uv run --with pillow --with numpy --with scipy python art/tools/heroine_textures.py --godot  # import settings
cd game && godot --headless --import
```

Previews: `blender -b --python art/blender/heroine/preview_parts.py -- out.png --blend art/work/heroine/heroine.blend --focus body --views front,q34,side,back`
(Workbench, a few seconds). In Godot: `scenes/dev/heroine_test.tscn` (see `src/dev/heroine_test.gd`).

## How she is made

| File | What |
|---|---|
| `hero_dims.py` | Proportions and joints (1.70 m, Blender space: X = her right, Y = her front, Z = up; she faces +Y, which glTF/Godot turn into -Z) |
| `sdf_body.py` | Signed distance fields: the head (matched to the painted face's landmarks), arms with a relaxed left hand and a fist around the staff, feet; the robe, over-robe, sash and mantle as layered offsets of the body (each garment = the layer below + a few mm, so they never intersect), folds by radial modulation, ragged hems, V-necks, armholes and the front opening as clip curves; the hood and its rolled edge; the hair cap thinning out at a hairline traced from the face texture |
| `hero_mesh.py` | Parts (arrays + UVs + colours + weights) -> Blender objects, decimation, tubes |
| `hero_geo.py` | UVs (face projection, gold trim bands, tiles), ambient occlusion baked from the fields, three-strand braids with beads and leaves, the circlet, sash knot and ends, bracers, sandals, the staff (two twisting strands opening into four branches, the ember crystal, two leaves, a charm) |
| `hero_rig.py` | Humanoid skeleton (Godot names) + Skirt/Mantle/Braid/Hood/Sash/StaffCharm chains, weights, procedural animations (two-bone IK for legs and the staff arm), simulated secondary motion with collisions against voxelised body fields, glTF export |
| `build.py` | Ties it together; triangle budgets per part (about 25.5k in total) |

Vertex colour: R = sway (shader wind flutter), G = baked AO, B = ash dust (hems) or glow (embers),
A = face projection mask (skin) or trim visibility (wool). UV2 = face projection or trim band.
Materials (by name): skin, eye, robe, over, mantle, sash, leather, wood, hair, leaf, ember; Godot
replaces them with the shaders in `game/shaders/heroine/` (`src/heroine/heroine_looks.gd`).

Animations (30 fps): `idle` (4 s), `look` (6 s), `walk` (1.1 s, 0.727 m/s), `cast` (1.6 s, the
light leaves the staff at 0.86 s), `channel` (2 s). Loops end on a copy of their first frame.
