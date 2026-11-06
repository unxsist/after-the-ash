class_name SettingsPanel
extends Control
## The settings screen (art/mockups/menu5_settings.png), shared by the title and the pause menu: a wide
## painted panel with four tabs (Display, Audio, Game, Controls), rows of painted sliders, toggles and
## selectors, and a Back plaque. Changes apply at once; closing saves them (GameSettings).
##
##   var s := SettingsPanel.new()
##   parent.add_child(s)
##   s.open(&"audio")
##   s.closed.connect(...)

signal closed

const M := preload("res://src/ui/menus/menu_style.gd")
const SIZE := Vector2(1505, 1004)  # panel_wide.png (1536x1024) at 0.98
const TABS: Array[StringName] = [&"display", &"audio", &"game", &"controls"]
const TAB_NAMES := ["Display", "Audio", "Game", "Controls"]
## The glass inside the panel art (panel pixels at SIZE); its top crest hangs down to y 239 around x 752
## and the bottom crest rises to y 729 there.
const INNER := Rect2(87, 184, 1330, 596)
const TAB_Y := 192.0
const PAGE_Y := 290.0
const ROW_X := 300.0
const ROW_W := 900.0
const CTRL_X := 420.0  # where a row's control starts
const ROW_H := 60.0
const ROW_GAP := 70.0

var _frame: TextureRect
var _tab_buttons: Array[Button] = []
var _tab_mark: TextureRect
var _pages := {}
var _tab := &"audio"
var _back: TextureButton
var _row_glow: TextureRect
var _cloud_selector: _Selector
var _first_focus := {}
var _open := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	M.center(self, SIZE)
	_build()
	visible = false


## Shows the panel on a tab (fading in) and focuses the tab's first control.
func open(tab := &"") -> void:
	GameSettings.load_settings()
	_refresh_values()
	_select_tab(tab if tab in TABS else _tab, false)
	visible = true
	_open = true
	modulate.a = 0.0
	scale = Vector2.ONE * 0.97
	pivot_offset = SIZE * 0.5
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	t.tween_property(self, "modulate:a", 1.0, 0.28)
	t.tween_property(self, "scale", Vector2.ONE, 0.32)
	_tab_buttons[TABS.find(_tab)].grab_focus.call_deferred()


func close() -> void:
	if not _open:
		return
	_open = false
	GameSettings.save_settings()
	M.sfx(&"ui_select", -8.0)
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE)
	t.tween_property(self, "modulate:a", 0.0, 0.2)
	t.tween_property(self, "scale", Vector2.ONE * 0.98, 0.2)
	t.chain().tween_callback(func() -> void:
		visible = false
		closed.emit())


func is_open() -> bool:
	return _open


func _unhandled_input(event: InputEvent) -> void:
	if not _open or not is_visible_in_tree():
		return
	if event.is_action_pressed(&"ui_cancel"):
		close()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		# Q / E (or Page Up / Down) flip through the tabs.
		var k := (event as InputEventKey).physical_keycode
		var step := -1 if k in [KEY_Q, KEY_PAGEUP] else (1 if k in [KEY_E, KEY_PAGEDOWN] else 0)
		if step != 0:
			var i := (TABS.find(_tab) + step + TABS.size()) % TABS.size()
			_select_tab(TABS[i], true)
			_tab_buttons[i].grab_focus()
			get_viewport().set_input_as_handled()


# --- Building --------------------------------------------------------------------------------------

