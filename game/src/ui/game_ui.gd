extends Node
## GameUI (autoload): the in-game HUD facade. Everything that shows information during play goes
## through here, so missions, dialogue and Main never touch HUD nodes directly. Owned by the HUD
## part (see the plan of milestone 5). The pieces live in src/ui/hud/ (painted art in
## assets/ui/hud/, made by art/tools/hud_assets.py from art/inbox/hud_*):
##
##   - dialogue (`say`): the fallen god's echo (centred, luminous, no frame), villagers (portrait,
##     name plate, glass plate) and system hints; typed out, skipped with a click or Space
##   - bubbles: villager chatter floating over the world
##   - objectives (top right), toasts (top centre), the info cluster (top left: day and season dial,
##     people, life)
##   - world markers (a column of light plus an arrow at the screen edge when off screen), the walk
##     marker (a ring of light on the ground), cursor states
##
## Everything lays out at the 1920x1080 base and lives under Shot.ui_parent() (so `--ui` screenshots
## include it). The HUD's controls are in the `hud` group (the cinematic hides it); dialogue is not,
## so the echo can speak over a cinematic.

## A line of dialogue finished showing (or was skipped).
signal say_done
## (internal) the current line ended; every waiting say() checks whether it was its own.
signal _line_closed

const DialogueBox := preload("res://src/ui/hud/dialogue_box.gd")
const Bubbles := preload("res://src/ui/hud/bubbles.gd")
const Objectives := preload("res://src/ui/hud/objectives.gd")
const Toasts := preload("res://src/ui/hud/toasts.gd")
const InfoCluster := preload("res://src/ui/hud/info_cluster.gd")
const Markers := preload("res://src/ui/hud/markers.gd")
const WalkMarker := preload("res://src/ui/hud/walk_marker.gd")
const Cursors := preload("res://src/ui/hud/cursors.gd")
const LioraLocator := preload("res://src/ui/hud/liora_locator.gd")

## Canvas layers: world overlays under the HUD, the spell bar (Caster) at 8, dialogue above it.
const LAYER_WORLD := 6
const LAYER_HUD := 7
const LAYER_TALK := 9

var _world_layer: CanvasLayer
var _hud_layer: CanvasLayer
var _talk_layer: CanvasLayer
var _hud: Control
var _dialogue: DialogueBox
var _bubbles: Bubbles
var _objectives: Objectives
var _toasts: Toasts
var _info: InfoCluster
var _locator: Control  # where Liora is (a glyph over her head, her portrait at the edge when off screen)
var _markers: Markers
var _world3d: Node3D
var _walk: WalkMarker
var _cursors: Cursors
var _hud_visible := true
var _line := 0          # the line being shown; each say() waits for its own to end
var _ended := 0
var _playing := false   # set_world_info has been called: the game is being played
var _scene_id := 0      # the current scene; a new one resets the HUD


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()


## A new scene (back to the title, a reload) starts with a clean HUD.
func _process(_delta: float) -> void:
	var scene := get_tree().current_scene
	var id := scene.get_instance_id() if scene else 0
	if id != _scene_id:
		if _scene_id != 0:
			reset()
		_scene_id = id


## Clears everything: dialogue, bubbles, objectives, toasts, markers, the info cluster.
func reset() -> void:
	hide_say()
	_bubbles.clear()
	_objectives.clear()
	_toasts.clear()
	_markers.clear_all()
	_info.reset()
	_playing = false
	_cursors.force(&"")
	if not _hud_visible:
		set_hud_visible(true)


## Everything is built at once (so the API works from any scene's _ready); the layers and the world
## node join the tree at the end of the frame (the root is busy while autoloads and scenes set up).
func _build() -> void:
	var parent := Shot.ui_parent()
	_world_layer = _layer(LAYER_WORLD, parent)
	_hud_layer = _layer(LAYER_HUD, parent)
	_talk_layer = _layer(LAYER_TALK, parent)

	_markers = Markers.new()
	_markers.add_to_group(&"hud")
	_world_layer.add_child(_markers)
	_bubbles = Bubbles.new()
	_world_layer.add_child(_bubbles)

	_hud = _full_rect(Control.new())
	_hud.name = "Hud"
	_hud.add_to_group(&"hud")
	_hud_layer.add_child(_hud)
	_info = InfoCluster.new()
	_hud.add_child(_info)
	_objectives = Objectives.new()
	_hud.add_child(_objectives)
	_toasts = Toasts.new()
	_hud.add_child(_toasts)
	_locator = LioraLocator.new()
	_hud.add_child(_locator)

	_dialogue = DialogueBox.new()
	_dialogue.ended.connect(_on_line_ended)
	_talk_layer.add_child(_dialogue)

	_world3d = Node3D.new()
	_world3d.name = "HudWorld"
	get_tree().root.add_child.call_deferred(_world3d)
	_markers.world3d = _world3d
	_cursors = Cursors.new()
	add_child(_cursors)


