class_name Crowd
extends Node3D
## Draws villagers with vertex animation textures: one MultiMesh per variant (villagers.json "order",
## which extends TribeDefs.VARIANTS), so a whole tribe costs one draw call per variant (plus shadows).
## The assets come from art/blender/villagers/build_villagers.py: villager_<variant>.glb (rest mesh),
## villager_<variant>_vat.exr and _nrm.png (positions and normals of every clip) and villagers.json (clip
## table, ground speeds, optional garments).
##
## Usage: setup(), then per villager spawn(variant) -> handle, set_xform(), play(clip, rate), set_look().
## Clips cross-fade over BLEND seconds. Playing "idle" picks one of the idle variants (IDLE_VARIANTS) per
## villager. Buffers are rebuilt and uploaded once per frame (hidden villagers are left out, so they
## cost nothing). See villager.gdshader for the per-instance packing.

const META := "res://assets/models/villagers/villagers.json"
const DIR := "res://assets/models/villagers/"
const ATLAS := "res://assets/textures/villagers/villager_atlas.png"
const SHADER := preload("res://shaders/villagers/villager.gdshader")
const STRIDE := 20  # floats per instance: 12 transform + 4 colour + 4 custom
const BLEND := 0.25

## Cloth dyes (palette indices in COLOR.r). The first eight are TribeDefs.BLOOM_PALETTE.
const DYES: Array[Color] = [
	Color(0.33, 0.45, 0.22),  # 0 moss
	Color(0.5, 0.66, 0.3),  # 1 leaf
	Color(0.9, 0.85, 0.72),  # 2 cream
	Color(0.78, 0.55, 0.24),  # 3 ochre
	Color(0.62, 0.36, 0.24),  # 4 clay
	Color(0.34, 0.24, 0.17),  # 5 bark
	Color(0.85, 0.66, 0.3),  # 6 gold
	Color(0.95, 0.78, 0.8),  # 7 blossom
	Color(0.22, 0.33, 0.16),  # 8 deep moss
	Color(0.62, 0.68, 0.5),  # 9 sage
	Color(0.92, 0.7, 0.24),  # 10 saffron
	Color(0.56, 0.26, 0.16),  # 11 rust
	Color(0.84, 0.78, 0.64),  # 12 undyed
	Color(0.46, 0.48, 0.24),  # 13 olive
	Color(0.74, 0.46, 0.4),  # 14 rose clay
	Color(0.4, 0.56, 0.33),  # 15 fern
]
## Dye choices per variant for cloth slots A (main garment), B (top / second layer), C (sash, shawl,
## stole, accents) and D (apron, headwrap, sling).
const OUTFITS := {
	&"woman": [[1, 3, 4, 10, 14, 11, 0, 6, 15], [2, 12, 2, 7, 12], [3, 6, 2, 4, 7, 11, 10], [11, 4, 3, 14, 2, 10, 7]],
	&"man": [[2, 12, 3, 4, 0, 13, 11], [2, 12, 12, 2, 9], [4, 11, 14, 3, 6], [11, 0, 4, 6, 10]],
	&"elder_woman": [[4, 3, 11, 14, 0, 6], [2, 12, 9], [2, 6, 12, 3, 10], [4, 11, 0, 3, 7]],
	&"elder_man": [[0, 4, 11, 2, 3], [2, 12, 9, 2], [2, 12, 6, 3], [11, 4, 6]],
	&"girl": [[3, 10, 7, 14, 6, 1, 4], [2, 12], [4, 0, 11, 2, 1], [7, 2, 10, 14, 11]],
	&"boy": [[1, 3, 10, 4, 0, 11], [2, 12], [4, 11, 3, 14], [11, 0, 10, 6]],
	&"keeper": [[2, 12], [2, 12, 2], [0, 8, 15, 0], [2, 12, 6]],
	&"gatherer": [[3, 10, 6, 11, 4], [2, 12, 9], [11, 4, 14, 3], [1, 0, 15, 11, 10]],
	&"mother": [[1, 3, 10, 14, 4, 0], [2, 12, 2], [3, 6, 10, 4], [11, 4, 14, 3, 6]],
	&"toddler": [[2, 12, 7, 10, 3], [2, 12], [3, 10, 6, 4], [2, 12]],
}
## Idle variants: "idle" plays one of these per villager (clip, weight). Toddlers point and reach instead.
const IDLE_VARIANTS := [[&"idle", 0.5], [&"talk", 0.3], [&"stretch", 0.2]]

var time := 0.0
var clock_running := true
## Where distances for the fade and the far readability boost are measured from (the player camera's
## position when left unset).
var view_origin := Vector3.ZERO
var follow_camera := true
var fps := 15.0
var clip_names: Array = []
## Variant names in drawing order (villagers.json "order").
var variant_names: Array[StringName] = []

var _variants: Array[Look] = []
var _by_name := {}
var _insts: Array[Inst] = []
var _meta := {}


