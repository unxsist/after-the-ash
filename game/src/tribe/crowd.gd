class_name Crowd
extends Node3D
## Draws villagers skinned on the GPU from bone columns: one MultiMesh per variant (villagers.json "order", which
## extends TribeDefs.VARIANTS) and distance band (near: the full model; far: a decimated copy), so a whole tribe
## costs two draw calls per variant (plus shadows). The people are Meshy models (since 2026-11-07) built by
## art/blender/villagers/meshy_villager.py: villager_<variant>.glb and _far.glb (rest mesh, bone indices and
## weights), villager_<variant>_vat.exr (every clip's bone transforms), tex/<model>_albedo.jpg (colour layers: the
## model's own and its garments recoloured) and _normal.png, and villagers.json (clip table, ground speeds, layers).
##
## Usage: setup(), then per villager spawn(variant) -> handle, set_xform(), play(clip, rate), set_look().
## Clips cross-fade over BLEND seconds. Playing "idle" picks one of the idle variants (IDLE_VARIANTS) per
## villager. Once-clips ("lie") play once from the start and hold their last pose. Buffers are rebuilt and
## uploaded once per frame (hidden villagers are left out, so they cost nothing). See villager.gdshader
## for the per-instance packing.
##
## Milestone 6 effects: fade_away(h) (lie down, glow, dissolve into petals and light, then hidden and
## faded_away(h)), set_weary(h, amount) (a tired, greyed tint), appear_glow(h) (a short shimmer for a birth
## or an arrival). Effects run on the crowd clock, so they pause with it.

## A villager finished passing away (fade_away): it is hidden now, and its handle can be shown again with appear().
signal faded_away(h: int)

const META := "res://assets/models/villagers/villagers.json"
const DIR := "res://assets/models/villagers/"
const TEX := "res://assets/models/villagers/tex/"
## The props (tools, loads, staffs) keep the villager atlas.
const ATLAS := "res://assets/textures/villagers/villager_atlas.png"
const SHADER := preload("res://shaders/villagers/villager.gdshader")
const STRIDE := 20  # floats per instance: 12 transform + 4 colour + 4 custom
const BLEND := 0.25
const MAX_CLIPS := 32  # villager.gdshader clips[]
## M8: how far fine detail is drawn (meters) per quality preset, low to ultra.
const DETAIL_FAR: Array[float] = [18.0, 32.0, 55.0, 90.0]
## Distance bands: within FAR_DIST of the camera (meters, per quality preset, low to ultra) people are drawn with
## their full model, out to FARTHEST_DIST with the far version (a fifth of the triangles), beyond it with the farthest
## (about 1k triangles). FAR_HYSTERESIS keeps them from flickering between two. Shadows always come from the farthest
## version (a shadows-only copy of each band): every shadow cascade and the fire's light draw the whole crowd again,
## so that is where triangles cost most.
const FAR_DIST: Array[float] = [9.0, 13.0, 18.0, 26.0]
const FARTHEST_DIST: Array[float] = [26.0, 34.0, 45.0, 60.0]
const FAR_HYSTERESIS := 1.5
const BAND_SUFFIX: Array[String] = ["", "_far", "_far2"]
## fade_away: glow rising (after lying down), then the dissolve into petals and light (seconds).
const FADE_GLOW := 1.4
const FADE_HOLD := 0.3
const FADE_DISSOLVE := 3.0
## appear_glow: rise, hold and decay of the shimmer (seconds) and its peak.
const SHIMMER := Vector3(0.35, 0.25, 1.4)
const SHIMMER_PEAK := 0.75

## M8: the named villagers always look the same, as in their portraits: colour layer, skin tone, hair tone (0 = as
## painted). Their models are their own (villagers.json).
const NAMED_LOOKS := {
	&"ilu": {"layer": 0, "skin": 1.0, "hair": 0},
	&"oru": {"layer": 0, "skin": 1.0, "hair": 0},
	&"mimi": {"layer": 0, "skin": 1.0, "hair": 0},
	&"sela": {"layer": 0, "skin": 1.0, "hair": 0},
	&"nahla": {"layer": 0, "skin": 1.0, "hair": 0},
}
## The Tide tribe's faded indigo (Nahla's children wear it): the colour layer named "tide" of the girl and the boy.
const TIDE_LAYER := 3
## Idle variants: "idle" plays one of these per villager (clip, weight). Toddlers point and reach instead.
const IDLE_VARIANTS := [[&"idle", 0.5], [&"talk", 0.3], [&"stretch", 0.2]]