func _layer(index: int, parent: Node) -> CanvasLayer:
	var l := CanvasLayer.new()
	l.layer = index
	l.add_to_group(&"persistent_ui")  # outlives scene reloads (the pause menu's quit to title)
	parent.add_child.call_deferred(l)
	return l


static func _full_rect(c: Control) -> Control:
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


# --- Dialogue --------------------------------------------------------------------------------------

## Shows a line of dialogue: speaker name plate, portrait, text (typed out), for `duration` seconds
## (0 = from the text length). `style` is &"echo" (the fallen god: ethereal, centred, no portrait frame),
## &"villager" or &"system". A click on the line or Space first completes the typing, then ends it.
## Awaitable: returns when the line ends (and emits `say_done`). A new line replaces the current one.
func say(speaker_name: String, text: String, portrait: Texture2D = null, style := &"villager", duration := 0.0) -> void:
	if _line > _ended:
		_end_line(false)
	_line += 1
	var mine := _line
	_dialogue.show_line(speaker_name, text, portrait, style, duration)
	while _ended < mine:
		await _line_closed
	say_done.emit()


func hide_say() -> void:
	if _dialogue and _line > _ended:
		_end_line(true)


func _end_line(fade: bool) -> void:
	_dialogue.end_line(fade)


func _on_line_ended() -> void:
	_ended = _line
	_line_closed.emit()


## True while a line is showing.
func is_saying() -> bool:
	return _line > _ended


## A short subtitle floating above someone in the world (villager chatter).
func bubble(text: String, world_pos: Vector3, duration := 3.0) -> void:
	_bubbles.add(text, world_pos, duration)


# --- Objectives and toasts -------------------------------------------------------------------------

## Objectives: items = [{id: StringName, text: String, progress: float (-1 = none, 0..1), done: bool}].
func set_objectives(title: String, items: Array) -> void:
	_objectives.set_objectives(title, items)


func update_objective(id: StringName, progress: float = -1.0, done := false) -> void:
	_objectives.update(id, progress, done)


func clear_objectives() -> void:
	_objectives.clear()


## A toast in the corner: kind = &"info" | &"success" | &"warning".
func notify(text: String, kind := &"info") -> void:
	_toasts.add(text, kind)


# --- The world -------------------------------------------------------------------------------------

## A beacon in the world pointing at an objective (a soft light column plus an edge-of-screen arrow
## when off screen). `pos` is a point on the ground; calling again with the same id moves it.
func world_marker(id: StringName, pos: Vector3, label := "") -> void:
	_markers.set_marker(id, pos, label)


func clear_marker(id: StringName) -> void:
	_markers.clear_marker(id)


## Liora, so the HUD can always show where she is (Main calls this once she exists).
func track_hero(node: Node3D) -> void:
	_locator.hero = node


## The camera glides back to Liora.
func find_hero() -> void:
	_locator.find_her()


## Where Liora was sent (a small ring on the ground, fading).
func walk_marker(pos: Vector3) -> void:
	if _walk == null:
		_walk = WalkMarker.new()
		_world3d.add_child(_walk)
	_walk.ping(pos)


# --- The HUD as a whole ----------------------------------------------------------------------------

## Hides or shows the HUD (info, objectives, toasts, markers and the spell bar), fading. Dialogue and
## bubbles stay: the echo may speak over a cinematic.
func set_hud_visible(on: bool) -> void:
	if on == _hud_visible:
		return
	_hud_visible = on
	for c: CanvasItem in [_hud, _markers]:
		_fade(c, on)
	for bar in get_tree().get_nodes_in_group(&"spell_bar"):
		_fade(bar as CanvasItem, on)


func is_hud_visible() -> bool:
	return _hud_visible


func _fade(c: CanvasItem, on: bool) -> void:
	if c == null:
		return
	if not c.is_inside_tree():
		c.modulate.a = 1.0 if on else 0.0
		return
	var tw := c.create_tween()
	tw.tween_property(c, "modulate:a", 1.0 if on else 0.0, 0.35 if on else 0.25)


