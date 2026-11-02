class_name TargetMarker
extends Node3D
## The painted ring on the ground where a spell will land. Two decals project GPT-image art onto the
## terrain below (so the ring follows uneven ground): a ring of light with filigree marks that turns
## slowly, and a faint wash inside it. Both are tinted with the spell's colour and breathe gently;
## an invalid target turns them a dull ember-grey and stills them.
##
##   marker.set_spell(&"rain")        # tint and default radius from SpellDefs (spells and totems); &"" hides it
##   marker.set_radius(34.0)          # meters on the ground
##   marker.set_valid(ok)
##   marker.place(hit_point, hit_point.normalized())

const DIR := "res://assets/ui/spells/"
## Where the painted ring's centre line sits in its texture, as a fraction of the half-width
## (normalised by art/tools/spell_ui_assets.py). The wash fades out just inside it.
const RING_AT := 0.86
const WASH_SCALE := 0.93
## Rings smaller than this (a spring is 4 m) are drawn at this radius so they read from the sky.
const MIN_RADIUS := 6.0
const INVALID := Color(0.62, 0.34, 0.3)
## Glow strengths; kept low enough that the tint survives the tonemapper by day.
const RING_GLOW := 1.1
const WASH_GLOW := 0.45

var _ring: Decal
var _wash: Decal
var _id := &""
var _radius := 20.0
var _valid := true
var _tint := Color.WHITE
var _target_tint := Color.WHITE
var _spin := 0.0
var _life := 0.0
var _cull_mask := 0xFFFFF


func _ready() -> void:
	_ring = _decal("target_ring")
	_ring.emission_energy = RING_GLOW
	_wash = _decal("target_wash")
	_wash.emission_energy = WASH_GLOW
	_wash.albedo_mix = 0.3
	set_radius(_radius)
	visible = _id != &""


## A decal of GPT-image art: `file`.png (white, the painted light as alpha) tints the ground and
## `file`_glow.png (light on black) makes it glow.
func _decal(file: String) -> Decal:
	var d := Decal.new()
	if ResourceLoader.exists(DIR + file + ".png"):
		d.texture_albedo = load(DIR + file + ".png")
	if ResourceLoader.exists(DIR + file + "_glow.png"):
		d.texture_emission = load(DIR + file + "_glow.png")
	d.upper_fade = 0.35
	d.lower_fade = 0.35
	d.normal_fade = 0.15
	d.cull_mask = _cull_mask
	add_child(d)
	return d


## The spell whose ring to show; also sets its radius from SpellDefs. `&""` hides the marker.
func set_spell(id: StringName) -> void:
	_id = id
	visible = id != &""
	if not visible or not SpellDefs.has(id):
		return
	_target_tint = SpellDefs.color_of(id)
	if _tint == Color.WHITE:
		_tint = _target_tint
	set_radius(float(SpellDefs.def_of(id)["radius_m"]))
	_life = 0.0


func set_radius(m: float) -> void:
	_radius = maxf(m, MIN_RADIUS)
	if _ring == null:
		return
	var d := _radius * 2.0 / RING_AT
	# Tall enough to reach the ground over hills and hollows within the ring, not so tall that it
	# paints the hillside behind it.
	var h := clampf(_radius * 1.2, 14.0, 70.0)
	_ring.size = Vector3(d, h, d)
	_wash.size = Vector3(d * WASH_SCALE, h, d * WASH_SCALE)


func set_valid(ok: bool) -> void:
	_valid = ok


## Visual layers the ring paints on (all by default, so trees and rocks inside it are tinted too).
func set_cull_mask(mask: int) -> void:
	_cull_mask = mask
	if _ring:
		_ring.cull_mask = mask
		_wash.cull_mask = mask


## Lays the ring on the ground at `pos`, facing `up` (the local up, usually `pos.normalized()`).
func place(pos: Vector3, up: Vector3) -> void:
	var y := up.normalized()
	var ref := Vector3.FORWARD if absf(y.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x := ref.cross(y).normalized()
	global_transform = Transform3D(Basis(x, y, x.cross(y)), pos)


func _process(delta: float) -> void:
	if not visible or _ring == null:
		return
	_life += delta
	var target := _target_tint if _valid else INVALID
	_tint = _tint.lerp(target, 1.0 - exp(-delta * 10.0))
	# Turns slowly and breathes; stills when the target is invalid.
	_spin += delta * (0.16 if _valid else 0.03)
	var breath := sin(_life * 2.1) if _valid else 0.0
	var appear := smoothstep(0.0, 0.25, _life)
	_ring.rotation.y = _spin
	_wash.rotation.y = -_spin * 0.5
	_ring.scale = Vector3.ONE * (0.92 + 0.08 * appear) * (1.0 + breath * 0.012)
	_ring.modulate = Color(_tint, appear)
	_wash.modulate = Color(_tint, appear * (0.55 + breath * 0.12))
	_ring.emission_energy = RING_GLOW * (1.0 + breath * 0.18) * (1.0 if _valid else 0.5) * appear
	_wash.emission_energy = WASH_GLOW * (1.0 if _valid else 0.4) * appear
