class_name VillageGround
extends RefCounted
## Terrain-hugging meshes for the village floor: trodden earth paths and plaza, tilled fields. Vertices
## follow PlanetData's ground a few centimetres up; COLOR.r carries the distance from the edge (the
## shader frays it), COLOR.g the wear, UV the texture position in metres.

const SHADER := preload("res://shaders/village/village_ground.gdshader")
const SOLID_SHADER := preload("res://shaders/village/village_ground_solid.gdshader")
const TEX := "res://assets/textures/village/"

var data: PlanetData
## Height above the ground (m): clears the terrain's triangles without showing a step.
var lift := 0.1
var _st := SurfaceTool.new()
var _count := 0


func _init(planet: PlanetData) -> void:
	data = planet
	_st.begin(Mesh.PRIMITIVE_TRIANGLES)


static func path_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("albedo_tex", load(TEX + "village_yard.png"))  # (M8 world: hand-packed loam, GPT image)
	m.set_shader_parameter("normal_tex", load(TEX + "village_yard_n.png"))
	m.set_shader_parameter("uv_scale", 0.33)
	# Pale sandy earth like the concept (the GPT dirt is a warm red-brown).
	m.set_shader_parameter("saturation", 1.0)
	m.set_shader_parameter("tint", Color(1.0, 0.98, 0.94))
	m.render_priority = -2
	return m


## Lanes: trodden earth between borders of half-sunk fieldstones (a GPT-image strip; strips built with
## `normalized` UVs span it across, 1.6 m of it along).
static func lane_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("albedo_tex", load(TEX + "village_path_edged.png"))
	m.set_shader_parameter("normal_tex", load(TEX + "village_path_edged_n.png"))
	m.set_shader_parameter("uv_scale", 1.0)
	m.set_shader_parameter("saturation", 0.58)  # (M8 world: from 0.8: the lanes read as orange ribbons)
	m.set_shader_parameter("tint", Color(1.08, 1.02, 0.9))
	m.set_shader_parameter("wear_tint", Color(1.0, 0.97, 0.92))
	m.set_shader_parameter("edge_soft", 0.3)
	m.set_shader_parameter("raggedness", 0.3)
	m.set_shader_parameter("normal_strength", 1.1)
	m.render_priority = -2
	return m


## The village meadow: unmown grass, clover and scattered wildflowers (GPT image, 3 m tiles), worn to
## earth along the lanes and round the doors.
## The lawn's fully covered part: the same look, opaque (see add_grid).
static func lawn_solid_material() -> ShaderMaterial:
	var m := lawn_material()
	m.shader = SOLID_SHADER
	m.render_priority = 0
	return m


static func lawn_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("albedo_tex", load(TEX + "village_meadow.png"))
	m.set_shader_parameter("normal_tex", load(TEX + "village_meadow_n.png"))
	m.set_shader_parameter("uv_scale", 0.33)
	m.set_shader_parameter("tint", Color(0.95, 1.05, 0.8))
	m.set_shader_parameter("saturation", 1.02)
	m.set_shader_parameter("wear_tint", Color(1.12, 0.98, 0.74))
	m.set_shader_parameter("edge_soft", 0.5)
	m.set_shader_parameter("raggedness", 0.8)
	m.set_shader_parameter("normal_strength", 0.9)
	m.set_shader_parameter("seasonal", 1.0)  # M8 world
	m.render_priority = -3
	return m


