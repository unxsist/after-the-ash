extends Control
## Manual test for Soundscape: sliders for the four parameters; "Auto" sweeps them slowly.
## Run: godot --path game res://scenes/dev/sound_test.tscn  (add `-- --mute` to check it stays silent).

var _scape: Soundscape
var _auto := true
var _sliders := {}
var _t := 0.0


func _ready() -> void:
	_scape = Soundscape.new()
	add_child(_scape)
	var box := VBoxContainer.new()
	box.position = Vector2(24, 24)
	box.custom_minimum_size = Vector2(420, 0)
	add_child(box)
	for key: String in ["altitude", "night", "coast", "life"]:
		var row := HBoxContainer.new()
		var label := Label.new()
		label.text = key
		label.custom_minimum_size = Vector2(80, 0)
		var slider := HSlider.new()
		slider.min_value = 0.0
		slider.max_value = 1.0
		slider.step = 0.01
		slider.custom_minimum_size = Vector2(300, 0)
		slider.value_changed.connect(_on_slider.bind(key))
		row.add_child(label)
		row.add_child(slider)
		box.add_child(row)
		_sliders[key] = slider
	var auto := CheckButton.new()
	auto.text = "Auto sweep"
	auto.button_pressed = true
	auto.toggled.connect(func(on: bool) -> void: _auto = on)
	box.add_child(auto)
	if _scape.is_muted():
		var note := Label.new()
		note.text = "(muted: --mute or screenshot mode)"
		box.add_child(note)


func _process(delta: float) -> void:
	if not _auto:
		return
	_t += delta
	# Different periods so every combination turns up (a full cycle is a few minutes).
	_set_slider("altitude", 0.5 - 0.5 * cos(_t * TAU / 70.0))
	_set_slider("night", 0.5 - 0.5 * cos(_t * TAU / 50.0))
	_set_slider("coast", 0.5 - 0.5 * cos(_t * TAU / 33.0))
	_set_slider("life", 0.5 - 0.5 * cos(_t * TAU / 90.0))


func _set_slider(key: String, v: float) -> void:
	(_sliders[key] as HSlider).value = v


func _on_slider(v: float, key: String) -> void:
	match key:
		"altitude": _scape.set_altitude(v)
		"night": _scape.set_night(v)
		"coast": _scape.set_coast(v)
		"life": _scape.set_life(v)
