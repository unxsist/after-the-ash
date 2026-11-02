extends Control
## Where is Liora? A warm leaf glyph floats over her head once the camera pulls back (with her name from
## far away), and when she is off screen her portrait sits at the screen edge, pointing the way. Clicking
## the portrait brings the camera back to her. GameUI.track_hero(node) sets her.

const Kit := preload("res://src/ui/hud/hud_kit.gd")
const DialogueBox := preload("res://src/ui/hud/dialogue_box.gd")
const GLYPH := 64.0
const MEDAL := 108.0
const EDGE := 136.0
const EDGE_BOTTOM := 300.0
const CORNER := Vector2(580, 300)
const GLYPH_NEAR := 18.0   # m: closer than this she is easy to see, no glyph
const GLYPH_FULL := 34.0
const NAME_FROM := 70.0    # m: her name joins the glyph from here
const WARM := Color(1.0, 0.82, 0.5)

var hero: Node3D

var _glyph: TextureRect
var _halo: TextureRect
var _name: Label
var _medal: Control
var _arrow: TextureRect
var _on := 0.0
var _off := 0.0
var _t := 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_halo = Kit.sprite(Kit.FX + "soft_glow.png", Vector2.ZERO, Vector2(GLYPH, GLYPH) * 2.6)
	_halo.material = Kit.additive()
	_halo.modulate = Color(1.0, 0.7, 0.35, 0.0)
	add_child(_halo)
	_glyph = Kit.sprite(Kit.DIR + "beacon_glyph.png", Vector2.ZERO, Vector2(GLYPH, GLYPH))
	_glyph.material = Kit.additive()
	_glyph.self_modulate = WARM
	add_child(_glyph)
	_name = Kit.soft_label("Liora", Kit.lining(Kit.SERIF_ITALIC), 26, Kit.GOLD_PALE, 0.8)
	_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_name)

	_arrow = Kit.sprite(Kit.DIR + "edge_arrow.png", Vector2.ZERO, Vector2(96, 22))
	add_child(_arrow)
	_medal = Control.new()
	_medal.size = Vector2(MEDAL, MEDAL)
	_medal.pivot_offset = _medal.size * 0.5
	_medal.mouse_filter = Control.MOUSE_FILTER_STOP
	_medal.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_medal.tooltip_text = "Liora: click to find her (Home)"
	_medal.gui_input.connect(_on_medal_input)
	add_child(_medal)
	var c := _medal.size * 0.5
	var portrait := Kit.sprite(Kit.PORTRAITS + "liora.png", c, Vector2(MEDAL, MEDAL) * 0.82)
	var pm := ShaderMaterial.new()
	pm.shader = Kit.shader("portrait", DialogueBox.PORTRAIT_SHADER)
	portrait.material = pm
	_medal.add_child(portrait)
	_medal.add_child(Kit.sprite(Kit.DIR + "portrait_frame.png", c, Vector2(MEDAL, MEDAL)))


func _unhandled_key_input(event: InputEvent) -> void:
	var cam := Kit.camera()
	if cam and cam.has_method("jump_to_hero"):
		return  # the camera handles Home itself
	var k := event as InputEventKey
	if k and k.pressed and not k.echo and k.physical_keycode == KEY_HOME and hero and is_visible_in_tree():
		find_her()
		get_viewport().set_input_as_handled()


## The camera glides back to Liora (keeping its heading, coming down to a comfortable height).
func find_her() -> void:
	var cam := Kit.camera() as PlanetCamera
	if cam == null or hero == null or not is_instance_valid(hero) or cam.locked:
		return
	if cam.has_method("jump_to_hero") and cam.get("hero") != null:
		cam.call("jump_to_hero")
		return
	cam.look_from(hero.global_position.normalized(), clampf(cam.altitude, 30.0, 60.0), cam.heading, cam.tilt)


func _on_medal_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		find_her()
		accept_event()


func _process(delta: float) -> void:
	_t += delta
	var cam := Kit.camera()
	if cam == null or hero == null or not is_instance_valid(hero) or not hero.is_visible_in_tree():
		_glyph.visible = false
		_halo.visible = false
		_name.visible = false
		_medal.visible = false
		_arrow.visible = false
		return
	var view := get_viewport_rect().size
	var up := hero.global_position.normalized()
	var head := hero.global_position + up * 2.3
	var p := Kit.to_canvas(cam, head, self)
	var sp := Vector2(p.x, p.y)
	var behind := p.z < 0.0
	var dist := cam.global_position.distance_to(hero.global_position)
	var on := not behind and Rect2(Vector2.ZERO, view).grow(-30.0).has_point(sp)
	var k := 1.0 - exp(-delta * 6.0)
	if Kit.quick():
		k = 1.0
	_on = lerpf(_on, 1.0 if on else 0.0, k)
	_off = lerpf(_off, 0.0 if on else 1.0, k)

	# Over her head: the glyph fades in as the camera pulls back, her name from farther away.
	var far := smoothstep(GLYPH_NEAR, GLYPH_FULL, dist)
	var bob := sin(_t * 2.0) * 3.0
	var g := sp + Vector2(0, -GLYPH * 0.6 + bob)
	_glyph.visible = true
	_halo.visible = true
	_glyph.position = g - _glyph.size * 0.5
	_halo.position = g - _halo.size * 0.5
	_glyph.modulate.a = _on * far
	_halo.modulate.a = 0.55 * _on * far * (0.8 + 0.2 * sin(_t * 2.0))
	_name.visible = true
	_name.reset_size()
	_name.position = g + Vector2(-_name.size.x * 0.5, GLYPH * 0.4)
	_name.modulate.a = _on * smoothstep(NAME_FROM, NAME_FROM * 1.5, dist)

	# Off screen: her portrait on the edge, an arrow beyond it pointing her way.
	var inner := Rect2(Vector2(EDGE, EDGE), view - Vector2(EDGE * 2.0, EDGE + EDGE_BOTTOM))
	var d := sp - view * 0.5
	if behind:
		d = -d
	if d.length() < 1.0:
		d = Vector2(0, 1)
	var dir := d.normalized()
	var half := inner.size * 0.5
	var tx := half.x / maxf(absf(dir.x), 1e-4)
	var ty := half.y / maxf(absf(dir.y), 1e-4)
	var edge := inner.get_center() + dir * minf(tx, ty)
	if edge.y < CORNER.y and (edge.x < CORNER.x or edge.x > view.x - CORNER.x):
		if ty <= tx:
			edge.x = clampf(edge.x, CORNER.x, view.x - CORNER.x)
		else:
			edge.y = CORNER.y
	_medal.visible = _off > 0.02
	_arrow.visible = _medal.visible
	_medal.position = edge - _medal.size * 0.5
	_medal.modulate.a = _off
	_medal.mouse_filter = Control.MOUSE_FILTER_STOP if _off > 0.5 else Control.MOUSE_FILTER_IGNORE
	_medal.scale = Vector2.ONE * (1.0 + 0.04 * sin(_t * 2.4))
	_arrow.rotation = dir.angle()
	_arrow.position = edge + dir * (MEDAL * 0.5 + 26.0 + sin(_t * 3.0) * 4.0) - _arrow.size * 0.5
	_arrow.modulate.a = _off