func _build() -> void:
	_frame = TextureRect.new()
	_frame.texture = M.tex(M.MENUS + "panel_wide.png")
	_frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_frame.stretch_mode = TextureRect.STRETCH_SCALE
	_frame.size = SIZE
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_frame)

	# Tabs: Cinzel captions separated by tiny ember-leaf glyphs (the panel's crest stands between the
	# middle two); the chosen one gold over a fine vine.
	var x0 := INNER.position.x + 40.0
	var step := (INNER.size.x - 80.0) / TABS.size()
	_tab_mark = M.image(M.MENUS + "tab_mark.png", Vector2(250, 32))
	add_child(_tab_mark)
	for i in TABS.size():
		var b := M.text_button(TAB_NAMES[i], 31)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.position = Vector2(x0 + step * i, TAB_Y)
		b.size = Vector2(step, 52)
		b.pressed.connect(_on_tab_pressed.bind(TABS[i]))
		b.focus_entered.connect(func() -> void:
			if _open:
				_select_tab(TABS[i], true))
		b.mouse_entered.connect(func() -> void: M.sfx(&"ui_hover", -12.0))
		add_child(b)
		_tab_buttons.append(b)
		if i > 0 and i != TABS.size() / 2:
			var sep := M.image(M.MENUS + "tab_sep.png", Vector2(30, 30))
			sep.position = Vector2(b.position.x - 15.0, TAB_Y + 10.0)
			sep.modulate.a = 0.85
			add_child(sep)
	for i in TABS.size():
		var b := _tab_buttons[i]
		b.focus_neighbor_left = b.get_path_to(_tab_buttons[(i - 1 + TABS.size()) % TABS.size()])
		b.focus_neighbor_right = b.get_path_to(_tab_buttons[(i + 1) % TABS.size()])

	var rule := M.image(M.TITLE + "divider.png", Vector2(INNER.size.x - 200.0, 30), Vector2(INNER.position.x + 100.0, TAB_Y + 62.0))
	rule.stretch_mode = TextureRect.STRETCH_SCALE
	rule.modulate.a = 0.45
	add_child(rule)

	_row_glow = M.image(M.TITLE + "menu_glow.png", Vector2(ROW_W + 160.0, ROW_H + 16.0))
	_row_glow.stretch_mode = TextureRect.STRETCH_SCALE
	_row_glow.material = M.additive()
	_row_glow.modulate = Color(1, 0.8, 0.5, 0.0)
	add_child(_row_glow)

	_pages[&"display"] = _build_display()
	_pages[&"audio"] = _build_audio()
	_pages[&"game"] = _build_game()
	var controls := ControlsPage.new()
	controls.position = Vector2(INNER.position.x + 50.0, PAGE_Y - 14.0)
	controls.size = Vector2(INNER.size.x - 100.0, 6 * 58.0)
	controls.compact = true
	add_child(controls)
	controls.build()
	_pages[&"controls"] = controls

	_back = _plaque("Back")
	_back.position = Vector2(SIZE.x * 0.5 - _back.size.x * 0.5, 650.0)
	_back.pressed.connect(close)
	add_child(_back)


func _page() -> Control:
	var p := Control.new()
	p.position = Vector2(ROW_X, PAGE_Y)
	p.size = Vector2(ROW_W, 5 * ROW_GAP)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(p)
	return p


func _build_display() -> Control:
	var p := _page()
	var y := 0.0
	var gap := ROW_GAP * 0.8  # (six rows: closer, so the last stays clear of Back)
	_toggle_row(p, "Fullscreen", y, func() -> bool: return GameSettings.fullscreen, func(on: bool) -> void:
		GameSettings.fullscreen = on
		_changed())
	y += gap
	_toggle_row(p, "Vertical sync", y, func() -> bool: return GameSettings.vsync, func(on: bool) -> void:
		GameSettings.vsync = on
		_changed())
	y += gap
	_selector_row(p, "Quality", y, GameSettings.QUALITY_NAMES, func() -> int: return GameSettings.quality, func(i: int) -> void:
		GameSettings.set_quality(i)
		if _cloud_selector:
			_cloud_selector.set_index(GameSettings.cloud_quality)
		_changed())
	y += gap
	var scales: Array[String] = []
	for s in GameSettings.RENDER_SCALE_STEPS:
		scales.append("Automatic" if s <= 0.0 else "%d%%" % roundi(s * 100.0))
	_selector_row(p, "Render scale", y, scales,
		func() -> int:
			var best := 0
			for i in GameSettings.RENDER_SCALE_STEPS.size():
				if absf(GameSettings.RENDER_SCALE_STEPS[i] - GameSettings.render_scale) < absf(GameSettings.RENDER_SCALE_STEPS[best] - GameSettings.render_scale):
					best = i
			return best,
		func(i: int) -> void:
			GameSettings.render_scale = GameSettings.RENDER_SCALE_STEPS[i]
			_changed())
	y += gap
	_selector_row(p, "Anti-aliasing", y, GameSettings.AA_NAMES, func() -> int: return GameSettings.aa_mode, func(i: int) -> void:
		GameSettings.aa_mode = i
		_changed())
	y += gap
	_cloud_selector = _selector_row(p, "Cloud detail", y, GameSettings.CLOUD_NAMES, func() -> int: return GameSettings.cloud_quality, func(i: int) -> void:
		GameSettings.cloud_quality = i
		_changed())
	return p


