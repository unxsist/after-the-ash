extends Control
## World markers (art/mockups/hud5_a.png): each one is a column of light in the world (beacon.gd),
## a luminous leaf glyph floating at its top with the label beneath, and, when the spot is off screen
## or behind the camera, a slender gold arrow at the screen edge pointing the way, with the label.

const Kit := preload("res://src/ui/hud/hud_kit.gd")
const Beacon := preload("res://src/ui/hud/beacon.gd")

## Arrows keep this far from the screen edges, above the spell bar at the bottom, and out of the top
## corners where the info cluster and the objectives live.
const EDGE := 70.0
const EDGE_BOTTOM := 300.0
const CORNER := Vector2(580, 300)
const GLYPH := 74.0

## Where 3D beacons live (set by GameUI: a Node3D in the world).
var world3d: Node3D
var _markers := {}   # id -> _Marker


func _init() -> void:
	name = "Markers"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_marker(id: StringName, pos: Vector3, label: String) -> void:
	var m: _Marker = _markers.get(id)
	if m == null:
		m = _Marker.new()
		m.setup()
		add_child(m)
		_markers[id] = m
		m.beacon = Beacon.new()
		(world3d if world3d else get_tree().root).add_child(m.beacon)
	m.leaving = false
	m.beacon.place(pos)
	m.beacon.appear()
	m.set_label(label)


func clear_marker(id: StringName) -> void:
	var m: _Marker = _markers.get(id)
	if m == null:
		return
	_markers.erase(id)
	m.leaving = true
	m.beacon.vanish()


func clear_all() -> void:
	for id in _markers.keys():
		clear_marker(id)


func _process(delta: float) -> void:
	# The columns of light (and the walk ring) show and hide with this overlay: the cinematic hides
	# the `hud` group, GameUI.set_hud_visible fades it.
	if world3d:
		world3d.visible = is_visible_in_tree() and modulate.a > 0.02
	var cam := Kit.camera()
	var view := get_viewport_rect().size
	for m: _Marker in get_children():
		if m.leaving and m.beacon.gone():
			m.beacon.queue_free()
			m.queue_free()
			continue
		m.update(cam, view, delta, self)
	# An arrow (and its label) slides along the screen edge, away from markers shown on screen.
	var live := get_children().filter(func(n: Node) -> bool: return not (n as _Marker).is_queued_for_deletion())
	for a: _Marker in live:
		if not a.pointing():
			continue
		for b: _Marker in live:
			if b != a and b.showing() and a.arrow_rect().intersects(b.tag_rect()):
				a.slide(b.tag_rect().end.y - a.arrow_rect().position.y + 12.0)


