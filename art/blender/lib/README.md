# art/blender/lib: the helper library of the premium asset pass

The tools behind the working notes. Generators stand on this instead of on raw primitives; the report and the rig measure
what they make. Tested on Blender 5.2.3 on the build PC (`tests/run_all.py`: 27 tests, about 15 s). The 4.5 branches in `compat.py` follow the research
notes and couldn't be run here: treat 4.5 as "probably works", 5.2 as the reference. Everything runs headless; numpy is the only dependency (Blender's own: the build PC has no PIL or scipy).

```powershell
$blender = "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe"
& $blender -b --factory-startup --python art\blender\lib\tests\run_all.py                       # all tests (add -- word to run those with "word" in the name)
& $blender -b --factory-startup --python art\blender\lib\examples\demo_jar.py                   # the worked example: 30 s
& $blender -b --factory-startup --python art\tools\asset_textures.py -- swatch IN OUT --tile-m=1
```

```python
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))   # the folder that holds lib/
import lib
from lib import bake, compat, export, img, report, rig, sdf, shapes, uv
```

Read `examples/demo_jar.py` first: it's every stage, in about 250 lines. `examples/other_classes.py` has working starting points for a kit-style building, a baked SDF stone and a card plant (its report plans too). `examples/gallery.py` renders what every builder looks like (`docs/art/lib_gallery.jpg`). Conventions: metres, Z up, origin at the base centre, faces out, fronts toward +Y for village pieces. In `lib`, images are numpy float arrays, top row first.
Same seed, same mesh: everything is deterministic.

**How the existing scripts fit in.** Nothing old was touched. `sdf.py` imports its primitives and mesher from `sites/site_common.py`. Keep building with `vk.Kit` or `vc.Geo` if you like; `export.kit_piece` does the same job for meshes built here (one mesh, slots by name, `meta["surfaces"]` for `kit.json`), and the kit's shaders read the same vertex colours. The two mix: `vc.to_object(geo, "x")` gives an object you can pass to `kit_piece` together with `lib` parts (tested in `t_kit_interop`).