func _build_audio() -> Control:
	var p := _page()
	var y := 0.0
	_slider_row(p, "Master", y, func() -> float: return GameSettings.master, func(v: float) -> void:
		GameSettings.master = v
		_changed())
	y += ROW_GAP
	_slider_row(p, "Music", y, func() -> float: return GameSettings.music, func(v: float) -> void:
		GameSettings.music = v
		_changed())
	y += ROW_GAP
	_slider_row(p, "Ambience", y, func() -> float: return GameSettings.ambience, func(v: float) -> void:
		GameSettings.ambience = v
		_changed())
	y += ROW_GAP
	_slider_row(p, "Effects", y, func() -> float: return GameSettings.effects, func(v: float) -> void:
		GameSettings.effects = v
		_changed())
	y += ROW_GAP
	_slider_row(p, "Voices", y, func() -> float: return GameSettings.voices, func(v: float) -> void:
		GameSettings.voices = v
		_changed())
	return p


func _build_game() -> Control:
	var p := _page()
	var y := 0.0
	_selector_row(p, "Pace of the days", y, GameSettings.TIME_SPEED_NAMES,
		func() -> int: return maxi(GameSettings.TIME_SPEEDS.find(GameSettings.time_speed), 1),
		func(i: int) -> void: GameSettings.time_speed = GameSettings.TIME_SPEEDS[i])
	y += ROW_GAP
	_toggle_row(p, "Subtitles", y, func() -> bool: return GameSettings.subtitles, func(on: bool) -> void:
		GameSettings.subtitles = on)
	y += ROW_GAP
	_selector_row(p, "Text speed", y, GameSettings.TEXT_SPEED_NAMES, func() -> int: return GameSettings.text_speed, func(i: int) -> void:
		GameSettings.text_speed = i)
	y += ROW_GAP
	# M6 engine: the view moves when the cursor touches the window's edge (PlanetCamera).
	_toggle_row(p, "Edge panning", y, func() -> bool: return GameSettings.edge_pan, func(on: bool) -> void:
		GameSettings.edge_pan = on)
	y += ROW_GAP * 1.4
	var note := M.label("The pace of the days applies when you next begin a journey.", M.SERIF_ITALIC, 28, Color(0.93, 0.9, 0.84, 0.7))
	note.position = Vector2(0, y)
	note.size = Vector2(ROW_W, 34)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p.add_child(note)
	return p


# --- Rows ------------------------------------------------------------------------------------------

## Every row: a Garamond italic caption on the left, the control on the right, a warm glow on hover.
func _row(page: Control, caption: String, y: float) -> Control:
	var r := Control.new()
	r.position = Vector2(0, y)
	r.size = Vector2(ROW_W, ROW_H)
	r.mouse_filter = Control.MOUSE_FILTER_PASS
	page.add_child(r)
	var l := M.label(caption, M.SERIF_ITALIC, 36, M.STONE)
	l.position = Vector2(0, 2)
	l.size = Vector2(CTRL_X - 20.0, ROW_H - 4)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	r.add_child(l)
	r.mouse_entered.connect(_glow_row.bind(r))
	return r