class _Marker extends Control:
	var beacon: Beacon
	var leaving := false
	var _glyph: TextureRect
	var _halo: TextureRect
	var _label: Label
	var _arrow: TextureRect
	var _arrow_label: Label
	var _on := 0.0      # on-screen presence
	var _off := 0.0     # edge-arrow presence
	var _fade := 0.0
	var _t := randf() * 10.0

	func setup() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_FULL_RECT)
		_halo = Kit.sprite(Kit.FX + "soft_glow.png", Vector2.ZERO, Vector2(GLYPH, GLYPH) * 2.4)
		_halo.material = Kit.additive()
		_halo.modulate = Color(1.0, 0.75, 0.4, 0.4)
		add_child(_halo)
		_glyph = Kit.sprite(Kit.DIR + "beacon_glyph.png", Vector2.ZERO, Vector2(GLYPH, GLYPH))
		_glyph.material = Kit.additive()
		add_child(_glyph)
		_label = Kit.soft_label("", Kit.lining(Kit.SERIF_ITALIC), 28, Kit.GOLD_PALE, 0.8)
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		add_child(_label)
		_arrow = Kit.sprite(Kit.DIR + "edge_arrow.png", Vector2.ZERO, Vector2(120, 26))
		add_child(_arrow)
		_arrow_label = Kit.soft_label("", Kit.lining(Kit.SERIF_ITALIC), 28, Kit.GOLD_PALE, 0.8)
		add_child(_arrow_label)

	## The edge arrow is showing (the spot is off screen).
	func pointing() -> bool:
		return _off > 0.5 and _fade > 0.01

	## The glyph and label are showing over the spot.
	func showing() -> bool:
		return _on > 0.5 and _fade > 0.01

	func tag_rect() -> Rect2:
		return _glyph.get_rect().merge(_label.get_rect())

	func arrow_rect() -> Rect2:
		var r := Rect2(_arrow.position, _arrow.size)
		return r.merge(_arrow_label.get_rect()) if _arrow_label.visible else r

	## Moves the arrow and its label down the screen edge by `dy`.
	func slide(dy: float) -> void:
		_arrow.position.y += dy
		_arrow_label.position.y += dy

	func set_label(text: String) -> void:
		_label.text = text
		_arrow_label.text = text
		_label.visible = text != ""
		_arrow_label.visible = text != ""

	func update(cam: Camera3D, view: Vector2, delta: float, canvas: CanvasItem) -> void:
		_t += delta
		_fade = move_toward(_fade, 0.0 if leaving else 1.0, delta * 1.5)
		if Kit.quick():
			_fade = 0.0 if leaving else 1.0
		if cam == null or beacon == null:
			visible = false
			return
		visible = true
		# The marker is on screen when its foot is; the glyph floats where the column's light fades,
		# kept on screen (from far away the column can reach past the top edge).
		var p := Kit.to_canvas(cam, beacon.position, canvas)
		var sp := Vector2(p.x, p.y)
		var behind := p.z < 0.0
		var tp := Kit.to_canvas(cam, beacon.top(), canvas)
		var top := Vector2(tp.x, tp.y) if tp.z > 0.0 else sp - Vector2(0, 200)
		# Below the toasts at the top, and below the info cluster and goals in the corners.
		var ceiling := CORNER.y + 20.0 if top.x < CORNER.x or top.x > view.x - CORNER.x else 170.0
		top.y = clampf(top.y, minf(ceiling, sp.y - 40.0), sp.y - 40.0)
		var inner := Rect2(Vector2(EDGE, EDGE), view - Vector2(EDGE * 2.0, EDGE + EDGE_BOTTOM))
		var on := not behind and Rect2(Vector2.ZERO, view).grow(-20.0).has_point(sp)
		var k := 1.0 - exp(-delta * 6.0)
		if Kit.quick():
			k = 1.0
		_on = lerpf(_on, 1.0 if on else 0.0, k)
		_off = lerpf(_off, 0.0 if on else 1.0, k)

		# On screen: the glyph bobbing over the column, the label under it.
		var bob := sin(_t * 1.8) * 4.0
		var g := top + Vector2(0, -GLYPH * 0.35 + bob)
		_glyph.position = g - _glyph.size * 0.5
		_halo.position = g - _halo.size * 0.5
		_glyph.modulate.a = _on * _fade
		_halo.modulate.a = 0.35 * _on * _fade * (0.8 + 0.2 * sin(_t * 1.8))
		_label.reset_size()
		_label.position = g + Vector2(-_label.size.x * 0.5, GLYPH * 0.42)
		_label.modulate.a = _on * _fade

		# Off screen: an arrow on the edge of the inner rect, toward the target.
		var c := view * 0.5
		var d := sp - c
		if behind:
			d = -d
		if d.length() < 1.0:
			d = Vector2(0, 1)
		var dir := d.normalized()
		var half := inner.size * 0.5
		var tx := half.x / maxf(absf(dir.x), 1e-4)
		var ty := half.y / maxf(absf(dir.y), 1e-4)
		var edge := inner.get_center() + dir * minf(tx, ty)
		# Out of the top corners: along the top edge toward the middle, down the sides below them.
		if edge.y < CORNER.y and (edge.x < CORNER.x or edge.x > view.x - CORNER.x):
			if ty <= tx:
				edge.x = clampf(edge.x, CORNER.x, view.x - CORNER.x)
			else:
				edge.y = CORNER.y
		var nudge := sin(_t * 3.0) * 5.0
		_arrow.rotation = dir.angle()
		_arrow.position = edge + dir * nudge - _arrow.size * 0.5
		_arrow.modulate.a = _off * _fade
		_arrow_label.reset_size()
		# The label sits on the inner side of the arrow, kept horizontal.
		var lpos := edge - dir * 86.0 - _arrow_label.size * 0.5
		lpos.x = clampf(lpos.x, 16.0, view.x - 16.0 - _arrow_label.size.x)
		_arrow_label.position = lpos
		_arrow_label.modulate.a = _off * _fade
