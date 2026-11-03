extends Node
## Dev (Milestone 7): stages what the living world does in main.tscn, for screenshots. WorldSim makes it when
## --dyn-demo is given:
##   --dyn-demo=soak|gully|steam|marsh|bridge|fire  [--dyn-seconds=N] [--dyn-alt=M] [--heading=DEG]
## The scene plays near the village (the first oasis): the simulation runs only on a window of that cube face
## (fast enough on a software GPU), fast-forwards with the shot's 3D render switched off, then frames the
## camera on the spot and lets Shot take the picture. Combine with --view=village (for the settlement),
## --hour, --shot, --shot-size, --shot-frames and --fixed-fps 4.

var world: WorldSim
var data: PlanetData
var kind := ""
var spot := Vector3.UP
var look := Vector3.UP
var oasis := Vector3.UP
## When set (radians), the camera's heading for the picture instead of --heading (the bridge looks along itself).
var look_heading := NAN


## Before world.setup(): picks the spot and the simulation window.
func prepare(w: WorldSim) -> void:
	world = w
	data = w.data
	kind = String(Shot.arg("dyn-demo"))
	var o := data.oases[0]
	oasis = Vector3(o.x, o.y, o.z)
	spot = _pick()
	look = spot
	Shot.hold()
	var f := PlanetData.face_st(spot)
	var n := PlanetData.FACE_SIZE
	var size := 256
	var x0 := clampi(int(f.y * n) - size / 2, 0, n - size) / 8 * 8
	var y0 := clampi(int(f.z * n) - size / 2, 0, n - size) / 8 * 8
	w.window = Vector4i(int(f.x), x0, y0, size)
	print("dyn-demo %s at h=%.1f, %.0f m from the oasis (window face %d %d,%d)" % [kind, data.height_at(spot),
		spot.angle_to(oasis) * data.radius, int(f.x), x0, y0])


