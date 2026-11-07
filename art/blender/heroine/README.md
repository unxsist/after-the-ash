# The heroine

**Since 2026-11-07 Liora is a Meshy model** (`meshy_liora.py`): her concept sheet `art/inbox/chars/liora/liora.png` through Meshy's image-to-3D (30,000 polygons, 1.70 m tall), on her
own skeleton with this folder's clips (`hero_rig.py`). Her staff is `liora_staff.py`, and `meshy_face_liora.py` finds her
painted eyes for the blink. It runs on Linux in about 90 s:

```sh
blender -b --python art/blender/heroine/meshy_liora.py                     # heroine.glb, liora_*.png, liora.json
blender -b --python art/blender/heroine/meshy_liora.py -- --preview=rest,walk:0.25,cast:0.5 --preview-out=build/liora/p.png
blender -b --python art/blender/heroine/gait_check.py                      # foot slide on her rig (-- --old: the SDF one)
```

- Her right arm rests hanging. `hero_dims`' `HAND[1]`, `WRIST[1]` and `GRIP` describe a virtual holding pose, and `HOLD_FIX`
  carries the clips' hand rotations onto the resting hand. The staff is built in the holding pose and moved onto it.
- Mittens: `Fingers1/2` and `Thumb1/2` on both hands. The right hand hooks round the staff (`HOOK`), only as far as a hook.
- The skirt is one tube round both legs (thighs blended by side, as the villagers). The braids are fused to her chest, so
  they sway on short, stiff chains (`Braid{L,R}1..3`). `HIP_DROP` lowers the gaits for her shorter legs.
- Shading: normals smoothed and welded across UV seams. Meshy's normal map has each UV island's mean tilt taken out
  (`untilt`), and the shader keeps it off her skin.