var time := 0.0
var clock_running := true
## Where distances for the fade and the far readability boost are measured from (the player camera's
## position when left unset).
var view_origin := Vector3.ZERO
var follow_camera := true
## Dev (perf_matrix): >= 0 replaces FAR_DIST and FARTHEST_DIST; shadows off for the whole crowd.
var far_override := -1.0
var shadows := true:
	set(on):
		shadows = on
		for v in _variants:
			for b in v.bands:
				if b.shadow_mmi:
					b.shadow_mmi.visible = on
var fps := 15.0
## False: "idle" is always the plain idle clip (line-ups for screenshots).
var idle_variety := true
var clip_names: Array = []
## Variant names in drawing order (villagers.json "order").
var variant_names: Array[StringName] = []

var _variants: Array[Look] = []
var _by_name := {}
var _insts: Array[Inst] = []
var _meta := {}
var _fx_running: Array[Inst] = []  # instances with a fade or a shimmer under way
var _detail_quality := -1
var _fx: FadeFx


class Look:
	var name: StringName
	var index: int
	var bands: Array[Band] = []  # near, far, farthest (the ones the variant has)
	var mat: ShaderMaterial
	var layers: Array = [0]  # the colour layers this variant may wear
	var clips := {}  # StringName -> {index, start, frames, duration, speed, side}
	var height := 1.7
	var members: Array[Inst] = []
	var layout_dirty := true  # someone appeared or vanished: re-pack every shown instance
	var any_dirty := true


class Band:
	var mm: MultiMesh
	var mmi: MultiMeshInstance3D
	var buf := PackedFloat32Array()
	var shadow_mm: MultiMesh  # the same people as the farthest mesh, shadows only
	var shadow_mmi: MultiMeshInstance3D
	var dirty := false


class Inst:
	var variant: Look
	var xform := Transform3D()
	var clip_a := 0
	var clip_b := 0
	var t0 := 0.0
	var rate := 1.0
	var blend_start := -100.0
	var phase_b := 0.0
	var look := Color(0, 1, 0, 0)
	var shown := true
	var slot := -1  # index in its band's buffer while shown
	var band := 0  # 0 near, 1 far, 2 farthest
	var dirty := true
	var handle := -1
	# Milestone 6 effects (packed into COLOR at upload, see villager.gdshader)
	var weary := 0.0
	var fade := 0.0
	var glow := 0.0
	var fading := false  # fade_away under way: play() is ignored
	var fade_t0 := 0.0  # crowd time the glow starts (after lying down)
	var shimmer_t0 := -100.0