## After the world started: casts, fast-forwards, frames the camera, releases the shot.
func run() -> void:
	# Let Main finish placing its camera and settlement first.
	for i in 3:
		await get_tree().process_frame
	var vp: Variant = Shot.get("_vp")
	if vp is SubViewport:
		(vp as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED
	await _stage()
	world.fixed_steps_per_frame = 0
	if vp is SubViewport:
		(vp as SubViewport).render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var main := world.get_parent()
	var cam: Variant = main.get("camera")
	if cam is PlanetCamera:
		var c := cam as PlanetCamera
		var head := deg_to_rad(float(Shot.arg("heading", "25"))) if is_nan(look_heading) else look_heading
		c.look_from(look, float(Shot.arg("dyn-alt", "38")), head, float(Shot.arg("dyn-tilt", "-12")))
		c.snap()
		var sky: Variant = main.get("sky")
		if sky is TimeOfDay:
			(sky as TimeOfDay).set_local_hour(look, float(Shot.arg("hour", "9.5")))
	if not Shot.args.has("ui"):
		GameUI.set_hud_visible(false)  # a clean picture of the land (--ui keeps the HUD)
	# A fresh readback so the vegetation and the reactions catch up before the picture.
	world.reacted.connect(func(ev: Array) -> void: print("dyn-demo: %d reactions at the last readback (%d steam)" % [
		ev.size(), ev.filter(func(e: Dictionary) -> bool: return e.kind == &"steam").size()]), CONNECT_ONE_SHOT)
	world._readback_timer = 99.0
	await data.refreshed
	Shot.release()


func _ff(seconds: float, steps := 48) -> void:
	world.fixed_steps_per_frame = steps
	var until := world.sim_clock + seconds
	while world.sim_clock < until:
		await get_tree().process_frame
	world.fixed_steps_per_frame = 0


func _stage() -> void:
	var secs := float(Shot.arg("dyn-seconds", "0"))
	match kind:
		"soak":
			# Two rains on dry ash: soaked dark ground, puddles in the hollows, ash washing off.
			for k in 2:
				world.add_effect(SpellPhysics.RAIN.brush, spot, 20.0, SpellPhysics.RAIN.amount, 15.0)
				await _ff(15.0)
			await _ff(secs if secs > 0.0 else 4.0)
		"gully":
			# A spring on the hillside, running for a couple of minutes: a channel and a fan below it.
			world.add_effect(WorldSim.Brush.WATER, spot, 3.0, SpellPhysics.SPRING.amount, -1.0)
			await _ff(secs if secs > 0.0 else 150.0)
			look = spot.slerp(_downhill(spot, 40.0), 0.6)
		"steam":
			# Lava from a vent on the shore running into the sea.
			world.add_effect(SpellPhysics.VOLCANO_LAVA.brush, spot, SpellPhysics.VOLCANO_LAVA.radius_m,
				SpellPhysics.VOLCANO_LAVA.amount, 30.0)
			await _ff(secs if secs > 0.0 else 10.0, 24)
			look = spot.slerp(_seaward(spot), 0.5)
		"marsh", "bridge":
			# A marsh on the low shore, and a root bridge from it out over the water.
			world.add_effect(SpellPhysics.WETLAND.brush, spot, 16.0, SpellPhysics.WETLAND.amount, 12.0)
			await _ff(12.0)
			var sea := _seaward(spot)
			var from := spot.slerp(sea, 0.45)
			var id := world.add_bridge(from, from.slerp(sea, 1.0 / maxf(from.angle_to(sea) * data.radius / 32.0, 1.0)),
				SpellPhysics.BRIDGE.width_m, SpellPhysics.BRIDGE.duration)
			print("dyn-demo: bridge id %d" % id)
			await _ff(secs if secs > 0.0 else 60.0)
			look = from.slerp(sea, 0.3) if kind == "bridge" else spot
			if kind == "bridge":
				# From the shore, three-quarters along the bridge toward the sea.
				var far := from.slerp(sea, 1.0 / maxf(from.angle_to(sea) * data.radius / 32.0, 1.0))
				look = from.slerp(far, 0.45)
				look_heading = _heading_toward(from, far) + deg_to_rad(float(Shot.arg("heading", "30")))
		"fire":
			world.add_effect(WorldSim.Brush.LIFE, spot, 16.0, 0.8, 0.4)
			await _ff(4.0)
			var edge := spot.rotated(spot.cross(Vector3.UP).normalized(), 18.0 / data.radius)
			world.add_effect(WorldSim.Brush.LAVA, edge, 4.0, 0.15, 8.0)
			await _ff(secs if secs > 0.0 else 6.0, 12)


## A spot for the scene within ~120 m of the first oasis, on its cube face, away from the face edges.
func _pick() -> Vector3:
	var best := oasis
	var best_score := -INF
	var t := oasis.cross(Vector3.UP).normalized()
	var b := oasis.cross(t)
	var face := int(PlanetData.face_st(oasis).x)
	for i in 1500:
		var a := i * 0.618 * TAU
		var r := (25.0 + 120.0 * fmod(i * 0.381, 1.0)) / data.radius
		var d := (oasis + (t * cos(a) + b * sin(a)) * r).normalized()
		var f := PlanetData.face_st(d)
		var edge := minf(minf(f.y, 1.0 - f.y), minf(f.z, 1.0 - f.z)) * PlanetData.FACE_SIZE
		if int(f.x) != face or edge < 30.0:
			continue
		var h := data.height_at(d)
		var life := data.surface_at(d).g
		var sea := _seaward(d)
		var sea_m := d.angle_to(sea) * data.radius if sea != d else 999.0
		var score := -INF
		match kind:
			"soak", "fire":
				score = -absf(h - 7.0) - life * 20.0 - _slope(d) * 30.0 - absf(r * data.radius - 70.0) * 0.05 if h > 3.0 else -INF
			"gully":
				score = -absf(h - 20.0) - life * 10.0 - absf(_slope(d) - 0.25) * 30.0 if h > 10.0 else -INF
			"steam":
				score = -absf(h - 3.0) - absf(sea_m - 9.0) * 0.5 - life * 5.0 if h > 1.5 else -INF
			"marsh", "bridge":
				score = -absf(h - 1.5) - absf(sea_m - 16.0) * 0.4 - _slope(d) * 30.0 if h > 0.6 else -INF
		if score > best_score:
			best_score = score
			best = d
	return best


func _slope(d: Vector3) -> float:
	var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := d.cross(t)
	var e := 2.0 / data.radius
	var gx := data.height_at((d + t * e).normalized()) - data.height_at((d - t * e).normalized())
	var gy := data.height_at((d + b * e).normalized()) - data.height_at((d - b * e).normalized())
	return Vector2(gx, gy).length() / 4.0


## The nearest sea (below -1 m) within 40 m, or `d` itself when there is none.
func _seaward(d: Vector3) -> Vector3:
	var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
	for dist in range(6, 42, 3):
		for k in 16:
			var e := d.rotated(t.rotated(d, k * TAU / 16.0), dist / data.radius)
			if data.height_at(e) < -1.0:
				return e
	return d


## About `dist_m` downhill from `d`, following the steepest descent.
func _downhill(d: Vector3, dist_m: float) -> Vector3:
	var p := d
	for i in int(dist_m / 3.0):
		var t := p.cross(Vector3.UP if absf(p.y) < 0.95 else Vector3.RIGHT).normalized()
		var best := p
		for k in 12:
			var e := p.rotated(t.rotated(p, k * TAU / 12.0), 3.0 / data.radius)
			if data.height_at(e) < data.height_at(best):
				best = e
		p = best
	return p


## The camera heading (PlanetCamera: north turned about the up axis) that looks from `at` toward `toward`.
func _heading_toward(at: Vector3, toward: Vector3) -> float:
	var up := at.normalized()
	var ref := Vector3.UP if absf(up.y) < 0.98 else Vector3.FORWARD
	var north := (ref - up * ref.dot(up)).normalized()
	var t := (toward - up * toward.dot(up)).normalized()
	return north.signed_angle_to(t, up)
