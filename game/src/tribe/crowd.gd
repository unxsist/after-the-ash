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
const ATLAS := "res://assets/textures/villagers/villager_atlas.png"
const SHADER := preload("res://shaders/villagers/villager.gdshader")
const STRIDE := 20  # floats per instance: 12 transform + 4 colour + 4 custom
const BLEND := 0.25
const MAX_CLIPS := 32  # villager.gdshader clips[]
## M8: how far fingers, beads and earrings are drawn (meters) per quality preset, low to ultra.
const DETAIL_FAR: Array[float] = [18.0, 32.0, 55.0, 90.0]
## fade_away: glow rising (after lying down), then the dissolve into petals and light (seconds).
const FADE_GLOW := 1.4
const FADE_HOLD := 0.3
const FADE_DISSOLVE := 3.0
## appear_glow: rise, hold and decay of the shimmer (seconds) and its peak.
const SHIMMER := Vector3(0.35, 0.25, 1.4)
const SHIMMER_PEAK := 0.75

## Cloth dyes (palette indices in COLOR.r). The first eight are TribeDefs.BLOOM_PALETTE.
const DYES: Array[Color] = [
	Color(0.33, 0.45, 0.22),  # 0 moss
	Color(0.5, 0.66, 0.3),  # 1 leaf
	Color(0.94, 0.87, 0.7),  # 2 cream
	Color(0.78, 0.55, 0.24),  # 3 ochre
	Color(0.62, 0.36, 0.24),  # 4 clay
	Color(0.34, 0.24, 0.17),  # 5 bark
	Color(0.85, 0.66, 0.3),  # 6 gold
	Color(0.95, 0.78, 0.8),  # 7 blossom
	Color(0.22, 0.33, 0.16),  # 8 deep moss
	Color(0.62, 0.68, 0.5),  # 9 sage
	Color(0.92, 0.7, 0.24),  # 10 saffron
	Color(0.56, 0.26, 0.16),  # 11 rust
	Color(0.86, 0.78, 0.6),  # 12 undyed
	Color(0.17, 0.4, 0.44),  # 13 river teal (M8: an accent that reads against the green and the earth)
	Color(0.78, 0.42, 0.42),  # 14 rose clay
	Color(0.4, 0.56, 0.33),  # 15 fern
]
## Dye choices per variant for cloth slots A (main garment), B (top / second layer), C (sash, shawl,
## stole, accents) and D (apron, headwrap, sling). The named villagers wear NAMED_LOOKS instead.
const OUTFITS := {
	&"woman": [[1, 3, 4, 10, 14, 11, 0, 6, 15, 13], [2, 12, 2, 7, 12], [3, 6, 2, 4, 7, 11, 10, 13], [11, 4, 3, 14, 2, 10, 7, 13]],
	&"man": [[2, 12, 3, 4, 0, 13, 11], [2, 12, 12, 2, 9], [4, 11, 14, 3, 6, 13], [11, 0, 4, 6, 10, 13]],
	&"elder_woman": [[4, 3, 11, 14, 0, 6], [2, 12, 9], [2, 6, 12, 3, 10, 13], [4, 11, 0, 3, 7]],
	&"elder_man": [[0, 4, 11, 2, 3], [2, 12, 9, 2], [2, 12, 6, 3], [11, 4, 6]],
	&"girl": [[3, 10, 7, 14, 6, 1, 4, 13], [2, 12], [4, 0, 11, 2, 1], [7, 2, 10, 14, 11]],
	&"boy": [[1, 3, 10, 4, 0, 11], [2, 12], [4, 11, 3, 14], [11, 0, 10, 6]],
	&"keeper": [[2, 12], [2, 12, 2], [0, 8, 15, 0], [2, 12, 6]],
	&"gatherer": [[3, 10, 6, 11, 4], [2, 12, 9], [11, 4, 14, 3], [1, 0, 15, 11, 10, 13]],
	&"mother": [[1, 3, 10, 14, 4, 0, 13], [2, 12, 2], [3, 6, 10, 4], [11, 4, 14, 3, 6]],
	&"toddler": [[2, 12, 7, 10, 3], [2, 12], [3, 10, 6, 4], [2, 12]],
}
## M8: the named villagers always look the same, as in their portraits: dyes A-D, skin tone, hair tone (0 = as painted).
const NAMED_LOOKS := {
	&"ilu": {"dyes": [2, 2, 0, 12], "skin": 1.02, "hair": 0},
	&"oru": {"dyes": [2, 2, 10, 8], "skin": 0.82, "hair": 0},
	&"mimi": {"dyes": [2, 2, 10, 7], "skin": 1.08, "hair": 5},
	&"sela": {"dyes": [10, 2, 11, 2], "skin": 1.05, "hair": 5},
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
	var mmi: MultiMeshInstance3D
	var mm: MultiMesh
	var mat: ShaderMaterial
	var clips := {}  # StringName -> {index, start, frames, duration, speed, side}
	var parts: Array = []  # optional garments: [{name, p}]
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
		var room := mini(capacity, 8) if NAMED_LOOKS.has(vname) else capacity  # M8: there's only one of each
		v.mm.instance_count = room
		v.mm.visible_instance_count = 0
		v.buf.resize(room * STRIDE)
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


## A random outfit, skin and hair for a variant (COLOR packing, see villager.gdshader): four dyes, the
## optional garments it wears (villagers.json parts), and which garments use the second pattern set.
static func random_look(variant: StringName, rng: RandomNumberGenerator) -> Color:
	if NAMED_LOOKS.has(variant):
		var nl: Dictionary = NAMED_LOOKS[variant]
		var nd: Array = nl.dyes
		return Color(nd[0] + 16 * nd[1] + 256 * nd[2] + 4096 * nd[3], float(nl.skin) + 4.0 * float(nl.hair), 0.0, 0.25)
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
	flags |= _part_bits(variant, rng)
	var extra := _extra_bits
	# second pattern set per dye
	for k in 4:
		if rng.randf() < 0.45:
			flags |= 64 << k
	return Color(dyes[0] + 16 * dyes[1] + 256 * dyes[2] + 4096 * dyes[3] + 65536 * extra, skin + 4.0 * hair, 4.0 * flags, rng.randf())


static var _extra_bits := 0


## Picks the optional parts a person wears (villagers.json parts and groups: exactly one of each group). Returns the
## flag bits for parts 1-3 (8 << k = left off), and leaves the worn-bits for parts 4-11 in _extra_bits.
static func _part_bits(variant: StringName, rng: RandomNumberGenerator) -> int:
	var meta: Dictionary = _variant_meta(variant)
	var parts: Array = meta.get("parts", [])
	var worn := []
	worn.resize(parts.size())
	var in_group := {}
	for g: Array in meta.get("groups", []):
		var total := 0.0
		for k in g:
			total += float(parts[int(k) - 1].p)
			in_group[int(k)] = true
		var r := rng.randf() * total
		for k in g:
			r -= float(parts[int(k) - 1].p)
			if r <= 0.0:
				worn[int(k) - 1] = true
				break
	var flags := 0
	var extra := 0
	for k in parts.size():
		var on: bool = worn[k] == true if in_group.has(k + 1) else rng.randf() < float(parts[k].p)
		if k < 3:
			if not on:
				flags |= 8 << k
		elif on:
			extra |= 1 << (k - 3)
	_extra_bits = extra
	return flags


## A look saved before the villagers' optional parts 4-11 existed (or from a harness) wears none of them, which would
## leave people without hair. Give such a look a stable choice from its seed.
static func normalized_look(variant: StringName, look: Color) -> Color:
	if int(look.r + 0.5) >> 16 != 0 or NAMED_LOOKS.has(variant):
		return look
	var parts: Array = _variant_meta(variant).get("parts", [])
	if parts.size() <= 3:
		return look
	var rng := RandomNumberGenerator.new()
	rng.seed = int(fract(look.a) * 1000000.0) + 77
	_part_bits(variant, rng)
	if _extra_bits == 0:
		return look
	return Color(look.r + 65536.0 * _extra_bits, look.g, look.b, look.a)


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
	if _detail_quality != GameSettings.quality:
		_detail_quality = GameSettings.quality
		for v in _variants:
			v.mat.set_shader_parameter("detail_far", DETAIL_FAR[clampi(_detail_quality, 0, DETAIL_FAR.size() - 1)])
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
				buf[o + 13] = c.g + 64.0 * roundf(clampf(inst.weary, 0.0, 1.0) * 15.0)
				buf[o + 14] = c.b + 4096.0 * roundf(clampf(inst.fade, 0.0, 1.0) * 255.0)
				buf[o + 15] = clampf(c.a, 0.0, 0.999) + roundf(clampf(inst.glow, 0.0, 1.0) * 63.0)
				buf[o + 16] = inst.clip_a + 32 * inst.clip_b + 1024 * floorf(inst.phase_b * 512.0)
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