func setup(capacity := 256) -> void:
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(META))
	_meta = meta
	fps = float(meta.fps)
	clip_names = meta.clips
	var atlas: Texture2D = load(ATLAS)
	var order: Array = meta.get("order", TribeDefs.VARIANTS)
	for vn in order:
		var vname := StringName(vn)
		if not meta.variants.has(String(vname)):
			continue
		variant_names.append(vname)
		var info: Dictionary = meta.variants[String(vname)]
		var v := Look.new()
		v.name = vname
		v.index = _variants.size()
		v.height = float(info.height)
		v.layers = info.get("layers", [0])
		var clip_table := PackedVector4Array()
		for i in mini(clip_names.size(), MAX_CLIPS):
			var cname: String = clip_names[i]
			if not info.clips.has(cname):
				clip_table.append(Vector4(0, 1, 1, 0))  # this variant goes without (play() falls back)
				continue
			var c: Dictionary = info.clips[cname]
			var once := bool(c.get("once", false))
			v.clips[StringName(cname)] = {"index": i, "start": int(c.start), "frames": int(c.frames),
				"duration": float(c.duration), "speed": float(c.speed), "side": float(c.get("side", 0.0)),
				"once": once}
			clip_table.append(Vector4(float(c.start), float(c.frames), float(c.duration), 1.0 if once else 0.0))
		while clip_table.size() < MAX_CLIPS:
			clip_table.append(Vector4(0, 1, 1, 0))
		var model: String = info.get("tex", info.get("model", String(vname)))
		v.mat = ShaderMaterial.new()
		v.mat.shader = SHADER
		v.mat.set_shader_parameter("vat", load(DIR + "villager_%s_vat.exr" % vname))
		v.mat.set_shader_parameter("albedo", load(TEX + "%s_albedo.jpg" % model))
		v.mat.set_shader_parameter("normal_tex", load(TEX + "%s_normal.webp" % model))
		v.mat.set_shader_parameter("atlas", atlas)
		v.mat.set_shader_parameter("frames_total", int(info.frames))
		v.mat.set_shader_parameter("clips", clip_table)
		v.mat.set_shader_parameter("height", v.height)
		v.mat.set_shader_parameter("blend_time", BLEND)
		var room := mini(capacity, 8) if NAMED_LOOKS.has(vname) else capacity  # M8: there's only one of each
		var meshes: Array[ArrayMesh] = []
		for suffix in BAND_SUFFIX:
			var path := DIR + "villager_%s%s.glb" % [vname, suffix]
			if ResourceLoader.exists(path):
				meshes.append(_load_mesh(path))
		for mesh in meshes:
			mesh.custom_aabb = AABB(Vector3(-1.8, -0.4, -1.8), Vector3(3.6, 3.4, 3.6))
			for si in mesh.get_surface_count():
				mesh.surface_set_material(si, v.mat)
		for k in meshes.size():
			var band := Band.new()
			band.mm = _multimesh(meshes[k], room)
			band.mmi = _band_node(band.mm, "Crowd_%s%s" % [vname, BAND_SUFFIX[k]])
			band.buf.resize(room * STRIDE)
			if meshes.size() > 1:
				band.mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				band.shadow_mm = _multimesh(meshes[meshes.size() - 1], room)
				band.shadow_mmi = _band_node(band.shadow_mm, "Crowd_%s%s_shadow" % [vname, BAND_SUFFIX[k]])
				band.shadow_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			v.bands.append(band)
		_variants.append(v)
		_by_name[vname] = v


func _multimesh(mesh: ArrayMesh, room: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = room
	mm.visible_instance_count = 0
	return mm


func _band_node(mm: MultiMesh, node_name: String) -> MultiMeshInstance3D:
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mmi)
	return mmi


static func _load_mesh(path: String) -> ArrayMesh:
	var node: Node = (load(path) as PackedScene).instantiate()
	var mi: MeshInstance3D = node.find_children("*", "MeshInstance3D", true, false)[0]
	var mesh: ArrayMesh = mi.mesh.duplicate()
	node.free()
	return mesh


func has_clip(variant: StringName, clip: StringName) -> bool:
	return _by_name.has(variant) and _by_name[variant].clips.has(clip)


func has_variant(variant: StringName) -> bool:
	return _by_name.has(variant)


## Adds a villager (hidden until it gets a transform). Returns its handle.
func spawn(variant: StringName) -> int:
	var inst := Inst.new()
	inst.variant = _by_name[variant]
	inst.t0 = time - randf() * 4.0
	inst.blend_start = -100.0
	inst.handle = _insts.size()
	inst.variant.members.append(inst)
	inst.variant.layout_dirty = true  # spawned after the first frame (a birth, a wanderer): re-pack
	_insts.append(inst)
	return inst.handle


func count() -> int:
	return _insts.size()


func set_xform(h: int, t: Transform3D) -> void:
	var inst := _insts[h]
	inst.xform = t
	inst.dirty = true
	inst.variant.any_dirty = true


func set_shown(h: int, shown: bool) -> void:
	var inst := _insts[h]
	if inst.shown != shown:
		inst.shown = shown
		inst.variant.layout_dirty = true


func is_shown(h: int) -> bool:
	return _insts[h].shown


func set_look(h: int, look: Color) -> void:
	_insts[h].look = normalized_look(_insts[h].variant.name, look)
	_touch(_insts[h])


func set_load(h: int, load_id: int) -> void:
	var c := _insts[h].look
	var flags := floori(c.b / 4.0)
	c.b = load_id + flags * 4
	_insts[h].look = c
	_touch(_insts[h])


