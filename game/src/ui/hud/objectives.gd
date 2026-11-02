extends Control
## The objective tracker at the top right (art/mockups/hud5_a.png): no panel, just words over a soft
## dark haze, with a slender gold vine down their left side. A Cinzel title, then the goals: done ones
## dimmed behind a gold check, the current one bright beside a glowing ember, later ones quiet. A goal
## with progress shows a slim rail filling with liquid gold. Ticking a goal off pops its check with a
## burst of light, sweeps a glint along its words and wakes the next one.

const Kit := preload("res://src/ui/hud/hud_kit.gd")

const WIDTH := 430.0
const MARGIN := Vector2(44, 34)      # from the top-right corner
const TEXT_W := 372.0
const ICON := 30.0
const ROW_GAP := 10.0

var _root: Control
var _haze: TextureRect
var _vine: TextureRect
var _title: Label
var _rule: TextureRect
var _rows: Array = []            # of _Row, in order
var _by_id := {}
var _tween: Tween
var _shown := false
var _sfx: AudioStreamPlayer


func _init() -> void:
	name = "Objectives"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root = Control.new()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.modulate.a = 0.0
	add_child(_root)

	_haze = TextureRect.new()
	_haze.texture = Kit.hud_tex("echo_haze.png")
	_haze.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_haze.stretch_mode = TextureRect.STRETCH_SCALE
	_haze.modulate = Color(0.01, 0.015, 0.035, 0.78)
	_haze.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_haze)

	_vine = TextureRect.new()
	_vine.texture = Kit.hud_tex("objective_vine.png")
	_vine.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_vine.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_vine.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_vine)

	_title = Kit.soft_label("", Kit.CAPS, 32, Kit.GOLD)
	_root.add_child(_title)
	_rule = TextureRect.new()
	_rule.texture = Kit.hud_tex("name_rule.png")
	_rule.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_rule.stretch_mode = TextureRect.STRETCH_SCALE
	_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rule.modulate = Color(1, 1, 1, 0.85)
	_root.add_child(_rule)


func _ready() -> void:
	if not Kit.quick() and not OS.get_cmdline_user_args().has("--mute"):
		var path := "res://assets/audio/sfx/sprout.ogg"
		if ResourceLoader.exists(path):
			_sfx = AudioStreamPlayer.new()
			_sfx.stream = load(path)
			_sfx.bus = &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
			_sfx.volume_db = -10.0
			add_child(_sfx)


# --- API -------------------------------------------------------------------------------------------

func set_objectives(title: String, items: Array) -> void:
	var fresh := not _shown or title != _title.text
	for r in _rows:
		(r as Node).queue_free()
	_rows.clear()
	_by_id.clear()
	_title.text = title
	for it: Dictionary in items:
		var r := _Row.new()
		r.setup(String(it.get("text", "")), float(it.get("progress", -1.0)), bool(it.get("done", false)))
		_root.add_child(r)
		_rows.append(r)
		_by_id[StringName(it.get("id", &""))] = r
	_update_states(false)
	_layout()
	_show(fresh)


func update(id: StringName, progress: float, done: bool) -> void:
	var r: _Row = _by_id.get(id)
	if r == null:
		return
	var was := r.done
	r.set_progress(progress)
	if done and not was:
		r.tick()
		if _sfx:
			_sfx.play()
	_update_states(true)
	_layout()


func clear() -> void:
	if not _shown:
		return
	_shown = false
	if _tween:
		_tween.kill()
	if Kit.quick() or not is_inside_tree():
		_root.modulate.a = 0.0
		return
	_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE)
	_tween.tween_property(_root, "modulate:a", 0.0, 0.6)
	_tween.tween_property(_root, "position:x", 24.0, 0.6)


# --- Internals -------------------------------------------------------------------------------------

## The first goal not done is the current one.
func _update_states(animate: bool) -> void:
	var current_found := false
	for r: _Row in _rows:
		var state := &"done"
		if not r.done:
			state = &"pending" if current_found else &"current"
			current_found = true
		r.set_state(state, animate)


func _show(fresh: bool) -> void:
	_shown = true
	if _tween:
		_tween.kill()
	if Kit.quick() or not is_inside_tree():
		_root.modulate.a = 1.0
		_root.position.x = 0.0
		return
	if fresh:
		_root.modulate.a = 0.0
		_root.position.x = 30.0
	_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_root, "modulate:a", 1.0, 0.8)
	_tween.tween_property(_root, "position:x", 0.0, 0.8)