- Textures: `liora_albedo`, `liora_normal` (lossless), `liora_mask` (R skin, G roughness, B metal, A hair) and
  `liora_face` (the eyes' control map), all 2048 and padded.
- Polish (2026-11-07): `drop_slivers` and `clean_throat` remove the dark sliver on her throat (two Meshy hair triangles
  on the skin, and a painted mark under them). `meshy_hair_liora.py` lays alpha hair cards over the strips (object and
  material `liora_hair`, about 5,000 triangles, textures by `art/tools/liora_hair_tex.py` from GPT image). `braid_uv2`
  puts the painted plait (`liora_braid.png`) on the braids through UV2.

The rest of this file describes the SDF heroine (M3 to M8). Her scripts stay for reference: `hero_rig.py` still holds the
clips, and `hero_geo.py` and `hero_mesh.py` hold the staff's helpers.

Everything in `game/assets/models/heroine/heroine.glb` is built from source by scripts. Model from the
concept in `art/inbox/heroine_concept/` (turnaround, face, staff, key image). All 2D art is GPT image:
`art/inbox/heroine_tex/` (the painted face, the leaf kit, the trim band), the polish pass
 `art/inbox/heroine_polish/` (hem mask, back embroidery motif), and the M8 beauty pass
in `art/inbox/liora_*/` (hair lock atlas and strand tile,
iris, lashes, wool, linen, sash, wood, bracer, clasp, ash stain).

## Rebuild

Windows (the build PC), from the repo root, with Blender's own Python (numpy is all the field sampler needs):

```powershell
powershell -File art\blender\heroine\rebuild.ps1            # everything, about 3 minutes
powershell -File art\blender\heroine\rebuild.ps1 -NoSdf     # only the last step: dress, rig, animate, export
blender -b --python art\tools\heroine_beauty.py             # textures from art/inbox/liora_* (numpy only, no PIL)
cd game; godot_console --headless --import; cd ..
blender -b --python art\tools\heroine_beauty.py -- --godot  # import settings of new textures
cd game; godot_console --headless --import
```

Elsewhere the same steps by hand:

```sh
python art/blender/heroine/sdf_body.py [part ...] [--scale=2 --suffix=_c]      # numpy only
for p in head arm_r arm_l foot_r foot_l robe over sash mantle hair; do
  blender -b --python art/blender/heroine/build.py -- --proc-only $p --reproc; done
blender -b --python art/blender/heroine/build.py -- [--blend art/work/heroine/heroine.blend] [--no-anim]
```

Previews: `blender -b --python art/blender/heroine/preview_parts.py -- out.png --blend art/work/heroine/heroine.blend --focus body --views front,q34,side,back [--pose walk --frame 13]`
(Workbench, a few seconds; focus head/body/upper/hands/knees/feet/staff), and
`preview_face.py -- out.png` (the painted face projected on the head). Workbench ignores alpha, so hair
cards and leaves show as rectangles there. In Godot: `scenes/dev/heroine_test.tscn` (see
`src/dev/heroine_test.gd`, `--sets` renders many framings in one run; cameras include `portrait`, `bust`, `close`,
`feet`, `staff` and `top`, the view from above).

## How she is made

| File | What |
|---|---|
| `hero_dims.py` | Proportions and joints (1.70 m, Blender space: X = her right, Y = her front, Z = up; she faces +Y, which glTF/Godot turn into -Z) |
| `sdf_body.py` | Signed distance fields, meshed with numpy surface nets: the head (matched to the painted face's landmarks; the eye opening `LID_*` is measured from the painted eye, so the upper lid covers the top of the iris), arms with a relaxed left hand and a fist around the staff, feet with separate toes; the robe, over-robe, sash and mantle as layered offsets of the body (each garment = the layer below + a few mm), `_ridge` folds with round ridges and narrow valleys that wander as they fall, torn hems, V-necks, armholes and the front opening as clip curves; the sash as three slanted wraps; the mantle with a V hem, the lowered hood (a closed pouch with folds), the cowl as three soft folds of wool lying on each other (`COWL_ROLLS`), and the hair cap, with its unclipped outer surface for the locks |
| `hero_mesh.py` | Parts (arrays + UVs + colours + weights) -> Blender objects, decimation (a garment's cut edges collapse last), `split_faces` (per-corner UVs where a seam needs them), tubes |
| `hero_geo.py` | UVs (face projection, gold trim bands with mitred corners, tiles; surfaces lying flat are mapped from above), ambient occlusion baked from the fields, eyeballs, eyelash cards along the lid margins, the hair (see below), plaits, beads, leaves, the twig circlet, the embroidery decals on the mantle's back (ray-cast onto the cloth, fine enough to follow its folds), the carved leaf clasp, sash knot and ends, wrapped bracers with bangles, sandals with flat straps, the staff (three twisting strands, a crown of gnarled fingers around a cut crystal, two cupped leaves, a wrapped grip, an amber charm) |
| `hero_rig.py` | Humanoid skeleton (Godot names) + Skirt/Mantle/Braid/Hood/StaffCharm chains, weights, procedural animations (two-bone IK for legs and the staff arm), simulated secondary motion with collisions against voxelised body fields, glTF export |
| `build.py` | Ties it together; `snap_edges` slides a garment's cut edges onto their clip curve (no staircase of grid cells), drops never-seen faces before decimating, turns decimated cloth faces to agree with their field's outward gradient; triangle budgets per part (about 110k in total; LODs are generated at import) |

**The hair.** The cap (`hair`, vertex blue 0: dark, no sheen) is only depth. Over it, `hair_cards` lays alpha-cut locks from
`hair_locks.png` (keyed out of white, so the fine hairs stay crisp): a dense layer, a wavy layer, a tight row along the
hairline and flyaways, each traced by `flow_lock` from the centre part over the scalp to its side's braid root.
Vertex blue = the lock's tone. `face_locks` adds loose locks framing the face.

**The plaits.** `braid_lobes`: overlapping lobes of hair slanting left and right in turn around the braid, one column on its
outer face and one on its inner face, darkened at their ends. (A tube along each of three strands, the classic
construction, folds through itself: the strand's curve is tighter than its own radius.)

**The skirt in motion.** 16 chains simulate and collide with the legs one by one, but the cloth is the surface between the
chains, so `_skirt_ring` also treats each height as a ring around the body and opens it wherever a leg would leave it.
The thigh's collision radius is close to the real leg: 0.125 m blew the robes up into a balloon at the knees. The sash's
hanging ends take the robe's weights at each row's centre, so they ride on it without fanning out across the chains; the
`SashEnd` bones stay in the rig but have no weights.

Vertex colour: R = sway (shader wind flutter), G = baked AO, B = ash dust (hems), glow (embers) or lock tone (hair),
A = face projection mask (skin) or trim visibility (wool). UV2 = face projection or trim band.
Materials (by name): skin, eye, lash, robe, over, mantle, sash, leather, wrap, clasp, wood, hair, hair_card, leaf,
amber, thread, gold, ember; Godot replaces them with the shaders in `game/shaders/heroine/`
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
sim runs looping wind gusts in `idle` and `look`.