## Look flags (COLOR.b, see villager.gdshader): 1 = no flowers, 2 = dissolving away, 4 = dissolving in,
## 8 / 16 / 32 = optional garment 1 / 2 / 3 left off, 64 / 128 / 256 / 512 = second pattern set for dye A-D.
func set_flag(h: int, flag: int, on: bool) -> void:
	var c := _insts[h].look
	var load_id := int(c.b) % 4
	var flags := floori(c.b / 4.0)
	flags = (flags | flag) if on else (flags & ~flag)
	c.b = load_id + flags * 4
	_insts[h].look = c
	_touch(_insts[h])


## Dissolves a villager away over 0.6 s (playing `clip`), e.g. stepping into a hut; hide it afterwards.
func vanish(h: int, clip := &"idle") -> void:
	set_flag(h, 4, false)
	set_flag(h, 2, true)
	play(h, clip, 1.0)


## Shows a villager and dissolves it in over 0.6 s while it starts `clip`; clear flag 4 afterwards.
## Also brings back a villager that has faded away.
func appear(h: int, clip: StringName, rate := 1.0) -> void:
	_end_fade(_insts[h])
	set_flag(h, 2, false)
	set_flag(h, 4, true)
	set_shown(h, true)
	play(h, clip, rate, 0.0)


func current_clip(h: int) -> StringName:
	var c := StringName(clip_names[_insts[h].clip_a])
	return &"idle" if _is_idle_variant(c) else c


func _is_idle_variant(c: StringName) -> bool:
	for iv in IDLE_VARIANTS:
		if iv[0] == c:
			return true
	return false


## The idle variant this villager plays next (a fresh pick each time it starts idling).
func _pick_idle(inst: Inst) -> StringName:
	if not idle_variety:
		return &"idle"
	var r := randf()
	for iv in IDLE_VARIANTS:
		if not inst.variant.clips.has(iv[0]):
			continue
		r -= float(iv[1])
		if r <= 0.0:
			return iv[0]
	return &"idle"


## Phase 0..1 of the playing clip (once-clips stay at 1 when done).
func clip_phase(h: int) -> float:
	var inst := _insts[h]
	var c: Dictionary = inst.variant.clips[StringName(clip_names[inst.clip_a])]
	var ph: float = (time - inst.t0) * inst.rate / c.duration
	return clampf(ph, 0.0, 1.0) if c.once else fposmod(ph, 1.0)


## True for clips that play once and hold their last pose ("lie").
func clip_once(variant: StringName, clip: StringName) -> bool:
	return _by_name.has(variant) and _by_name[variant].clips.has(clip) and _by_name[variant].clips[clip].once


## Ground speed (m/s) the clip's feet match at playback rate 1 (0 for clips in place).
func clip_speed(variant: StringName, clip: StringName) -> float:
	return _by_name[variant].clips[clip].speed


## Sideways speed (m/s, toward the villager's right) the clip's feet match at playback rate 1: the ring
## dance travels round the fire. 0 for clips that don't travel sideways.
func clip_side(variant: StringName, clip: StringName) -> float:
	return float(_by_name[variant].clips[clip].get("side", 0.0))


## Where the build clip's stake stands in the villager's own frame (its top; the villager faces +Z): put a
## builder so this lands on the post being driven. Zero for variants without the clip.
func stake_offset(variant: StringName) -> Vector3:
	var s: Array = _meta.get("variants", {}).get(String(variant), {}).get("stake", [])
	return Vector3(s[0], s[1], s[2]) if s.size() == 3 else Vector3.ZERO


func clip_duration(variant: StringName, clip: StringName) -> float:
	return _by_name[variant].clips[clip].duration


## Plays a clip, cross-fading from the current one. Re-playing the current clip only changes the rate
## (the phase stays continuous). phase < 0 keeps a random-looking phase (once-clips start at 0). Ignored
## while the villager fades away.
func play(h: int, clip: StringName, rate := 1.0, phase := -1.0) -> void:
	var inst := _insts[h]
	if inst.fading:
		return
	_play(inst, clip, rate, phase)