func _glow_row(r: Control) -> void:
	var p := r.get_global_rect().position - get_global_rect().position
	var goal := Vector2(p.x - 100.0, p.y - 8.0)
	if _row_glow.modulate.a < 0.05:
		_row_glow.position = goal
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	t.tween_property(_row_glow, "position", goal, 0.18)
	t.tween_property(_row_glow, "modulate:a", 0.32, 0.2)


func _hook_focus(r: Control, c: Control) -> void:
	c.focus_entered.connect(_glow_row.bind(r))
	c.mouse_entered.connect(_glow_row.bind(r))
	if not _first_focus.has(r.get_parent()):
		_first_focus[r.get_parent()] = c


func _slider_row(page: Control, caption: String, y: float, getter: Callable, setter: Callable) -> void:
	var r := _row(page, caption, y)
	var s := M.slider(getter.call())
	s.position = Vector2(CTRL_X, 10)
	s.size = Vector2(ROW_W - CTRL_X, 40)
	s.set_meta(&"get", getter)
	s.value_changed.connect(func(v: float) -> void:
		setter.call(v)
		_tick())
	r.add_child(s)
	_hook_focus(r, s)


func _toggle_row(page: Control, caption: String, y: float, getter: Callable, setter: Callable) -> void:
	var r := _row(page, caption, y)
	var t := M.toggle(getter.call())
	t.size = Vector2(56, 56)
	t.position = Vector2(CTRL_X + (ROW_W - CTRL_X) * 0.5 - 28.0, 2)
	t.set_meta(&"get", getter)
	t.toggled.connect(func(on: bool) -> void:
		setter.call(on)
		M.sfx(&"ui_select", -9.0))
	r.add_child(t)
	_hook_focus(r, t)


func _selector_row(page: Control, caption: String, y: float, options: Array, getter: Callable, setter: Callable) -> _Selector:
	var r := _row(page, caption, y)
	var s := _Selector.new(options)
	s.position = Vector2(CTRL_X + 40.0, 2)
	s.size = Vector2(ROW_W - CTRL_X - 80.0, 56)
	s.set_meta(&"get", getter)
	s.changed.connect(func(i: int) -> void:
		setter.call(i)
		M.sfx(&"ui_hover", -7.0))
	r.add_child(s)
	_hook_focus(r, s)
	return s


func _refresh_values() -> void:
	for page in _pages.values():
		for r in (page as Control).get_children():
			for c in r.get_children():
				if not c.has_meta(&"get"):
					continue
				var v: Variant = (c.get_meta(&"get") as Callable).call()
				if c is HSlider:
					(c as HSlider).set_value_no_signal(v)
				elif c is TextureButton:
					(c as TextureButton).set_pressed_no_signal(v)
				elif c is _Selector:
					(c as _Selector).set_index(v)


var _tick_at := 0


func _tick() -> void:
	var now := Time.get_ticks_msec()
	if now - _tick_at > 90:
		_tick_at = now
		M.sfx(&"ui_hover", -16.0)


func _changed() -> void:
	GameSettings.apply()


func _on_tab_pressed(tab: StringName) -> void:
	_select_tab(tab, true)


func _select_tab(tab: StringName, sound: bool) -> void:
	if sound and tab != _tab:
		M.sfx(&"ui_select", -8.0)
	_tab = tab
	var i := TABS.find(tab)
	for k in TABS.size():
		var b := _tab_buttons[k]
		var c := M.GOLD if k == i else M.STONE
		for state in ["font_color", "font_pressed_color"]:
			b.add_theme_color_override(state, c)
	for id in _pages:
		(_pages[id] as Control).visible = id == tab
	_row_glow.modulate.a = 0.0
	var b := _tab_buttons[i]
	var goal := Vector2(b.position.x + b.size.x * 0.5 - _tab_mark.size.x * 0.5, b.position.y + b.size.y - 8.0)
	if not visible:
		_tab_mark.position = goal
	else:
		create_tween().tween_property(_tab_mark, "position", goal, 0.25).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	# Down from the tabs goes into the page; up from the page's first row returns to the tab.
	var first: Control = _first_focus.get(_pages[tab])
	for tb in _tab_buttons:
		tb.focus_neighbor_bottom = tb.get_path_to(first) if first else tb.get_path_to(_back)
	if first:
		first.focus_neighbor_top = first.get_path_to(b)
	_back.focus_neighbor_top = NodePath()


