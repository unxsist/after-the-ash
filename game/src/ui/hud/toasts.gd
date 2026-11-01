extends Control
## Toasts at the top centre (art/mockups/hud5_a.png): a slim ribbon of night-blue glass with gold
## filigree ends and an ember bud on top, a small icon for the kind (info: a gold star, success: two
## young leaves, warning: an ember) and a line of Garamond italic. New ones drift down from above and
## push older ones down; each fades away after a few seconds.

const Kit := preload("res://src/ui/hud/hud_kit.gd")

const TOP := 30.0
const HEIGHT := 70.0
const GAP := 12.0
const LIFE := 4.2
const MAX := 3
const ICONS := {&"info": "icon_info.png", &"success": "icon_success.png", &"warning": "icon_warning.png"}

var _items: Array = []   # of _Toast, newest first


func _init() -> void:
	name = "Toasts"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func add(text: String, kind: StringName) -> void:
	# The same words again just refresh the one showing.
	for t: _Toast in _items:
		if t.text == text and not t.leaving:
			t.age = 0.0
			t.pulse()
			return
	var t := _Toast.new()
	t.setup(text, kind if ICONS.has(kind) else &"info")
	add_child(t)
	_items.push_front(t)
	t.y = TOP - 30.0
	t.modulate.a = 0.0
	while _items.size() > MAX:
		(_items.pop_back() as _Toast).leave()


func clear() -> void:
	for t: _Toast in _items:
		t.leave()
	_items.clear()


func _process(delta: float) -> void:
	var view := get_viewport_rect().size
	var y := TOP
	var k := 1.0 - exp(-delta * 7.0)
	for t: _Toast in _items.duplicate():
		# Screenshots take seconds per frame: toasts stay put there.
		t.age += 0.0 if Kit.quick() else delta
		if t.age > LIFE and not t.leaving:
			t.leave()
		if t.leaving:
			_items.erase(t)
			continue
		t.y = lerpf(t.y, y, k) if not Kit.quick() else y
		t.modulate.a = minf(t.modulate.a + delta * 3.0, 1.0) if not Kit.quick() else 1.0
		t.position = Vector2(view.x * 0.5 - t.size.x * 0.5, t.y)
		y += HEIGHT + GAP


class _Toast extends Control:
	var text := ""
	var age := 0.0
	var y := 0.0
	var leaving := false
	var _plate: NinePatchRect
	var _bud: TextureRect
	var _icon: TextureRect
	var _label: Label
	var _glow: TextureRect

	func setup(t: String, kind: StringName) -> void:
		text = t
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_label = Kit.soft_label(t, Kit.lining(Kit.SERIF_ITALIC), 30, Kit.STONE)
		# Measured with the font: the label has no size until it is in the tree.
		var font: Font = _label.get_theme_font("font")
		var tw := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, 30).x
		# Room for the painted ends (a fifth of the plate's texture each, at its drawn scale).
		var tex := Kit.hud_tex("toast_plate.png")
		var ends := 2.0 * 0.2 * tex.get_width() * HEIGHT / tex.get_height() if tex else 200.0
		var w := clampf(tw + 44.0 + ends + 24.0, 440.0, 1300.0)
		size = Vector2(w, HEIGHT)
		pivot_offset = size * 0.5
		_glow = Kit.sprite(Kit.FX + "soft_glow.png", size * 0.5, Vector2(w * 0.8, HEIGHT * 2.4))
		_glow.material = Kit.additive()
		_glow.modulate = Color(1.0, 0.75, 0.4, 0.0)
		add_child(_glow)
		_plate = NinePatchRect.new()
		_plate.texture = Kit.hud_tex("toast_plate.png")
		if _plate.texture:
			# The painted ends keep their shape; the plain middle stretches. Drawn at the texture's own
			# height, scaled to HEIGHT.
			var th := float(_plate.texture.get_height())
			var tw2 := float(_plate.texture.get_width())
			var end := roundi(tw2 * 0.2)
			_plate.patch_margin_left = end
			_plate.patch_margin_right = end
			var s := HEIGHT / th
			_plate.size = Vector2(w / s, th)
			_plate.scale = Vector2(s, s)
		else:
			_plate.size = size
		_plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_plate)
		_bud = Kit.sprite(Kit.TITLE + "menu_bud.png", Vector2(w * 0.5, 2.0), Vector2(30, 33))
		add_child(_bud)
		var x0 := w * 0.5 - (tw + 44.0) * 0.5
		_icon = Kit.sprite(Kit.DIR + String(ICONS[kind]), Vector2(x0 + 15.0, HEIGHT * 0.5), Vector2(32, 32))
		add_child(_icon)
		_label.position = Vector2(x0 + 44.0, HEIGHT * 0.5 - font.get_height(30) * 0.5 - 1.0)
		add_child(_label)
		if kind == &"success":
			pulse()

	## A soft warm flash behind the ribbon.
	func pulse() -> void:
		if Kit.quick() or not is_inside_tree():
			return
		var t := create_tween()
		t.tween_property(_glow, "modulate:a", 0.5, 0.2)
		t.tween_property(_glow, "modulate:a", 0.0, 1.2).set_trans(Tween.TRANS_SINE)

	func leave() -> void:
		if leaving:
			return
		leaving = true
		if Kit.quick() or not is_inside_tree():
			queue_free()
			return
		var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE)
		t.tween_property(self, "modulate:a", 0.0, 0.6)
		t.tween_property(self, "position:y", position.y - 16.0, 0.6)
		t.chain().tween_callback(queue_free)