func _play(inst: Inst, clip: StringName, rate: float, phase: float) -> void:
	var h := inst.handle
	var v := inst.variant
	if not v.clips.has(clip):
		clip = TribeDefs.CLIP_FALLBACK.get(clip, &"idle")  # a clip this variant goes without
	if clip == &"idle":
		if _is_idle_variant(StringName(clip_names[inst.clip_a])) and phase < 0.0:
			set_rate(h, rate)
			return
		clip = _pick_idle(inst)
	var ci: int = v.clips[clip].index
	if ci == inst.clip_a and phase < 0.0:
		set_rate(h, rate)
		return
	var old: Dictionary = v.clips[StringName(clip_names[inst.clip_a])]
	var old_ph: float = (time - inst.t0) * inst.rate / old.duration
	inst.phase_b = clampf(old_ph, 0.0, 0.998) if old.once else fposmod(old_ph, 1.0)
	inst.clip_b = inst.clip_a
	inst.clip_a = ci
	inst.rate = maxf(rate, 0.01)
	var dur: float = v.clips[clip].duration
	var ph := phase if phase >= 0.0 else (0.0 if v.clips[clip].once else randf())
	inst.t0 = time - ph * dur / inst.rate
	inst.blend_start = time
	_touch(inst)


## Ends every running cross-fade at once (stills, tests).
func settle() -> void:
	for inst in _insts:
		inst.blend_start = -100.0
		_touch(inst)


## Changes the playback rate keeping the phase continuous.
func set_rate(h: int, rate: float) -> void:
	var inst := _insts[h]
	rate = maxf(rate, 0.01)
	if absf(rate - inst.rate) < inst.rate * 0.01:
		return  # under 1%: not worth a phase shift (and an upload)
	inst.t0 = time - (time - inst.t0) * inst.rate / rate
	inst.rate = rate
	_touch(inst)


## A random look for a variant (COLOR packing, see villager.gdshader): one of its colour layers (the model's own
## clothes or a recolour), a skin tone and a hair tone.
static func random_look(variant: StringName, rng: RandomNumberGenerator) -> Color:
	var layers: Array = _variant_meta(variant).get("layers", [0])
	if NAMED_LOOKS.has(variant):
		var nl: Dictionary = NAMED_LOOKS[variant]
		return Color(float(nl.layer), float(nl.skin) + 4.0 * float(nl.hair), 0.0, 0.25)
	var layer: int = layers[rng.randi() % layers.size()]
	var skin := rng.randf_range(0.85, 1.2)
	var elder := String(variant).begins_with("elder") or variant == &"keeper"
	var hair := float(rng.randi_range(0, 2) if elder else rng.randi_range(0, 6))
	return Color(layer, skin + 4.0 * hair, 0.0, rng.randf())


## A look saved before the Meshy villagers (COLOR.r held four dyes then) gets one of the variant's colour layers,
## a stable choice from its seed.
static func normalized_look(variant: StringName, look: Color) -> Color:
	var meta: Dictionary = _variant_meta(variant)
	var n := int(meta.get("n_layers", 1))
	var r := int(look.r + 0.5)
	if r >= 0 and r < n and absf(look.r - r) < 0.01:
		return look
	var layers: Array = meta.get("layers", [0])
	return Color(float(layers[int(fract(look.a) * 1000003.0) % layers.size()]), look.g, look.b, look.a)


static func fract(x: float) -> float:
	return x - floorf(x)


static var _meta_cache := {}


static func _variant_meta(variant: StringName) -> Dictionary:
	if _meta_cache.is_empty():
		_meta_cache = JSON.parse_string(FileAccess.get_file_as_string(META))
	return _meta_cache.variants.get(String(variant), {})


func _process(delta: float) -> void:
	if clock_running:
		time += delta
	if not _fx_running.is_empty():
		_update_fx()
	if follow_camera:
		var cam := get_viewport().get_camera_3d()
		if cam:
			view_origin = cam.global_position
	flush()


func _touch(inst: Inst) -> void:
	inst.dirty = true
	inst.variant.any_dirty = true