## A grid of ground vertices (`n` x `n`, row-major) with per-vertex coverage `alpha` (0..1) and wear:
## quads where any corner shows. `dirs` are ground directions, `uvs` texture metres.
## With `solid`, quads that are fully covered go to that builder instead (for an opaque material): a blended sheet
## over a whole hill shades it twice, while an opaque one is in the depth prepass, so the terrain under it isn't
## shaded at all (about 1 ms at 1440p from the village cameras on an RX 9070 XT).
func add_grid(dirs: Array, uvs: PackedVector2Array, alpha: PackedFloat32Array, wear: PackedFloat32Array, n: int,
		origin: Vector3, solid: VillageGround = null) -> void:
	var index := PackedInt32Array()
	index.resize(n * n)
	index.fill(-1)
	var solid_index := PackedInt32Array()
	if solid:
		solid_index.resize(n * n)
		solid_index.fill(-1)
	for j in n - 1:
		for i in n - 1:
			var k := j * n + i
			if alpha[k] <= 0.0 and alpha[k + 1] <= 0.0 and alpha[k + n] <= 0.0 and alpha[k + n + 1] <= 0.0:
				continue
			if solid and alpha[k] >= 0.98 and alpha[k + 1] >= 0.98 and alpha[k + n] >= 0.98 and alpha[k + n + 1] >= 0.98:
				for v: int in [k, k + 1, k + n + 1, k + n]:
					if solid_index[v] < 0:
						solid_index[v] = solid._count
						solid._vert(dirs[v], uvs[v], alpha[v], wear[v], origin)
				solid._st.add_index(solid_index[k]); solid._st.add_index(solid_index[k + n]); solid._st.add_index(solid_index[k + 1])
				solid._st.add_index(solid_index[k + 1]); solid._st.add_index(solid_index[k + n]); solid._st.add_index(solid_index[k + n + 1])
				continue
			var q: Array[int] = [k, k + 1, k + n + 1, k + n]
			for v in q:
				if index[v] < 0:
					index[v] = _count
					_vert(dirs[v], uvs[v], alpha[v], wear[v], origin)
			_st.add_index(index[k]); _st.add_index(index[k + n]); _st.add_index(index[k + 1])
			_st.add_index(index[k + 1]); _st.add_index(index[k + n]); _st.add_index(index[k + n + 1])


static func field_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("albedo_tex", load(TEX + "village_tilled.png"))
	m.set_shader_parameter("normal_tex", load(TEX + "village_tilled_n.png"))
	m.set_shader_parameter("uv_scale", 0.5)
	m.set_shader_parameter("edge_soft", 0.25)
	m.set_shader_parameter("raggedness", 0.35)
	m.set_shader_parameter("normal_strength", 1.2)
	m.set_shader_parameter("wear_tint", Color(1.0, 1.0, 1.0))
	m.render_priority = -1
	return m


## Laying a patch on a platform: its top (metres above sea level), INF = on the terrain.
var _top_h := INF


## World position on the ground under a direction (lifted).
func ground(dir: Vector3, extra := 0.0) -> Vector3:
	var h := data.height_at(dir) if _top_h == INF else _top_h
	if hug > 0.0 and _top_h == INF:
		h += hug * maxf(hollow(dir, h), 0.0)
	return dir * (data.radius + h + lift + extra)


## M8 world: how far the mean of the ground 1.2 m around stands above this point (> 0 in a hollow). The terrain's
## triangles span about 1.2 m, so across a hollow they run this far above the true height: a sheet laid on the
## true height shows them poking through as hard triangular shards. `hug` scales it into the lift.
var hug := 0.0


func hollow(dir: Vector3, h: float) -> float:
	var up := dir.normalized()
	var t := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := up.cross(t)
	var k := 1.2 / data.radius
	var acc := 0.0
	for o: Vector2 in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		acc += data.height_at((up + (t * o.x + b * o.y) * k).normalized())
	return acc * 0.25 - h