## compat.py: version switches
`IS_5`, `IS_52`, `VERSION`.
| Function | Does |
|---|---|
| `eevee_id()` | `BLENDER_EEVEE` (5.0+) or `BLENDER_EEVEE_NEXT` |
| `set_image_format(settings, file_format, color_mode, color_depth, quality)` | sets `media_type` before `file_format` |
| `compositor_tree(scene)` | `scene.compositing_node_group` or `scene.node_tree` |
| `setup_hip(scene, want_gpu)` | Cycles on the RX card only (never the integrated GPU); CPU if there's no HIP. Returns `"GPU"` or `"CPU"` |
| `bool_solver(name)` | `FAST`/`FLOAT` by version |
| `gn_input_ids(ng)`, `set_gn_input(mod, name, value)`, `get_gn_input(mod, name)` | geometry-node modifier inputs by interface name (`mod.properties.inputs.<id>.value` on 5.2) |
| `smooth_by_angle(ob, angle, keep_sharp, pin_to_last)` | Smooth by Angle modifier, appended from the bundled assets (on 5.2 it's in `assets/nodes/geometry_nodes_essentials.blend`; the operator cancels headless) |
| `set_sharp_from_angle(ob, angle)` | smooth shading with hard edges on the base mesh, no modifier |
| `uv_select_all(ob)`, `bm_uv_select_all(bm)` | UV selection (5.0 removed the per-loop `.select`) |
| `active_uv_data(ob, name)`, `set_uv_data(ob, uv, name)`, `set_uv_data_mesh(me, uv, name)` | UVs as a `(loops, 2)` numpy array |
| `select_only(obs, active)`, `apply_modifier(ob, name)` | safe headless context helpers |

## shapes.py: modelling
Builders take `name`, `mat` (material slot name), `part` (for the report), `seed`, and write UVs in metres.
| Function | Does |
|---|---|
| `lathe(profile, segments, wobble, wobble_freq, lean, lean_dir, rim, rim_band, subdiv, close_bottom, close_top, center)` | surface of revolution from `[(r, z)]`, radial wobble, lean, uneven rim. A ring with r = 0 is a pole. Closed if the profile ends at r = 0 or `close_top` |
| `smooth_polyline(points, subdiv, closed)` | Catmull-Rom through points (2D or 3D). Overshoots a little at sharp turns; repeat a point to keep a corner |
| `sweep(section, path, scale, twist, closed_path, cap_start, cap_end, up, path_subdiv)` | a CCW 2D section along a 3D path; `scale(t)`, `twist(t)`; u around, v along |
| `circle_section(r, n, wobble, seed)`, `rect_section(w, h, chamfer)` | sections for `sweep` |
| `bridge_loops(loops, closed_loops, cap_start, cap_end)` | skin through vertex loops (CCW seen from the next loop's side) |
| `planar_slice(ob, planes, fill)`, `random_planes(size, count, seed, depth, up_bias, center)` | cut with planes `[(point, normal)]`, caps the hole |
| `hull_rock(size, points, cuts, seed, flat_base, cut_depth)` | chiseled rock: convex hull, then planar cuts |
| `chamfered_box(size, chamfer, jitter, seed)` | a block with real chamfers: the unit of stones and timber ends. Origin at its centre |
| `chip_at(ob, centers, sizes, seed, solver, flat, normals)` | hull-shaped flakes bitten out with Booleans, one at a time (overlapping cutters in one Boolean wiped the mesh in testing). With `normals`, wide shallow scoops from outside. A cut that would open or empty the mesh is undone. Broken faces get a float face attribute `chipped` |
| `chip_edges(ob, count, size, seed, min_angle, where, size_jitter, solver)` | chips on convex edges; `where(point)` clusters them |
| `convex_edges(ob, min_angle)` | `[(midpoint, length, angle, outward direction)]` |
| `cleanup(ob, merge, dissolve)` | after Booleans: merge doubles, dissolve degenerates, fix normals |
| `bevel_stack(ob, frac, width, segments, angle, profile, harden, weighted, smooth, apply, clamp)` | apply scale, Bevel (width = frac x smallest dimension, by angle), harden normals, Weighted Normal, sharp by angle |
| `smooth_shade(ob, angle)` | smooth shading, hard above an angle |
| `taper`, `bend`, `twist`, `shear(ob, lean, direction)`, `lattice_jitter(ob, amount, res, seed, keep_base)`, `jitter_verts(ob, amount, seed)` | deformers in numpy on the base mesh |
| `smooth_verts(ob, iterations, factor, mask)` | smooths noisy areas |
| `displace(ob, layers, seed, mask)` | multi-scale displacement along normals: `{"kind": fbm, ridged, voronoi, cracks, strata, rings; "freq"; "amp"}` |
| `subdivide(ob, cuts)`, `subsurf(ob, levels)`, `triangulate(ob)` | density and topology. Triangulate before UVs and bakes when a Boolean left n-gons |
| `array_along_curve(unit, path, count, spacing, jitter_pos, jitter_rot, jitter_scale, seed, up, follow, path_subdiv, join_result)` | copies along a path; `unit` may be `unit(i, rng)` for per-element shape |
| `stacked_stones(length, height, depth, courses, seed, stone, mortar, proud, bow, lean, jitter)` | a dry-stone wall: uneven courses, big stones low, each stone an island |
| `plank(length, width, thick, chamfer, taper_w, segments, seed, sag)`, `plank_row(length, width, thick, count, gap, seed, rot, sag, end_jitter)` | boards with non-parallel edges; a row with its own widths, lengths, yaw |
| `thatch_courses(radius, height, courses, sides, thick, overhang, shag, belly, seed, sag, apex_offset, bundles, topknot)` | a round roof of overlapping closed courses with ragged, scalloped butt ends and a topknot |
| `rope_lashing(center, axis, radius, wraps, rope_r, pitch, sides, seed, tails)` | a helix wound round a post, with tails |
| `rope_collar(center, axis, radius, wraps, rope_r, pitch, seg, seed)` | the game mesh of a `rope_lashing` with the same arguments: a low barrel sloping into the post. Bake the real rope onto it: 60-80 triangles where the rope itself costs 500 and reads as a spring |
| `snap_to_ground(obs, z, sink)`, `center_origin_base(ob)` | grounding and origin |
| `from_arrays(name, verts, faces, loop_uv, mat, part, smooth)`, `set_material(ob, name, color)`, `apply_transform`, `apply_modifiers`, `join(objects, name, part)`, `duplicate`, `remove`, `tri_count`, `bounds(objs)`, `verts_of`, `set_verts` | object plumbing |

## sdf.py: fields, meshing, decimation
A field is `fn(P) -> distances`, P `(N, 3)` float32. From `site_common`: `Noise` (`.perlin`, `.fbm`, `.ridged`), `sphere`, `ellipsoid`, `box`, `capsule`, `smin`, `smax`, `length`, `rot_matrix`, `polyline2`, `sdf_ao`, `sdf_to_mesh`, `mesh_object`.
| Function | Does |
|---|---|
| `cylinder(p, a, b, r)`, `rounded_cone(p, a, b, ra, rb)`, `torus(p, c, major, minor, axis)`, `plane(p, point, normal)` | more primitives |
| `union(*fields, k)`, `subtract(a, b, k)`, `intersect(a, b, k)` | smooth when k > 0 (k about 5-15% of size); subtract sharp by default |
| `planes_cut(d, P, planes, k)` | planar breakup in the field itself |
| `scoops(P, count, size, seed, region, depth)` | chisel marks: an offset to add to a distance array |
| `voronoi(P, seed)` | `(F1, F2, cell random)`: F2 - F1 for cracks, the random for facets |
| `mesh(fn, lo, hi, voxel, name, mat, part)` | OpenVDB meshing into an object (voxel about 1/150-1/300 of the size) |
| `voxel_remesh(ob, voxel)`, `decimate(ob, tris, ratio)`, `decimate_planar(ob, angle)`, `low_from_high(high, tris, name)` | remeshing and game meshes |
| `planar_breakup(ob, collapse, planar, seed, jitter)` | the chiseled-stone recipe: collapse hard, then planar decimate |

## report.py: the geometry report
`report.check(parts, plan, out=None, verbose=True)` measures parts against a part plan and prints a table; returns `{"pass", "failed", "checks", "parts", ...}`. Run it on the separate parts, before joining and on Blender objects (a re-imported glb has its vertices split at UV seams and its islands inflated). The module's docstring has the plan format.
Checks: `parts_present`, `part_bbox`, `loose_islands`, `floating` (contact graph from the ground, gap over 1 cm), `attachments`, `coplanar_faces`, `ground_contact`, `not_too_perfect` (mirror distance, both axes), `repeated_units_vary` (size and edge-length variance per `repeat` group), `triangle_budget`, `manifold`, `real_scale` (`REAL_SIZES`), `no_raw_primitives` (sphere, ellipsoid, cylinder, cone, torus, box, to within 1%), `shading`.
Overlaps are listed but don't fail: joinery is fine. `THRESHOLDS` can be overridden per plan. `print_table(rep)` reprints a report.

## rig.py: the render rig
`rig.critique_sheet(objects, out, title, concept, views, builder, seeds, report, samples, fast, pitch, distances, rubric, use_gpu, keep_tmp, jpg)` writes the sheet (PNG, JPG) and the numbers (JSON): clay, silhouettes, eye level, six RGB and six normal views, the three true-size panels, the value pass, the concept overlays with IoU and width per height band, the variant grid, a moving sun, a UV checker, the report's verdicts and the rubric. About 8 s for a small asset on the RX card; `fast=True` about 2 s, Workbench only.
Slots without image textures get a preview from `SLOT_LOOK`/`FOLIAGE_LOOK` (the game's texture at its UV scale, times vertex colour for kit slots), an approximation: judge the look in Godot.
For the pairwise critique: `render_view(objects, out, az, el, res, samples, proxy, close)` one look render from a stated camera, `concept_crop(path, index, out)` one view off a concept sheet, `pair(a, b, out_base, labels, height)` writes both orders side by side (`_ab.jpg`, `_ba.jpg`). `RUBRICS[class]` holds the yes/no checklists (prop, building, stone, vegetation, fauna); pass one as `rubric=` to print it on the sheet.
Also: `concept_views(path)` finds the views and the 1.7 m human on a concept sheet; `align_iou(render_mask, target_mask, canvas)` is the IoU; `human_proxy(height)` the scale figure. `GAME_PX_PER_M_AT_1M` = 1544.

## bake.py
| Function | Does |
|---|---|
| `bake_maps(low, highs, size, maps, out_dir, prefix, ao_samples, extrusion, ray, margin, cage, gpu, bevel_radius, ground_ao)` | high to low: `normal` (tangent, OpenGL), `ao`, `curvature` (0.5 flat, above convex), `edge` (Bevel node), `cavity`. Saves PNGs, checks every map, restores the materials. Returns `{map: {"path", "array", "check"}}` |
| `bake_one(low, highs, kind, size, samples, extrusion, ray, margin, cage, pass_filter, high_materials, normal_space)` | one Cycles bake of any type |
| `check_map(kind, a)` | numpy sanity: flat, empty, wrong mean normal |
| `make_cage(low, extrusion)` | a pushed-out copy for hard edges |
| `curvature_attribute(ob, name, gain, smooth)` | per-vertex curvature on the high poly |
| `masks_from_curvature(curv)` | `(edge wear, cavity)` |
| `emit_attribute_material(attr)`, `emit_bevel_edge_material(radius, gain, samples)` | Emission shaders for `bake_one` |
| `uv_coords(low, source_uv, size)`, `sample_tiled(tex, coords, tile, offset)` | project a tiling swatch or a band through metre UVs into a unique albedo |
| `attr_mask(low, attr, size)` | a float attribute (like `chipped`) as a mask |
| `pack_orm(ao, roughness, metallic, path)` | R AO, G roughness, B metallic; arrays or constants |
| `vertex_ao(ob, samples, name, tint, sway, ground, gpu, strength, floor)` | AO into the kit's vertex colour (RGB = tint x AO, A = sway), a ground plane included, never darker than `floor`; tint and sway may be per-vertex arrays |

## uv.py
| Function | Does |
|---|---|
| `to_trim(ob, trim, strip, along, across, offset, u_scale)` | metre UVs into a trim strip: u = arc length / tile length, v inside the strip. `trim` is `trim.json` or a dict |
| `load_trim(path)` | reads `trim.json` |
| `cylindrical(ob, axis, center, metres, radius, name)` | around an axis, seam faces unwrapped; `name` writes a second layer |
| `box_metres(ob, along)` | per-face planar metres, grain (v) along the long axis |
| `unwrap(ob, angle, margin, method, seams, pack, rotate)` | seams by angle (or yours), cuts closed pieces that have none, unwrap, average island scale, pack; falls back to Smart UV if something stays unsolved |
| `seam_on_lathe(ob, angle_deg)` | one seam up a lathed part plus its caps (on the side nobody sees): use before `unwrap(seams=False)` |
| `smart(ob, angle, margin)` | Smart UV plus pack: rocks and chipped props |
| `stats(ob, tex_size)` | `px_per_m`, `uv_coverage`, `stretch_p95`, `flipped`, `in_unit_square`, `unsolved` |
| `normalize_density(objects, px_per_m, tex_size)` | same texel density across a kit (tiling UVs only) |
| `drop_layer(ob, name)` | removes a helper layer before export (glTF writes them all) |

## export.py
| Function | Does |
|---|---|
| `export_glb(objects, path, vertex_color, tangents, materials, images, yup)` | glTF for Godot, modifiers applied, no Draco, verified on the way out; triangulates n-gons if it must (with a warning: do it before baking) |
| `verify_glb(path)`, `read_glb(path)` | what's really in the file: triangles, attributes, material features, bounds |
| `check_asset(objects, asset_id, origin_tol, sink_max)` | name, scale and rotation applied, origin at base centre, slots |
| `pbr_material(name, albedo, normal, orm, roughness)` | a Principled material the exporter reads (Occlusion included), one-sided |
| `make_lod(ob, tris, name, planar)`, `make_far(ob, tris, name)` | decimated copies (`<id>_far`) |
| `kit_piece(objects, asset_id, out_dir)`, `write_kit_meta(meta, out_dir)` | a village kit piece: one mesh, used slots in order, vertex colours; merges `kit.json` |
| `contact_card(spots, ...)` | contact darkening for a kit piece: a low ring of triangles per foot on the slot `pa_contact` (`shaders/village/contact_shadow.gdshader` multiplies it over the ground; vertex alpha is the darkness). Add it after the report |
| `texture_import_settings(png, normal, high_quality)` | writes the `.import` (VRAM compressed, mipmaps): Godot's default for a new PNG has none |
| `to_godot(v)` | Blender to Godot coordinates, for anchors |

## img.py: numpy images
`load`, `save` (PNG in plain Python), `save_jpg`, `to_lin`, `to_srgb`, `luma`, `over`, `blur` (FFT, wrap or mirror), `resize` (nearest, box, bilinear, lanczos), `upscale_nearest`, `fit`, `label`, `components`, `dilate`, `erode`, `fill_holes`, `outline`, `bleed` (push-pull colour dilation), and for diagnostic sheets `text` (a built-in bitmap font), `text_width`, `paste`, `rect`.

## What it can't do yet
- **It has never run on Blender 4.5.** The branches are there, but nothing here could test them.
- **Booleans on dense meshes are slow**, and `chip_at` undoes a cut that opens the mesh, so it needs a closed input. Chip the low poly, then make the high poly from it (`subsurf` + `displace`).
- **`report.py` measures one asset at rest**: nothing about skinning or animation (the deer needs its own checks), and the raw-primitive test doesn't know a perfect lathe from a good one: `not_too_perfect` catches that.
- **The rig's look is a Cycles approximation**: no village shader, no wind, no season; custom site and foliage shaders appear as plain Principled materials. Workbench panels ignore alpha, so cards show as rectangles there.
- **A glb re-imported into Blender loses its kit slot names** (they're placeholders): render "before" shots in Godot, not through the rig.
- **`uv.unwrap` on a ring-shaped piece** needs a second seam from you; without one it falls back to Smart UV.
- **Trim mapping needs metre UVs that make sense**: fine for lathes, sweeps and planks, not for chipped or decimated shapes (use `unwrap`, or triplanar in the shader).