## The pale stone plaque button (Back), lit on hover and focus.
func _plaque(text: String) -> TextureButton:
	var b := TextureButton.new()
	b.texture_normal = M.tex(M.MENUS + "plaque.png")
	b.texture_hover = M.tex(M.MENUS + "plaque_hover.png")
	b.texture_focused = b.texture_hover
	b.texture_pressed = b.texture_hover
	b.ignore_texture_size = true
	b.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	b.size = Vector2(340, 85)
	b.focus_mode = Control.FOCUS_ALL
	var l := M.label(text, M.CAPS, 30, M.INK, false)
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.offset_top = -4
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	b.add_child(l)
	b.mouse_entered.connect(func() -> void: M.sfx(&"ui_hover", -10.0))
	return b


## "‹  High  ›": a value between two leaf arrows; left/right keys or clicks change it.
class _Selector extends Control:
	signal changed(index: int)

	var options: Array
	var index := 0
	var _label: Label
	var _left: TextureButton
	var _right: TextureButton

	func _init(opts: Array) -> void:
		options = opts
		focus_mode = Control.FOCUS_ALL
		mouse_filter = Control.MOUSE_FILTER_PASS
		_left = _arrow("arrow_left.png", -1)
		_right = _arrow("arrow_right.png", 1)
		_label = MenuStyle.label(String(options[0]), MenuStyle.CAPS, 27, MenuStyle.STONE)
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		add_child(_label)
		add_child(_left)
		add_child(_right)
		resized.connect(_layout)
		ready.connect(_layout)
		focus_entered.connect(func() -> void: _label.add_theme_color_override("font_color", MenuStyle.GOLD))
		focus_exited.connect(func() -> void: _label.add_theme_color_override("font_color", MenuStyle.STONE))

	func _arrow(file: String, dir: int) -> TextureButton:
		var b := TextureButton.new()
		b.texture_normal = MenuStyle.tex(MenuStyle.MENUS + file)
		b.ignore_texture_size = true
		b.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
		b.size = Vector2(40, 54)
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(step.bind(dir))
		b.mouse_entered.connect(func() -> void: b.modulate = Color(1.25, 1.15, 0.95))
		b.mouse_exited.connect(func() -> void: b.modulate = Color.WHITE)
		return b

	func _layout() -> void:
		_left.position = Vector2(0, (size.y - 54.0) * 0.5)
		_right.position = Vector2(size.x - 40.0, (size.y - 54.0) * 0.5)
		_label.position = Vector2(40, 0)
		_label.size = Vector2(size.x - 80.0, size.y)

	func set_index(i: int) -> void:
		_layout()
		index = clampi(i, 0, options.size() - 1)
		_label.text = String(options[index])
		_left.modulate.a = 0.35 if index == 0 else 1.0
		_right.modulate.a = 0.35 if index == options.size() - 1 else 1.0

	func step(dir: int) -> void:
		var i := clampi(index + dir, 0, options.size() - 1)
		if i == index:
			return
		set_index(i)
		var t := create_tween()
		_label.pivot_offset = _label.size * 0.5
		_label.scale = Vector2(1.08, 1.08)
		t.tween_property(_label, "scale", Vector2.ONE, 0.2).set_trans(Tween.TRANS_SINE)
		changed.emit(index)

	func _gui_input(event: InputEvent) -> void:
		if event.is_action_pressed(&"ui_left"):
			step(-1)
			accept_event()
		elif event.is_action_pressed(&"ui_right"):
			step(1)
			accept_event()
		elif event.is_action_pressed(&"ui_accept"):
			step(1 if index < options.size() - 1 else -index)  # cycles round
			accept_event()
