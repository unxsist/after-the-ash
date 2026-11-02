extends Control
## Villager chatter: a short line of italic floating over someone in the world, on a soft dark haze
## with a tiny gold mark beneath, following them as the camera moves. It rises in, lingers and
## fades; it stays on screen (clamped to the edges) and hides while its speaker is behind the camera.

const Kit := preload("res://src/ui/hud/hud_kit.gd")

## How far above the given point the words float (meters), and the screen margin.
const LIFT := 2.6
const MARGIN := 24.0
const MAX := 6


func _init() -> void:
	name = "Bubbles"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func add(text: String, world_pos: Vector3, duration: float) -> void:
	# A new line from (nearly) the same spot replaces the old one.
	for b: _Bubble in get_children():
		if not b.leaving and b.anchor.distance_to(world_pos) < 1.5:
			b.leave()
	var b := _Bubble.new()
	b.setup(text, world_pos, maxf(duration, 0.8))
	add_child(b)
	var live := get_children().filter(func(n: Node) -> bool: return not (n as _Bubble).leaving)
	if live.size() > MAX:
		(live[0] as _Bubble).leave()


func clear() -> void:
	for b: _Bubble in get_children():
		b.queue_free()


func _process(delta: float) -> void:
	var cam := Kit.camera()
	var view := get_viewport_rect().size
	for b: _Bubble in get_children():
		b.step(cam, view, delta, self)


class _Bubble extends Control:
	var anchor := Vector3.ZERO
	var leaving := false
	var _life := 3.0
	var _age := 0.0
	var _alpha := 0.0
	var _haze: TextureRect
	var _label: Label
	var _mark: TextureRect

	func setup(text: String, pos: Vector3, life: float) -> void:
		anchor = pos
		_life = life
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_label = Kit.soft_label(text, Kit.lining(Kit.SERIF_ITALIC), 26, Kit.STONE, 0.8)
		_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var font: Font = _label.get_theme_font("font")
		var w := minf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x + 4.0, 420.0)
		_label.custom_minimum_size.x = w
		_label.size = Vector2(w, 0)
		_label.reset_size()
		size = _label.size
		_haze = TextureRect.new()
		_haze.texture = Kit.hud_tex("echo_haze.png")
		_haze.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_haze.stretch_mode = TextureRect.STRETCH_SCALE
		_haze.modulate = Color(0.01, 0.015, 0.035, 0.6)
		_haze.size = size * Vector2(1.7, 2.6) + Vector2(60, 20)
		_haze.position = size * 0.5 - _haze.size * 0.5
		_haze.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_haze)
		add_child(_label)
		_mark = Kit.sprite(Kit.DIR + "name_rule.png", Vector2(size.x * 0.5, size.y + 6.0), Vector2(90, 3))
		_mark.modulate = Color(1, 1, 1, 0.8)
		add_child(_mark)
		if Kit.quick():
			_alpha = 1.0
			_age = 0.4

	func leave() -> void:
		leaving = true
		_age = maxf(_age, _life)

	func step(cam: Camera3D, view: Vector2, delta: float, canvas: CanvasItem) -> void:
		_age += delta
		if _age > _life + 0.6:
			queue_free()
			return
		if cam == null:
			visible = false
			return
		var up := anchor.normalized() if anchor.length() > 1.0 else Vector3.UP
		var p := Kit.to_canvas(cam, anchor + up * LIFT, canvas)
		var shown := p.z > 0.0
		var target := 0.0
		if shown:
			target = 1.0 - smoothstep(_life, _life + 0.6, _age)
		_alpha = move_toward(_alpha, target, delta * 3.0) if not Kit.quick() else target
		modulate.a = _alpha
		visible = _alpha > 0.01
		var rise := (1.0 - minf(_age / 0.4, 1.0)) * 10.0
		var pos := Vector2(p.x, p.y) - Vector2(size.x * 0.5, size.y + 14.0 - rise)
		pos.x = clampf(pos.x, MARGIN, view.x - MARGIN - size.x)
		pos.y = clampf(pos.y, MARGIN, view.y - MARGIN - size.y - 260.0)
		position = pos