## Uploads what changed this frame (only shown instances are packed, so hidden ones cost nothing),
## and the clock.
func flush() -> void:
	var q := clampi(GameSettings.quality, 0, DETAIL_FAR.size() - 1)
	if _detail_quality != GameSettings.quality:
		_detail_quality = GameSettings.quality
		for v in _variants:
			v.mat.set_shader_parameter("detail_far", DETAIL_FAR[q])
	var limits := [FAR_DIST[q], FARTHEST_DIST[q]]
	if far_override >= 0.0:
		limits = [far_override, far_override]
	for v in _variants:
		var nb := v.bands.size()
		if nb > 1:
			# which band each person is in now (with some hysteresis): a change re-packs the variant's bands
			for inst in v.members:
				if not inst.shown:
					continue
				var d := inst.xform.origin.distance_to(view_origin)
				var band := 0
				for k in nb - 1:
					var lim: float = limits[mini(k, 1)] + (-FAR_HYSTERESIS if inst.band > k else FAR_HYSTERESIS)
					if d > lim:
						band = k + 1
				if band != inst.band:
					inst.band = band
					v.layout_dirty = true
		if v.layout_dirty:
			var counts := []
			counts.resize(nb)
			counts.fill(0)
			for inst in v.members:
				if not inst.shown:
					inst.slot = -1
					continue
				var k := mini(inst.band, nb - 1)
				inst.slot = counts[k] if counts[k] < v.bands[k].mm.instance_count else -1
				counts[k] += 1
				inst.dirty = true
			for k in nb:
				var band := v.bands[k]
				band.mm.visible_instance_count = mini(counts[k], band.mm.instance_count)
				if band.shadow_mm:
					band.shadow_mm.visible_instance_count = band.mm.visible_instance_count
			v.layout_dirty = false
			v.any_dirty = true
		if v.any_dirty:
			for inst in v.members:
				if not inst.dirty or inst.slot < 0:
					continue
				inst.dirty = false
				var band := v.bands[mini(inst.band, nb - 1)]
				band.dirty = true
				var buf := band.buf
				var o := inst.slot * STRIDE
				var b := inst.xform.basis
				var p := inst.xform.origin
				buf[o] = b.x.x
				buf[o + 1] = b.y.x
				buf[o + 2] = b.z.x
				buf[o + 3] = p.x
				buf[o + 4] = b.x.y
				buf[o + 5] = b.y.y
				buf[o + 6] = b.z.y
				buf[o + 7] = p.y
				buf[o + 8] = b.x.z
				buf[o + 9] = b.y.z
				buf[o + 10] = b.z.z
				buf[o + 11] = p.z
				var c := inst.look
				buf[o + 12] = c.r
				buf[o + 13] = c.g + 64.0 * roundf(clampf(inst.weary, 0.0, 1.0) * 15.0)
				buf[o + 14] = c.b + 4096.0 * roundf(clampf(inst.fade, 0.0, 1.0) * 255.0)
				buf[o + 15] = clampf(c.a, 0.0, 0.999) + roundf(clampf(inst.glow, 0.0, 1.0) * 63.0)
				buf[o + 16] = inst.clip_a + 32 * inst.clip_b + 1024 * floorf(inst.phase_b * 512.0)
				buf[o + 17] = inst.t0
				buf[o + 18] = inst.rate
				buf[o + 19] = inst.blend_start
			for band in v.bands:
				if band.dirty:
					band.dirty = false
					RenderingServer.multimesh_set_buffer(band.mm.get_rid(), band.buf)
					if band.shadow_mm:
						RenderingServer.multimesh_set_buffer(band.shadow_mm.get_rid(), band.buf)
			v.any_dirty = false
		v.mat.set_shader_parameter("crowd_time", time)
		v.mat.set_shader_parameter("view_origin", view_origin)


## Distance fade and far readability boost (meters from view_origin).
func set_view_range(fade_start: float, fade_end: float, far_boost := 0.6) -> void:
	for v in _variants:
		v.mat.set_shader_parameter("fade_start", fade_start)
		v.mat.set_shader_parameter("fade_end", fade_end)
		v.mat.set_shader_parameter("far_boost", far_boost)


# --- Milestone 6: passing away, weariness, arrivals --------------------------------------------------