class Look:
	var name: StringName
	var index: int
	var mmi: MultiMeshInstance3D
	var mm: MultiMesh
	var mat: ShaderMaterial
	var clips := {}  # StringName -> {index, start, frames, duration, speed, side}
	var parts: Array = []  # optional garments: [{name, p}]
	var exclusive: Array = []  # pairs of optional parts of which exactly one is shown
	var height := 1.7
	var buf := PackedFloat32Array()
	var members: Array[Inst] = []
	var layout_dirty := true  # someone appeared or vanished: re-pack every shown instance
	var any_dirty := true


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
	var slot := -1  # index in the variant's buffer while shown
	var dirty := true


func setup(capacity := 256) -> void:
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(META))
	_meta = meta
	fps = float(meta.fps)
	clip_names = meta.clips
	var atlas: Texture2D = load(ATLAS)
	var pal := PackedVector3Array()
	for c in DYES:
		var l := c.srgb_to_linear()
		pal.append(Vector3(l.r, l.g, l.b))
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
		v.parts = info.get("parts", [])
		v.exclusive = info.get("exclusive", [])
		var clip_table := PackedVector4Array()
		for i in clip_names.size():
			var cname: String = clip_names[i]
			var c: Dictionary = info.clips[cname]
			v.clips[StringName(cname)] = {"index": i, "start": int(c.start), "frames": int(c.frames),
				"duration": float(c.duration), "speed": float(c.speed), "side": float(c.get("side", 0.0))}
			clip_table.append(Vector4(float(c.start), float(c.frames), float(c.duration), 0.0))
		while clip_table.size() < 16:
			clip_table.append(Vector4(0, 1, 1, 0))
		var mesh := _load_mesh(DIR + "villager_%s.glb" % vname)
		mesh.custom_aabb = AABB(Vector3(-1.8, -0.4, -1.8), Vector3(3.6, 3.4, 3.6))
		v.mat = ShaderMaterial.new()
		v.mat.shader = SHADER
		v.mat.set_shader_parameter("vat", load(DIR + "villager_%s_vat.exr" % vname))
		v.mat.set_shader_parameter("vat_nrm", load(DIR + "villager_%s_nrm.png" % vname))
		v.mat.set_shader_parameter("atlas", atlas)
		v.mat.set_shader_parameter("frames_total", int(info.frames))
		v.mat.set_shader_parameter("clips", clip_table)
		v.mat.set_shader_parameter("palette", pal)
		v.mat.set_shader_parameter("height", v.height)
		v.mat.set_shader_parameter("blend_time", BLEND)
		mesh.surface_set_material(0, v.mat)
		v.mm = MultiMesh.new()
		v.mm.transform_format = MultiMesh.TRANSFORM_3D
		v.mm.use_colors = true
		v.mm.use_custom_data = true
		v.mm.mesh = mesh
		v.mm.instance_count = capacity
		v.mm.visible_instance_count = 0
		v.buf.resize(capacity * STRIDE)
		v.mmi = MultiMeshInstance3D.new()
		v.mmi.name = "Crowd_" + String(vname)
		v.mmi.multimesh = v.mm
		v.mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		v.mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		add_child(v.mmi)
		_variants.append(v)
		_by_name[vname] = v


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
	inst.variant.members.append(inst)
	_insts.append(inst)
	return _insts.size() - 1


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
	_insts[h].look = look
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
func appear(h: int, clip: StringName, rate := 1.0) -> void:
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
	var r := randf()
	for iv in IDLE_VARIANTS:
		if not inst.variant.clips.has(iv[0]):
			continue
		r -= float(iv[1])
		if r <= 0.0:
			return iv[0]
	return &"idle"


## Phase 0..1 of the playing clip.
func clip_phase(h: int) -> float:
	var inst := _insts[h]
	var c: Dictionary = inst.variant.clips[StringName(clip_names[inst.clip_a])]
	return fposmod((time - inst.t0) * inst.rate / c.duration, 1.0)


## Ground speed (m/s) the clip's feet match at playback rate 1 (0 for clips in place).
func clip_speed(variant: StringName, clip: StringName) -> float:
	return _by_name[variant].clips[clip].speed


## Sideways speed (m/s, toward the villager's right) the clip's feet match at playback rate 1: the ring
## dance travels round the fire. 0 for clips that don't travel sideways.
func clip_side(variant: StringName, clip: StringName) -> float:
	return float(_by_name[variant].clips[clip].get("side", 0.0))


func clip_duration(variant: StringName, clip: StringName) -> float:
	return _by_name[variant].clips[clip].duration


