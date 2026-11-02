extends Node3D
## Where Liora was sent: a small ring of light painted on the ground (a decal, so it follows the
## slope) that blooms open and fades. Its size follows the camera's
## distance so it reads from the village view and from high above alike.

const Kit := preload("res://src/ui/hud/hud_kit.gd")

const LIFE := 1.6
const TINT := Color(1.0, 0.86, 0.55)

var _ring: Decal
var _age := LIFE
var _radius := 3.0


func _init() -> void:
	_ring = Decal.new()
	_ring.texture_albedo = Kit.hud_tex("walk_ring.png")
	_ring.texture_emission = Kit.hud_tex("walk_ring_glow.png")
	_ring.emission_energy = 2.0
	_ring.albedo_mix = 0.4
	_ring.upper_fade = 0.3
	_ring.lower_fade = 0.3
	_ring.normal_fade = 0.15
	add_child(_ring)
	visible = false


func ping(pos: Vector3) -> void:
	var up := pos.normalized() if pos.length() > 1.0 else Vector3.UP
	var ref := Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x := up.cross(ref).normalized()
	transform = Transform3D(Basis(x, up, x.cross(up).normalized()), pos)
	var cam := Kit.camera()
	var dist := cam.global_position.distance_to(pos) if cam else 80.0
	_radius = clampf(dist * 0.035, 2.5, 18.0)
	_age = 0.0 if not Kit.quick() else LIFE * 0.3
	visible = true
	_update()


func _process(delta: float) -> void:
	if not visible:
		return
	# Screenshots take seconds per frame: the ring stays open there.
	_age += 0.0 if Kit.quick() else delta
	if _age >= LIFE:
		visible = false
		return
	_update()


func _update() -> void:
	var t := _age / LIFE
	# Opens quickly, then lingers and fades.
	var open := 1.0 - pow(1.0 - minf(t * 3.0, 1.0), 3.0)
	var r := _radius * lerpf(0.45, 1.0, open)
	_ring.size = Vector3(r * 2.0, maxf(r, 6.0), r * 2.0)
	_ring.modulate = Color(TINT, (1.0 - smoothstep(0.35, 1.0, t)) * minf(t * 10.0, 1.0))
	_ring.rotation.y = t * 0.6