## M8 world: the lawn. The coverage raster (1 m) is subdivided `sub` times, so the sheet follows the terrain's 1.2 m
## triangles instead of cutting across them (terrain poked through it as dark shards by day and white ones in
## winter), and it rides up out of the hollows (see hollow()). `dir_at` maps a local point to a direction, `p0` is the
## raster's first cell centre and `step` its spacing; `t` and `b` are the local axes as directions. Heights come from
## one pass over the grid, so this stays well under a second on the main thread.
func add_lawn(dir_at: Callable, p0: Vector2, step: float, cover: PackedFloat32Array, wear: PackedFloat32Array, n: int,
		origin: Vector3, t: Vector3, b: Vector3, solid: VillageGround = null, sub := 2) -> void:
	var m := (n - 1) * sub + 1
	var hs := PackedFloat32Array()
	var a := PackedFloat32Array()
	var w := PackedFloat32Array()
	hs.resize(m * m)
	a.resize(m * m)
	w.resize(m * m)
	hs.fill(-1e9)
	var dirs: Array[Vector3] = []
	dirs.resize(m * m)
	var fs := 1.0 / sub
	for j in m:
		var cj := mini(j / sub, n - 2)
		var fj := (j - cj * sub) * fs
		for i in m:
			var ci := mini(i / sub, n - 2)
			var fi := (i - ci * sub) * fs
			var k0 := cj * n + ci
			var c0 := cover[k0]
			var c1 := cover[k0 + 1]
			var c2 := cover[k0 + n]
			var c3 := cover[k0 + n + 1]
			if c0 <= 0.0 and c1 <= 0.0 and c2 <= 0.0 and c3 <= 0.0:
				continue
			var k := j * m + i
			a[k] = lerpf(lerpf(c0, c1, fi), lerpf(c2, c3, fi), fj)
			w[k] = lerpf(lerpf(wear[k0], wear[k0 + 1], fi), lerpf(wear[k0 + n], wear[k0 + n + 1], fi), fj)
			var d: Vector3 = dir_at.call(p0 + Vector2(i, j) * step * fs)
			dirs[k] = d
			hs[k] = data.height_at(d)
	var index := PackedInt32Array()
	index.resize(m * m)
	index.fill(-1)
	var solid_index := PackedInt32Array()
	if solid:
		solid_index.resize(m * m)
		solid_index.fill(-1)
	var span := step * fs * 2.0 * 2.0   # the central differences reach two cells either way
	var emit := func(g: VillageGround, k: int, row: int, col: int) -> void:
		var h: float = hs[k]
		# Neighbours two cells off (about the terrain's triangle size); a missing one counts as level.
		var left := hs[row * m + maxi(col - 2, 0)]
		var right := hs[row * m + mini(col + 2, m - 1)]
		var down := hs[maxi(row - 2, 0) * m + col]
		var upw := hs[mini(row + 2, m - 1) * m + col]
		left = h if left < -1e8 else left
		right = h if right < -1e8 else right
		down = h if down < -1e8 else down
		upw = h if upw < -1e8 else upw
		var d: Vector3 = dirs[k]
		var tt := (t - d * d.dot(t)).normalized()
		var bb := d.cross(tt)
		if bb.dot(b) < 0.0:
			bb = -bb
		g._st.set_color(Color(clampf(a[k], 0.0, 1.0), w[k], 0.0, 1.0))
		g._st.set_uv(p0 + Vector2(col, row) * step * fs)
		g._st.set_normal((d - tt * (right - left) / span - bb * (upw - down) / span).normalized())
		g._st.add_vertex(d * (data.radius + h + lift + 1.3 * maxf((left + right + down + upw) * 0.25 - h, 0.0)) - origin)
		g._count += 1
	for j in m - 1:
		for i in m - 1:
			var k := j * m + i
			var q: Array[int] = [k, k + 1, k + m + 1, k + m]
			if hs[k] < -1e8 or hs[k + 1] < -1e8 or hs[k + m] < -1e8 or hs[k + m + 1] < -1e8:
				continue
			if a[k] <= 0.0 and a[k + 1] <= 0.0 and a[k + m] <= 0.0 and a[k + m + 1] <= 0.0:
				continue
			var to_solid := solid != null and a[k] >= 0.98 and a[k + 1] >= 0.98 and a[k + m] >= 0.98 and a[k + m + 1] >= 0.98
			var g: VillageGround = solid if to_solid else self
			var map: PackedInt32Array = solid_index if to_solid else index
			for v in q:
				if map[v] < 0:
					map[v] = g._count
					emit.call(g, v, v / m, v % m)
			g._st.add_index(map[k]); g._st.add_index(map[k + m]); g._st.add_index(map[k + 1])
			g._st.add_index(map[k + 1]); g._st.add_index(map[k + m]); g._st.add_index(map[k + m + 1])


## Ground normal under a direction (from the height field).
func normal(dir: Vector3) -> Vector3:
	var up := dir.normalized()
	var t := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := up.cross(t)
	var e := 0.8
	var k := e / data.radius
	var hx := data.height_at((up + t * k).normalized()) - data.height_at((up - t * k).normalized())
	var hy := data.height_at((up + b * k).normalized()) - data.height_at((up - b * k).normalized())
	return (up - t * hx / (2.0 * e) - b * hy / (2.0 * e)).normalized()


func _vert(dir: Vector3, uv: Vector2, edge: float, wear: float, origin: Vector3) -> void:
	_st.set_color(Color(clampf(edge, 0.0, 1.0), wear, 0.0, 1.0))
	_st.set_uv(uv)
	_st.set_normal(normal(dir) if _top_h == INF else dir.normalized())
	_st.add_vertex(ground(dir) - origin)
	_count += 1