## Plays a clip, cross-fading from the current one. Re-playing the current clip only changes the rate
## (the phase stays continuous). phase < 0 keeps a random-looking phase.
func play(h: int, clip: StringName, rate := 1.0, phase := -1.0) -> void:
	var inst := _insts[h]
	var v := inst.variant
	if not v.clips.has(clip):
		clip = TribeDefs.CLIP_FALLBACK.get(clip, &"idle")  # a Milestone 6 clip that is not baked yet
	if clip == &"idle":
		if _is_idle_variant(StringName(clip_names[inst.clip_a])) and phase < 0.0:
			set_rate(h, rate)
			return
		clip = _pick_idle(inst)
	var ci: int = v.clips[clip].index
	if ci == inst.clip_a and phase < 0.0:
		set_rate(h, rate)
		return
	var old_dur: float = v.clips[StringName(clip_names[inst.clip_a])].duration
	inst.phase_b = fposmod((time - inst.t0) * inst.rate / old_dur, 1.0)
	inst.clip_b = inst.clip_a
	inst.clip_a = ci
	inst.rate = maxf(rate, 0.01)
	var dur: float = v.clips[clip].duration
	var ph := phase if phase >= 0.0 else randf()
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


## A random outfit, skin and hair for a variant (COLOR packing, see villager.gdshader): four dyes, the
## optional garments it wears (villagers.json parts), and which garments use the second pattern set.
static func random_look(variant: StringName, rng: RandomNumberGenerator) -> Color:
	var o: Array = OUTFITS.get(variant, OUTFITS[&"woman"])
	var dyes := []
	for k in 4:
		var choices: Array = o[mini(k, o.size() - 1)]
		var d: int = choices[rng.randi() % choices.size()]
		if k >= 2 and d == dyes[0]:
			d = choices[(choices.find(d) + 1) % choices.size()]
		dyes.append(d)
	var skin := rng.randf_range(0.85, 1.25)
	var elder := String(variant).begins_with("elder") or variant == &"keeper"
	var hair := float(rng.randi_range(0, 4) if elder else rng.randi_range(0, 9))
	var flags := 1 if rng.randf() < 0.15 and variant != &"keeper" else 0
	# optional garments (flag 8 << k leaves part k + 1 off), some pairs exclusive
	var meta: Dictionary = _variant_meta(variant)
	var parts: Array = meta.get("parts", [])
	for k in parts.size():
		if rng.randf() >= float(parts[k].p):
			flags |= 8 << k
	for pair in meta.get("exclusive", []):
		var a := int(pair[0]) - 1
		var b := int(pair[1]) - 1
		var a_on := flags & (8 << a) == 0
		var b_on := flags & (8 << b) == 0
		if a_on == b_on:
			# exactly one of the two: keep the first with its own odds
			var first := rng.randf() < float(parts[a].p) / maxf(float(parts[a].p) + float(parts[b].p), 0.01)
			flags = (flags & ~(8 << a) & ~(8 << b)) | ((8 << b) if first else (8 << a))
	# second pattern set per dye
	for k in 4:
		if rng.randf() < 0.45:
			flags |= 64 << k
	return Color(dyes[0] + 16 * dyes[1] + 256 * dyes[2] + 4096 * dyes[3], skin + 4.0 * hair, 4.0 * flags, rng.randf())


static var _meta_cache := {}


static func _variant_meta(variant: StringName) -> Dictionary:
	if _meta_cache.is_empty():
		_meta_cache = JSON.parse_string(FileAccess.get_file_as_string(META))
	return _meta_cache.variants.get(String(variant), {})


func _process(delta: float) -> void:
	if clock_running:
		time += delta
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
	for v in _variants:
		if v.layout_dirty:
			var n := 0
			for inst in v.members:
				if inst.shown and n < v.mm.instance_count:
					inst.slot = n
					inst.dirty = true
					n += 1
				else:
					inst.slot = -1
			v.mm.visible_instance_count = n
			v.layout_dirty = false
			v.any_dirty = true
		if v.any_dirty:
			var buf := v.buf
			for inst in v.members:
				if not inst.dirty or inst.slot < 0:
					continue
				inst.dirty = false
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
				buf[o + 13] = c.g
				buf[o + 14] = c.b
				buf[o + 15] = c.a
				buf[o + 16] = inst.clip_a + 16 * inst.clip_b + 256 * floorf(inst.phase_b * 512.0)
				buf[o + 17] = inst.t0
				buf[o + 18] = inst.rate
				buf[o + 19] = inst.blend_start
			RenderingServer.multimesh_set_buffer(v.mm.get_rid(), buf)
			v.any_dirty = false
		v.mat.set_shader_parameter("crowd_time", time)
		v.mat.set_shader_parameter("view_origin", view_origin)


## Distance fade and far readability boost (meters from view_origin).
func set_view_range(fade_start: float, fade_end: float, far_boost := 0.6) -> void:
	for v in _variants:
		v.mat.set_shader_parameter("fade_start", fade_start)
		v.mat.set_shader_parameter("fade_end", fade_end)
		v.mat.set_shader_parameter("far_boost", far_boost)