func _process(_delta: float) -> void:
	if _shown or _root.modulate.a > 0.0:
		_layout()


func _layout() -> void:
	if not is_inside_tree():
		return
	var view := get_viewport_rect().size
	var x0 := view.x - MARGIN.x - WIDTH
	var y := MARGIN.y
	_title.position = Vector2(x0 + 30, y)
	_title.size = Vector2(WIDTH - 30, 40)
	y += 44.0
	_rule.position = Vector2(x0 + 30, y)
	_rule.size = Vector2(minf(_title.get_minimum_size().x + 40.0, WIDTH - 30), 5)
	y += 16.0
	for r: _Row in _rows:
		r.width = WIDTH - 30
		r.relayout()
		r.position = Vector2(x0 + 30, y)
		y += r.size.y + ROW_GAP
	var h := y - MARGIN.y
	_vine.size = Vector2(46, h + 40.0)
	_vine.position = Vector2(x0 - 22, MARGIN.y - 22)
	_haze.size = Vector2(WIDTH * 1.9, (h + 40.0) * 1.9)
	_haze.position = Vector2(x0 + WIDTH * 0.5, MARGIN.y + h * 0.45) - _haze.size * 0.5


## One goal: an icon, its words, and (optionally) a progress rail.
class _Row extends Control:
	var done := false
	var width := 400.0
	var _state := &""
	var _progress := -1.0
	var _shown_progress := 0.0
	var _icon_box: Control
	var _icons := {}
	var _burst: TextureRect
	var _label: Label
	var _track: NinePatchRect
	var _fill: NinePatchRect
	var _pct: Label
	var _head: TextureRect
	var _sweep: TextureRect
	var _t := randf() * 10.0

	func setup(text: String, progress: float, is_done: bool) -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		done = is_done
		_progress = progress
		_shown_progress = maxf(progress, 0.0)
		_icon_box = Control.new()
		_icon_box.size = Vector2(ICON, ICON)
		_icon_box.pivot_offset = _icon_box.size * 0.5
		_icon_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_icon_box)
		_burst = Kit.sprite(Kit.FX + "soft_glow.png", Vector2(ICON, ICON) * 0.5, Vector2(ICON, ICON) * 3.2)
		_burst.material = Kit.additive()
		_burst.modulate = Color(1.0, 0.8, 0.45, 0.0)
		_icon_box.add_child(_burst)
		for k in ["check", "active", "pending"]:
			var s := Kit.sprite(Kit.DIR + "icon_%s.png" % k, Vector2(ICON, ICON) * 0.5, Vector2(ICON, ICON))
			s.modulate.a = 0.0
			_icon_box.add_child(s)
			_icons[k] = s
		_label = Kit.soft_label(text, Kit.lining(Kit.SERIF_ITALIC), 27, Kit.STONE)
		_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		add_child(_label)
		# A glint of warm light that runs along the words when the goal is done.
		_sweep = Kit.sprite(Kit.FX + "soft_glow.png", Vector2.ZERO, Vector2(110, 60))
		_sweep.material = Kit.additive()
		_sweep.modulate = Color(1.0, 0.82, 0.5, 0.0)
		add_child(_sweep)
		_track = _bar("progress_track.png")
		add_child(_track)
		_fill = _bar("progress_fill.png")
		add_child(_fill)
		# A soft glow at the head of the liquid light.
		_head = Kit.sprite(Kit.FX + "soft_glow.png", Vector2.ZERO, Vector2(34, 22))
		_head.material = Kit.additive()
		_head.modulate = Color(1.0, 0.85, 0.5, 0.75)
		add_child(_head)
		_pct = Kit.soft_label("", Kit.numbers(), 22, Kit.GOLD)
		_pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		add_child(_pct)

	func _bar(file: String) -> NinePatchRect:
		var n := NinePatchRect.new()
		n.texture = Kit.hud_tex(file)
		n.patch_margin_left = 28
		n.patch_margin_right = 28
		n.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return n

	## Lays a rail out at `pos`, `w` wide and `h` tall, scaling the texture uniformly (the caps keep
	## their shape; the middle stretches).
	static func _place_bar(n: NinePatchRect, pos: Vector2, w: float, h: float) -> void:
		var th := float(n.texture.get_height()) if n.texture else h
		var s := h / th
		n.scale = Vector2(s, s)
		n.size = Vector2(maxf(w / s, 60.0), th)
		n.position = pos

	func set_progress(p: float) -> void:
		if p >= 0.0:
			_progress = clampf(p, 0.0, 1.0)
			if Kit.quick() or not is_inside_tree():
				_shown_progress = _progress

	func set_state(state: StringName, animate: bool) -> void:
		if state == _state:
			return
		_state = state
		var want := {"check": state == &"done", "active": state == &"current", "pending": state == &"pending"}
		for k in _icons:
			var s: TextureRect = _icons[k]
			var a := 1.0 if want[k] else 0.0
			if animate and not Kit.quick() and is_inside_tree():
				create_tween().tween_property(s, "modulate:a", a, 0.5)
			else:
				s.modulate.a = a
		var col := Kit.STONE
		match state:
			&"done":
				col = Color(Kit.STONE_DIM, 0.62)
			&"pending":
				col = Color(Kit.STONE_DIM, 0.72)
		if animate and not Kit.quick() and is_inside_tree():
			var t := create_tween()
			t.tween_interval(0.5 if state == &"done" else 0.0)
			t.tween_property(_label, "modulate", col, 0.8)
		else:
			_label.modulate = col

	## The goal is done: the check pops in with a burst of light and a glint runs over the words.
	func tick() -> void:
		done = true
		_progress = 1.0 if _progress >= 0.0 else -1.0
		if Kit.quick() or not is_inside_tree():
			_shown_progress = maxf(_progress, 0.0)
			return
		_icon_box.scale = Vector2.ONE * 0.2
		var t := create_tween().set_parallel(true)
		t.tween_property(_icon_box, "scale", Vector2.ONE, 0.55).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_burst.modulate.a = 0.0
		var b := create_tween()
		b.tween_property(_burst, "modulate:a", 0.95, 0.12)
		b.tween_property(_burst, "modulate:a", 0.0, 0.9).set_trans(Tween.TRANS_SINE)
		var g := create_tween()
		g.tween_method(_glint, 0.0, 1.0, 1.0).set_trans(Tween.TRANS_SINE)

	func _glint(v: float) -> void:
		var w := _label.size.x
		var lh := minf(_label.size.y, 40.0)
		_sweep.position = Vector2(_label.position.x - 50.0 + (w + 60.0) * v, lh * 0.5 - 30.0)
		_sweep.modulate.a = sin(v * PI) * 0.75

	func relayout() -> void:
		_label.size = Vector2(width - ICON - 14, 0)
		_label.custom_minimum_size.x = width - ICON - 14
		_label.reset_size()
		var lh := _label.get_minimum_size().y
		_label.position = Vector2(ICON + 14, 0)
		_icon_box.position = Vector2(0, minf(lh, 36.0) * 0.5 - ICON * 0.5 + 1.0)
		var h := lh
		var bars := _progress >= 0.0 and not done
		_track.visible = bars
		_fill.visible = bars and _shown_progress > 0.004
		_pct.visible = bars
		if bars:
			var bx := ICON + 14
			var bw := width - bx - 62
			_place_bar(_track, Vector2(bx, h + 8), bw, 12.0)
			var fw := maxf((bw - 10.0) * _shown_progress, 12.0)
			_place_bar(_fill, Vector2(bx + 5.0, h + 12), fw, 4.0)
			_head.position = Vector2(bx + 5.0 + fw, h + 14) - _head.size * 0.5
			_head.visible = _fill.visible
			_pct.text = "%d%%" % roundi(_shown_progress * 100.0)
			_pct.position = Vector2(width - 56, h - 2)
			_pct.size = Vector2(56, 30)
			h += 28.0
		else:
			_head.visible = false
		size = Vector2(width, h)

	func _process(delta: float) -> void:
		_t += delta
		if _progress >= 0.0:
			_shown_progress = move_toward(_shown_progress, _progress, delta * 0.6)
		if _state == &"current":
			var s: TextureRect = _icons["active"]
			s.scale = Vector2.ONE * (1.0 + 0.06 * sin(_t * 2.6))
		# The fill's head breathes a little.
		if _fill.visible:
			_fill.modulate = Color(1, 1, 1, 0.88 + 0.12 * sin(_t * 2.0))
			_head.modulate.a = 0.55 + 0.25 * sin(_t * 2.0)