## A strip along `pts` (ground directions), `width` metres across, fraying at the sides and ends.
## `normalized`: UV.x spans the strip 0..1 across (a lane texture with borders), UV.y = metres / 1.6.
func add_strip(pts_in: Array, width: float, origin: Vector3, wear := 0.5, normalized := false) -> void:
	if pts_in.size() < 2:
		return
	# M8 world: rows every 0.6 m at most, as fine as the lawn beside it: long chords ran under the ground in every hollow,
	# where the lawn, or the terrain itself, cut the lane off in a sawtooth edge.
	var pts: Array = [pts_in[0]]
	for i in range(1, pts_in.size()):
		var a: Vector3 = pts_in[i - 1]
		var b: Vector3 = pts_in[i]
		var segs := clampi(ceili((b - a).length() * data.radius / 0.6), 1, 12)
		for k in range(1, segs + 1):
			pts.append(a.lerp(b, float(k) / segs).normalized())
	var cols := 4
	var along := 0.0
	var rows: Array = []
	for i in pts.size():
		var p: Vector3 = pts[i]
		var prev: Vector3 = pts[maxi(i - 1, 0)]
		var next: Vector3 = pts[mini(i + 1, pts.size() - 1)]
		var tangent := (next - prev)
		tangent = (tangent - p * p.dot(tangent)).normalized()
		var side := p.cross(tangent).normalized()
		if i > 0:
			along += (p - prev).length() * data.radius
		rows.append([p, side, along])
	var total: float = rows[rows.size() - 1][2]
	var base := _count
	for r in rows:
		var p: Vector3 = r[0]
		var side: Vector3 = r[1]
		var s: float = r[2]
		# Width breathes a little along the path.
		var w := width * (1.0 + 0.18 * sin(s * 0.37 + width) + 0.1 * sin(s * 1.1))
		var end := minf(smoothstep(0.0, 1.6, s), smoothstep(0.0, 1.6, total - s))
		for c in cols + 1:
			var f := float(c) / cols * 2.0 - 1.0
			var d := (p + side * (f * w * 0.5) / data.radius).normalized()
			var edge := (1.0 - absf(f)) * 1.6 * end
			var uv := Vector2(f * 0.5 + 0.5, s / 1.6) if normalized else Vector2(f * w * 0.5, s)
			if normalized:
				edge = minf(1.0, (1.0 - absf(f)) * 4.0) * end
			_vert(d, uv, edge, wear * (1.0 - absf(f)), origin)
	for i in rows.size() - 1:
		for c in cols:
			var a := base + i * (cols + 1) + c
			var b := a + cols + 1
			_st.add_index(a); _st.add_index(a + 1); _st.add_index(b)
			_st.add_index(a + 1); _st.add_index(b + 1); _st.add_index(b)


## A round patch of worn earth: `radius` metres around `center` (a direction), fraying at the rim.
## `top_h` (metres above sea level) lays it on a platform instead of the terrain; `squash` stretches it
## along `axis` (a tangent direction) into an oval.
func add_disc(center: Vector3, radius: float, origin: Vector3, wear := 0.7, rings := 8, sides := 36,
		top_h := INF, squash := 1.0, axis := Vector3.ZERO) -> void:
	_top_h = top_h
	var up := center.normalized()
	var t := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := up.cross(t)
	var base := _count
	_vert(up, Vector2.ZERO, 1.6, wear, origin)
	for ri in range(1, rings + 1):
		var f := float(ri) / rings
		for s in sides:
			var a := TAU * s / sides
			var r := radius * f * (1.0 + 0.08 * sin(a * 3.0 + radius) + 0.05 * sin(a * 7.0))
			var off := t * cos(a) * r + b * sin(a) * r
			if squash != 1.0 and axis != Vector3.ZERO:
				var ax := (axis - up * up.dot(axis)).normalized()
				off += ax * ax.dot(off) * (squash - 1.0)
			var d := (up + off / data.radius).normalized()
			_vert(d, Vector2(off.dot(t), off.dot(b)), (1.0 - f) * 3.2, wear * (1.0 - f * f), origin)
	for s in sides:
		var a := base + 1 + s
		var n := base + 1 + (s + 1) % sides
		_st.add_index(base); _st.add_index(n); _st.add_index(a)
	for ri in range(1, rings):
		for s in sides:
			var a := base + 1 + (ri - 1) * sides + s
			var a2 := base + 1 + (ri - 1) * sides + (s + 1) % sides
			var b2 := a + sides
			var b3 := a2 + sides
			_st.add_index(a); _st.add_index(a2); _st.add_index(b2)
			_st.add_index(a2); _st.add_index(b3); _st.add_index(b2)
	_top_h = INF


