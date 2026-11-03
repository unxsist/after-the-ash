# The heroine

Everything in `game/assets/models/heroine/heroine.glb` is built from source by scripts. Model from the
concept in `art/inbox/heroine_concept/` (turnaround, face, staff, key image). All 2D art is GPT image:
`art/inbox/heroine_tex/`, and the polish pass  `art/inbox/heroine_polish/`:
hair-card atlas, iris, mantle wool, leather wrap, torn-hem mask, back embroidery motif).

## Rebuild

```sh
# 1. Skin, clothes and hair as signed distance fields, meshed with marching cubes (~3 min, < 400 MB)
uv run --with numpy --with scipy --with scikit-image python art/blender/heroine/sdf_body.py [part ...] [--scale=2 --suffix=_c]
# 2. Decimate each part in its own Blender process (each < 700 MB; all at once would pass 1 GB)
for p in head arm_r arm_l foot_r foot_l robe over sash mantle hair; do
  blender -b --python art/blender/heroine/build.py -- --proc-only $p; done
# 3. Blender: dress, braid, hair cards, staff, rig, weights, animations, glTF export (~2 min, ~470 MB)
blender -b --python art/blender/heroine/build.py -- [--blend art/work/heroine/heroine.blend] [--reproc] [--no-anim]
# 3. Textures for Godot (face/skin colour match, normal maps, trim band, leaf kit)
uv run --with pillow --with numpy --with scipy python art/tools/heroine_textures.py
cd game && godot --headless --import && cd ..
uv run --with pillow --with numpy --with scipy python art/tools/heroine_textures.py --godot  # import settings
cd game && godot --headless --import
```

Previews: `blender -b --python art/blender/heroine/preview_parts.py -- out.png --blend art/work/heroine/heroine.blend --focus body --views front,q34,side,back [--pose walk --frame 13]`
(Workbench, a few seconds; focus head/body/upper/hands/knees/feet/staff), and
`preview_face.py -- out.png` (the painted face projected on the head). Workbench ignores alpha, so hair
cards and leaves show as rectangles there. In Godot: `scenes/dev/heroine_test.tscn` (see
`src/dev/heroine_test.gd`, `--sets` renders many framings in one run).

## How she is made

| File | What |
|---|---|
| `hero_dims.py` | Proportions and joints (1.70 m, Blender space: X = her right, Y = her front, Z = up; she faces +Y, which glTF/Godot turn into -Z) |
| `sdf_body.py` | Signed distance fields: the head (matched to the painted face's landmarks: cheekbones, jawline, full lips), arms with a relaxed left hand and a fist around the staff, feet (the shins end under the robe); the robe, over-robe, sash and mantle as layered offsets of the body (each garment = the layer below + a few mm), folds by radial modulation, torn hems (uneven tongues and tears), V-necks, armholes and the front opening as clip curves; the heavy mantle with a V hem, the lowered hood (a pouch with folds and an opening) and its bunched rim; the hair cap thinning out at a hairline traced from the face texture, and its unclipped outer surface for the cards |
| `hero_mesh.py` | Parts (arrays + UVs + colours + weights) -> Blender objects, decimation, tubes |
| `hero_geo.py` | UVs (face projection, gold trim bands that double as the torn-hem strip, tiles), ambient occlusion baked from the fields, eyeballs with an iris map, hair cards combed back over the crown to the gather (layers, flyaways, loose locks at the temples), three-strand braids with amber, wood and clay beads, leaves, wisps and a tassel, the twig circlet, the embroidery decals on the mantle's back (ray-cast onto the decimated cloth, with its weights), the hood's bead charm, sash knot and ends, wrapped bracers with bangles, sandals, the staff (three twisting strands, a crown of gnarled fingers around the crystal on its stem, two cupped leaves, a wrapped grip, an amber charm) |
| `hero_rig.py` | Humanoid skeleton (Godot names) + Skirt/Mantle/Braid/Hood/Sash/StaffCharm chains, weights, procedural animations (two-bone IK for legs and the staff arm), simulated secondary motion with collisions against voxelised body fields, glTF export |
| `build.py` | Ties it together; drops never-seen faces before decimating (skin under the robe and hair, the robe under the over-robe, the over-robe under the mantle's shoulders), turns decimated cloth faces to agree with their field's outward gradient; triangle budgets per part (about 37k in total) |

Vertex colour: R = sway (shader wind flutter), G = baked AO, B = ash dust (hems) or glow (embers),
A = face projection mask (skin) or trim visibility (wool). UV2 = face projection or trim band.
Materials (by name): skin, eye, robe, over, mantle, sash, leather, wrap, wood, hair, hair_card, leaf,
amber, thread, ember; Godot replaces them with the shaders in `game/shaders/heroine/`
(`src/heroine/heroine_looks.gd`).

Animations (30 fps): `idle` (4 s), `look` (6 s), `walk` (Milestone 7: 28 frames, two 0.70 m steps,
1.5 m/s, a brisk stride), `run` (M7: 18 frames, two 1.25 m steps, 4.17 m/s, with a flight phase, the heel
kicked up, the left arm pumping and the staff carried tilted forward; the mantle and braids stream back in
its headwind), `cast` (1.6 s, the light leaves the staff at 0.86 s), `channel` (2 s). Loops end on a copy
of their first frame. Both gaits strike the right foot at phase 0 and the left at 0.5, so Godot cross-fades
them at the same point of the stride (`heroine.gd`, `_switch_gait`). `_gait_feet()` plants each foot for its
stance and slides it back at the clip's speed, so it stays put on the ground at WALK_SPEED / RUN_SPEED;
`gait_check.py` measures it (`blender -b --python art/blender/heroine/gait_check.py`, a few seconds: the
contact point slides 0.4 cm in the walk and 0 in the run, the leg IK misses its target by at most 1 cm). The cloth
sim runs looping wind gusts in `idle` and `look`; 16 skirt chains collide (joints and segments) with
the legs.