## A villager passes away, bloodless and gentle: it lies down on its side (if it isn't lying already and has
## the clip), its body brightens to a soft warm glow, then breaks into petals and motes of light that rise
## and drift away. Afterwards it is hidden and faded_away(h) is emitted. Returns the time it takes (crowd
## seconds). play() is ignored meanwhile; appear() brings the handle back (e.g. for a newborn).
func fade_away(h: int, lie_first := true) -> float:
	var inst := _insts[h]
	if inst.fading:
		return maxf(inst.fade_t0 + FADE_GLOW + FADE_HOLD + FADE_DISSOLVE - time, 0.0)
	if not inst.shown:
		_finish_fade.call_deferred(inst)
		return 0.0
	var lie := 0.0
	var v := inst.variant
	if lie_first and v.clips.has(&"lie") and current_clip(h) != &"lie":
		_play(inst, &"lie", 1.0, 0.0)
		lie = float(v.clips[&"lie"].duration) * 0.92
	inst.fading = true
	inst.fade_t0 = time + lie
	inst.fade = 0.0
	if not _fx_running.has(inst):
		_fx_running.append(inst)
	return lie + FADE_GLOW + FADE_HOLD + FADE_DISSOLVE


func is_fading(h: int) -> bool:
	return _insts[h].fading


## How tired a villager looks (thirst, hunger): 0 = well, 1 = exhausted (greyed, dimmer, less rim light).
func set_weary(h: int, amount: float) -> void:
	var inst := _insts[h]
	amount = clampf(amount, 0.0, 1.0)
	if absf(amount - inst.weary) < 0.5 / 15.0 and amount != 0.0:
		return  # below the packing's resolution
	inst.weary = amount
	_touch(inst)


## A short soft glow and a few motes of light: a child is born, a wanderer arrives.
func appear_glow(h: int) -> void:
	var inst := _insts[h]
	inst.shimmer_t0 = time
	if not _fx_running.has(inst):
		_fx_running.append(inst)
	_burst(FadeFx.Kind.SHIMMER, inst, Vector3(0.0, inst.variant.height * 0.42, 0.0))


func _update_fx() -> void:
	var done: Array[Inst] = []
	for inst in _fx_running:
		var glow := 0.0
		var busy := false
		var since := time - inst.shimmer_t0
		var total := SHIMMER.x + SHIMMER.y + SHIMMER.z
		if since >= 0.0 and since < total:
			busy = true
			if since < SHIMMER.x:
				glow = SHIMMER_PEAK * smoothstep(0.0, SHIMMER.x, since)
			elif since < SHIMMER.x + SHIMMER.y:
				glow = SHIMMER_PEAK
			else:
				glow = SHIMMER_PEAK * (1.0 - smoothstep(0.0, SHIMMER.z, since - SHIMMER.x - SHIMMER.y))
		var fade := 0.0
		if inst.fading:
			busy = true
			var t := time - inst.fade_t0
			glow = maxf(glow, smoothstep(0.0, FADE_GLOW, t))
			var d := t - FADE_GLOW - FADE_HOLD
			if d >= 0.0 and inst.fade == 0.0:
				# the body starts to break up: petals and light rise from where it lies
				var lying := current_clip(inst.handle) == &"lie"
				var h := inst.variant.height
				_burst(FadeFx.Kind.PASSING, inst, Vector3(0.3 * h, 0.18, 0.0) if lying else Vector3(0.0, 0.45 * h, 0.0))
			fade = clampf(d / FADE_DISSOLVE, 0.0, 1.0) if d >= 0.0 else 0.0
			if d >= 0.0:
				fade = maxf(fade, 1.0 / 255.0)
			if d >= FADE_DISSOLVE:
				done.append(inst)
		if not busy:
			glow = 0.0
		if glow != inst.glow or fade != inst.fade:
			inst.glow = glow
			inst.fade = fade
			_touch(inst)
		if not busy and not inst.fading:
			done.append(inst)
	for inst in done:
		if inst.fading:
			_finish_fade(inst)
		else:
			_fx_running.erase(inst)


func _finish_fade(inst: Inst) -> void:
	_end_fade(inst)
	set_shown(inst.handle, false)
	faded_away.emit(inst.handle)


func _end_fade(inst: Inst) -> void:
	inst.fading = false
	inst.fade = 0.0
	inst.glow = 0.0
	inst.shimmer_t0 = -100.0
	_fx_running.erase(inst)
	_touch(inst)


func _burst(kind: FadeFx.Kind, inst: Inst, offset: Vector3) -> void:
	if not inst.shown or not is_inside_tree():
		return
	if _fx == null:
		_fx = FadeFx.new()
		_fx.name = "FadeFx"
		add_child(_fx)
	_fx.burst(kind, inst.xform, offset)