## A rectangle (field plot): centre direction, unit tangent `axis` along the rows, size (along, across).
## UV.y runs along the rows so the tilled furrows follow them.
func add_rect(center: Vector3, axis: Vector3, size: Vector2, origin: Vector3, step := 0.6) -> void:
	var up := center.normalized()
	var u := (axis - up * up.dot(axis)).normalized()
	var v := up.cross(u)
	var nu := maxi(2, int(size.x / step))
	var nv := maxi(2, int(size.y / step))
	var base := _count
	for j in nv + 1:
		for i in nu + 1:
			var x := (float(i) / nu - 0.5) * size.x
			var y := (float(j) / nv - 0.5) * size.y
			var d := (up + (u * x + v * y) / data.radius).normalized()
			var edge := minf(minf(x + size.x * 0.5, size.x * 0.5 - x), minf(y + size.y * 0.5, size.y * 0.5 - y))
			_vert(d, Vector2(y, x), edge * 1.4, 0.0, origin)
	for j in nv:
		for i in nu:
			var a := base + j * (nu + 1) + i
			var b := a + nu + 1
			_st.add_index(a); _st.add_index(b); _st.add_index(a + 1)
			_st.add_index(a + 1); _st.add_index(b); _st.add_index(b + 1)


## The finished mesh (or null if nothing was added).
func commit(material: Material) -> ArrayMesh:
	if _count == 0:
		return null
	var m := _st.commit()
	m.surface_set_material(0, material)
	return m


# --- Terraces ----------------------------------------------------------------------------------

## A levelled platform: a flat top at `top_h` (metres above sea level) held by a battered dry-stone
## retaining wall wherever the ground falls away, an `outline` of local points (metres, counter-
## clockwise seen from above) around `center` in the tangent frame (t, b). Returns nothing; the top
## goes to `top_st`, the walls to `wall_st` (begin()'d SurfaceTools, indexed).
static func terrace(planet: PlanetData, center: Vector3, t: Vector3, b: Vector3, outline: Array, top_h: float,
		origin: Vector3, top_st: SurfaceTool, wall_st: SurfaceTool, counts: Array,
		uv_axes: Array = [Vector2(1, 0), Vector2(0, 1)]) -> void:
	var up := center.normalized()
	var n := outline.size()
	var r_top := planet.radius + top_h
	# Top: a fan from the centre (flat at top_h; the sphere's curvature is negligible here).
	var base: int = counts[0]
	var ua: Vector2 = uv_axes[0]
	var va: Vector2 = uv_axes[1]
	top_st.set_color(Color(1, 1, 1, 0))
	top_st.set_normal(up)
	top_st.set_uv(Vector2.ZERO)
	top_st.add_vertex(up * r_top - origin)
	for k in n:
		var q: Vector2 = outline[k]
		var d := (up + (t * q.x + b * q.y) / planet.radius).normalized()
		top_st.set_normal(d)
		# a touch darker toward the rim, where the wall shades it
		top_st.set_color(Color(0.92, 0.92, 0.92, 0))
		top_st.set_uv(Vector2(q.dot(ua), q.dot(va)))
		top_st.add_vertex(d * r_top - origin)
	for k in n:
		top_st.add_index(base)
		top_st.add_index(base + 1 + (k + 1) % n)
		top_st.add_index(base + 1 + k)
	counts[0] = base + 1 + n
	# Wall: from a coping lip just above the top down past the ground, leaning back into the bank.
	var wb: int = counts[1]
	var u := 0.0
	for k in n + 1:
		var q: Vector2 = outline[k % n]
		var qn: Vector2 = outline[(k + 1) % n]
		var qp: Vector2 = outline[(k - 1 + n) % n]
		var out2 := (qn - qp).orthogonal().normalized() * -1.0  # outward for a CCW outline
		if k > 0:
			u += q.distance_to(outline[k - 1])
		var d := (up + (t * q.x + b * q.y) / planet.radius).normalized()
		var foot_q := q + out2 * 0.35
		var dfoot := (up + (t * foot_q.x + b * foot_q.y) / planet.radius).normalized()
		var ground := planet.height_at(dfoot)
		var bottom := minf(ground - 0.4, top_h - 0.05)
		var drop := top_h - bottom
		var out3 := (t * out2.x + b * out2.y).normalized()
		var top_p := d * (r_top + 0.1) + out3 * 0.04
		var bot_p := (up + (t * (q.x + out2.x * 0.18 * drop) + b * (q.y + out2.y * 0.18 * drop)) / planet.radius).normalized() * (planet.radius + bottom)
		var nrm := (out3 + up * 0.18).normalized()
		var ao := 1.0
		wall_st.set_normal(nrm)
		wall_st.set_color(Color(ao, ao, ao, 0.0))
		wall_st.set_uv(Vector2(u, 0.1))
		wall_st.add_vertex(top_p - origin)
		wall_st.set_color(Color(0.6, 0.6, 0.6, 0.0))
		wall_st.set_uv(Vector2(u, -drop))
		wall_st.add_vertex(bot_p - origin)
		# Coping: a short ledge from the wall top back over the edge of the top surface.
		wall_st.set_normal(up)
		wall_st.set_color(Color(0.9, 0.9, 0.9, 0.0))
		wall_st.set_uv(Vector2(u, 0.35))
		wall_st.add_vertex(d * (r_top + 0.1) - out3 * 0.22 - origin)
	for k in n:
		var a := wb + k * 3
		var c := a + 3
		wall_st.add_index(a); wall_st.add_index(c); wall_st.add_index(a + 1)
		wall_st.add_index(c); wall_st.add_index(c + 1); wall_st.add_index(a + 1)
		wall_st.add_index(a + 2); wall_st.add_index(c + 2); wall_st.add_index(a)
		wall_st.add_index(c + 2); wall_st.add_index(c); wall_st.add_index(a)
	counts[1] = wb + (n + 1) * 3