## Main feeds the info cluster every second or so.
## {hour: float, season: float, people: int, life: float (0..1), mana: float, mana_max: float}
## Milestone 6 (people): plus Tribe.summary() (water, food, food_days, homes_free, homeless, thirsty, hungry,
## mood, births, losses, open_water, yield, eats, building, ...), shown as the info cluster's needs row.
func set_world_info(info: Dictionary) -> void:
	_info.set_info(info)
	if not _playing:
		_playing = true
		_cursors.enable()
		if Shot.args.has("hud-sample"):
			_dev_sample.call_deferred()


# --- Extras (beyond the m5 contract) ---------------------------------------------------------------

## Draws the eye to a spell medallion (tutorials): a slow golden pulse until cleared with &"".
func highlight_spell(id: StringName) -> void:
	for bar in get_tree().get_nodes_in_group(&"spell_bar"):
		if bar.has_method("set_highlight"):
			bar.call("set_highlight", id)


## Forces a cursor state (&"default", &"cast", &"walk", &"hover", &"invalid"), or &"" for automatic.
func set_cursor(state: StringName) -> void:
	_cursors.force(state)


# --- Input -----------------------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if _dialogue == null or not is_saying() or get_tree().paused:
		return
	var k := event as InputEventKey
	if k and k.pressed and not k.echo and (k.physical_keycode == KEY_SPACE or k.keycode == KEY_SPACE):
		_dialogue.skip()
		get_viewport().set_input_as_handled()


# --- Dev -------------------------------------------------------------------------------------------

## `--hud-sample[=echo|villager|system]` (main.tscn): once play starts, sample goals, a line, a toast,
## a marker, chatter and a walk ring around the middle of the view, for screenshots of the HUD in the
## real game.
func _dev_sample() -> void:
	# Wait for the camera to settle into its view (the first frames may still be the loading pose).
	var still := 0
	var last := Transform3D()
	for i in 300:
		await get_tree().process_frame
		var cam := Shot.view_camera()
		if cam == null:
			continue
		var t := cam.global_transform
		still = still + 1 if t.origin.distance_to(last.origin) < 0.05 and t.basis.z.dot(last.basis.z) > 0.99999 else 0
		last = t
		if still >= 3:
			break
	set_objectives("The First Rain", [
		{id = &"walk", text = "Walk to the shrine", progress = -1.0, done = true},
		{id = &"rain", text = "Bring rain to the terraced fields", progress = 0.4, done = false},
		{id = &"seed", text = "Plant seeds on the damp ground", progress = -1.0, done = false},
	])
	notify("The fields drink", &"success")
	var mark := _ground_at_screen(Vector2(0.74, 0.5))
	if mark != Vector3.ZERO:
		world_marker(&"sample", mark, "The terraces")
	var chat := _ground_at_screen(Vector2(0.4, 0.42))
	if chat != Vector3.ZERO:
		bubble("The water! Look, the water!", chat, 600.0)
	var walk := _ground_at_screen(Vector2(0.52, 0.6))
	if walk != Vector3.ZERO:
		walk_marker(walk)
	match String(Shot.arg("hud-sample", "")):
		"villager":
			say("The Shrine Keeper", "The fields are dry, child, and the wells are low. Can you call the rain down on the terraces?",
					load("res://assets/ui/portraits/keeper.png"), &"villager", 600.0)
		"system":
			say("", "Click the land to send Liora walking.", null, &"system", 600.0)
		"none":
			pass
		_:
			say("", "…you hear me, little flame? The land remembers rain. Bring it back to them.", null, &"echo", 600.0)


## The planet's surface under a point of the view (fractions), or Vector3.ZERO.
func _ground_at_screen(f: Vector2) -> Vector3:
	var cam := Shot.view_camera()
	var scene := get_tree().current_scene
	if cam == null or scene == null:
		return Vector3.ZERO
	var data: Object = scene.get("data")
	var size := cam.get_viewport().get_visible_rect().size
	var from := cam.project_ray_origin(f * size)
	var dir := cam.project_ray_normal(f * size)
	var r := 400.0
	var p := Vector3.ZERO
	for i in 4:
		var b := from.dot(dir)
		var disc := b * b - (from.length_squared() - r * r)
		if disc < 0.0:
			return Vector3.ZERO
		p = from + dir * (-b - sqrt(disc))
		if data and data.has_method("height_at"):
			r = float(data.get("radius")) + maxf(float(data.call("height_at", p.normalized())), 0.0)
	return p