## Stone steps from a terrace edge down to the ground: `at` (local metres) on the edge, `out` the
## outward unit direction, `width`. Boxes go to `wall_st`.
static func steps(planet: PlanetData, center: Vector3, t: Vector3, b: Vector3, at: Vector2, out: Vector2,
		width: float, top_h: float, origin: Vector3, wall_st: SurfaceTool, counts: Array) -> void:
	var up := center.normalized()
	var side := out.orthogonal()
	var h := top_h
	for k in 12:
		var q := at + out * (0.18 + 0.36 * k)
		var d := (up + (t * q.x + b * q.y) / planet.radius).normalized()
		var ground := planet.height_at(d)
		if h - ground < 0.12:
			break
		var step_top := maxf(h - 0.2, ground + 0.02)
		# One box: top at step_top, down into the ground.
		var c0 := q - out * 0.2
		var c1 := q + out * 0.2
		var corners: Array[Vector2] = [c0 - side * width * 0.5, c0 + side * width * 0.5, c1 + side * width * 0.5, c1 - side * width * 0.5]
		var tops: Array[Vector3] = []
		var bots: Array[Vector3] = []
		for c in corners:
			var dc := (up + (t * c.x + b * c.y) / planet.radius).normalized()
			tops.append(dc * (planet.radius + step_top))
			bots.append(dc * (planet.radius + ground - 0.3))
		var base: int = counts[1]
		# top face
		for i in 4:
			wall_st.set_normal(up)
			wall_st.set_color(Color(1, 1, 1, 0))
			wall_st.set_uv(Vector2(corners[i].x, corners[i].y) * 1.3)
			wall_st.add_vertex(tops[i] - origin)
		wall_st.add_index(base); wall_st.add_index(base + 2); wall_st.add_index(base + 1)
		wall_st.add_index(base); wall_st.add_index(base + 3); wall_st.add_index(base + 2)
		base += 4
		# sides
		for i in 4:
			var j := (i + 1) % 4
			var nrm := ((tops[i] + tops[j]) * 0.5 - (tops[0] + tops[2]) * 0.5).normalized()
			for v: Vector3 in [tops[i], tops[j], bots[j], bots[i]]:
				wall_st.set_normal(nrm)
				wall_st.set_color(Color(0.8, 0.8, 0.8, 0))
				wall_st.set_uv(Vector2((v - tops[0]).dot(Vector3(t.x, t.y, t.z)) * 1.3, (v - tops[0]).dot(up) * 1.3))
				wall_st.add_vertex(v - origin)
			wall_st.add_index(base); wall_st.add_index(base + 1); wall_st.add_index(base + 2)
			wall_st.add_index(base); wall_st.add_index(base + 2); wall_st.add_index(base + 3)
			base += 4
		counts[1] = base
		h = step_top
