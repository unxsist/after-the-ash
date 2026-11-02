extends Node3D
## HUD test bench, without the planet: a game screenshot as the backdrop (shown on a ground plane, so
## decals and light columns sit on "ground" at y = 400 like the planet's surface) and every GameUI
## widget on top, chosen with flags. Cheap to render: iterate here, then check the real game.
##
##   godot --rendering-driver vulkan res://scenes/dev/hud_test.tscn -- --all --shot=x.png
##
## User args (after `--`):
##   --bg=PATH              backdrop image (default the working notes; relative to
##                          the repo root)
##   --say=echo|villager|system   a line of dialogue (--text=..., --speaker=..., --portrait=keeper|elder|
##                          child|gatherer|liora)
##   --objectives           the first mission's goals (one done, one in progress); --tick ticks them off
##                          one by one (live)
##   --toast                two toasts
##   --marker               a marker over the fields (--marker-at=X,Y screen fraction) and one off screen
##   --info                 the info cluster (--hour=H, --season=S, --info-tip=time|season|people|life)
##   --walk                 a walk marker (--walk-at=X,Y)
##   --bubble               villager chatter over the plaza
##   --bar                  the spell bar (with --select=ID, --mana=N)
##   --all                  everything above (the echo speaks unless --say is given)
##   --demo                 a live walkthrough of every widget in turn (for watching, not shots)
##   --selftest             checks GameUI's API (awaits, signals, replacing lines), prints PASS/FAIL, quits

## The "planet" is huge here so that up is +Y everywhere on the test ground.
const R := 20000.0
const BG := "the working notes"
const ECHO_LINE := "…you hear me, little flame? The land remembers rain. Bring it back to them."
const KEEPER_LINE := "The fields are dry, child, and the wells are low. Can you call the rain down on the terraces?"

var caster: Node = null  # Cursors look for the scene's caster; none here.
var _cam: Camera3D
var _bar: SpellBar
var _all := false


func _ready() -> void:
	_all = Shot.args.has("all")
	_build_world()
	if Shot.args.has("selftest"):
		# Calls from a scene's _ready, before GameUI's layers have joined the tree, must work.
		GameUI.notify("Early", &"info")
		GameUI.set_objectives("Early", [{id = &"e", text = "Early goal", progress = 0.5, done = false}])
		GameUI.world_marker(&"early", Vector3(0, R, 0), "Early")
		GameUI.walk_marker(Vector3(0, R, 0))
		GameUI.say("", "Early line.", null, &"echo", 0.3)
		GameUI.set_world_info({hour = 8.0, season = 0.1, people = 3, life = 0.2, mana = 1.0, mana_max = 100.0})
		_selftest.call_deferred()
		return
	if _flag("bar"):
		_build_bar()
	# GameUI builds itself deferred; start after it.
	_start.call_deferred()


func _flag(name: String) -> bool:
	return _all or Shot.args.has(name)


func _start() -> void:
	await get_tree().process_frame
	if _flag("info"):
		GameUI.set_world_info({hour = float(Shot.arg("hour", "9.5")), season = float(Shot.arg("season", "0.1")),
				people = 128, life = 0.34, mana = 60.0, mana_max = 100.0})
		if Shot.args.has("info-tip"):
			# What hovering a piece of the cluster shows (time, season, people, life).
			(GameUI.get("_info") as Node).call("_show_tip", StringName(Shot.arg("info-tip", "time")))
	if _flag("objectives"):
		GameUI.set_objectives("The First Rain", [
			{id = &"walk", text = "Walk to the shrine", progress = -1.0, done = true},
			{id = &"rain", text = "Bring rain to the terraced fields", progress = 0.4, done = false},
			{id = &"seed", text = "Plant seeds on the damp ground", progress = -1.0, done = false},
		])
		if Shot.args.has("tick"):
			_tick_through()
	if _flag("toast"):
		GameUI.notify("The fields drink", &"success")
		if not _all:
			GameUI.notify("Mana is low: wait for it to flow back", &"warning")
	if _flag("marker"):
		GameUI.world_marker(&"fields", _ground_at(_frac("marker-at", Vector2(0.895, 0.65))), "The terraces")
		GameUI.world_marker(&"shrine", Vector3(900, R, -200), "Shrine")
	if _flag("walk"):
		GameUI.walk_marker(_ground_at(_frac("walk-at", Vector2(0.54, 0.61))))
	if _flag("bubble"):
		GameUI.bubble("The water! Look, the water!", _ground_at(Vector2(0.5, 0.47)), 6.0)
	var style := StringName(Shot.arg("say", "echo" if _all else ""))
	if style != &"":
		_say(style)
	if Shot.args.has("demo"):
		_demo()


func _say(style: StringName) -> void:
	var text := String(Shot.arg("text", ECHO_LINE if style == &"echo" else KEEPER_LINE))
	var portrait: Texture2D = null
	var who := String(Shot.arg("portrait", "keeper"))
	if style == &"villager":
		portrait = load("res://assets/ui/portraits/%s.png" % who)
	var speaker := String(Shot.arg("speaker", {"keeper": "The Shrine Keeper", "elder": "The Elder",
			"child": "Little Ama", "gatherer": "Seri the Gatherer", "liora": "Liora"}.get(who, who)))
	if style == &"system":
		text = String(Shot.arg("text", "Click the land to send Liora walking."))
	await GameUI.say(speaker if style == &"villager" else "", text, portrait, style, 600.0 if Shot.active() else 0.0)


func _tick_through() -> void:
	await get_tree().create_timer(2.0).timeout
	for i in 6:
		GameUI.update_objective(&"rain", 0.4 + 0.1 * (i + 1))
		await get_tree().create_timer(0.4).timeout
	GameUI.update_objective(&"rain", 1.0, true)
	GameUI.notify("The fields drink", &"success")
	await get_tree().create_timer(3.0).timeout
	GameUI.update_objective(&"seed", -1.0, true)


func _demo() -> void:
	var t := get_tree()
	while true:
		await GameUI.say("", ECHO_LINE, null, &"echo")
		GameUI.set_objectives("The First Rain", [
			{id = &"walk", text = "Walk to the shrine", progress = -1.0, done = false},
			{id = &"rain", text = "Bring rain to the terraced fields", progress = 0.0, done = false},
		])
		await GameUI.say("", "Click the land to send Liora walking.", null, &"system")
		GameUI.walk_marker(_ground_at(Vector2(0.55, 0.6)))
		await t.create_timer(1.5).timeout
		GameUI.update_objective(&"walk", -1.0, true)
		await GameUI.say("The Shrine Keeper", KEEPER_LINE, load("res://assets/ui/portraits/keeper.png"))
		GameUI.world_marker(&"fields", _ground_at(Vector2(0.2, 0.55)), "The terraces")
		GameUI.highlight_spell(&"rain")
		for i in 10:
			GameUI.update_objective(&"rain", (i + 1) * 0.1)
			await t.create_timer(0.5).timeout
		GameUI.highlight_spell(&"")
		GameUI.update_objective(&"rain", 1.0, true)
		GameUI.notify("The fields drink", &"success")
		GameUI.clear_marker(&"fields")
		GameUI.bubble("Rain! It's raining!", _ground_at(Vector2(0.62, 0.5)), 4.0)
		await GameUI.say("Little Ama", "Did you do that? Can you make flowers too?", load("res://assets/ui/portraits/child.png"))
		await t.create_timer(2.0).timeout
		GameUI.clear_objectives()
		GameUI.set_hud_visible(false)
		await t.create_timer(2.0).timeout
		GameUI.set_hud_visible(true)
		await t.create_timer(2.0).timeout


# --- The stage -------------------------------------------------------------------------------------

func _build_world() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.BLACK
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-60, 30, 0)
	sun.light_energy = 1.0
	add_child(sun)

	_cam = Camera3D.new()
	_cam.fov = 50.0
	_cam.near = 0.5
	_cam.far = 4000.0
	add_child(_cam)
	# --cam-scale=K backs the camera off (the game's village view sits farther away than the backdrop's).
	var k := float(Shot.arg("cam-scale", "1"))
	_cam.look_at_from_position(Vector3(0, R + 120.0 * k, 110.0 * k), Vector3(0, R, 0), Vector3.UP)
	_cam.current = true

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(4000, 4000)
	ground.mesh = plane
	ground.position = Vector3(0, R, 0)
	var m := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = GROUND_SHADER
	m.shader = sh
	m.set_shader_parameter("backdrop", _backdrop())
	ground.material_override = m
	add_child(ground)


func _backdrop() -> Texture2D:
	var path := String(Shot.arg("bg", BG))
	if not path.is_absolute_path():
		path = ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	var img := Image.load_from_file(path) if FileAccess.file_exists(path) else null
	if img == null:
		push_warning("hud_test: no backdrop at %s" % path)
		img = Image.create(16, 9, false, Image.FORMAT_RGB8)
		img.fill(Color(0.3, 0.42, 0.3))
	return ImageTexture.create_from_image(img)


## The ground under a point of the screen (fractions of the view), for the view's aspect (the shot's
## when shooting: the window may be any shape).
func _ground_at(f: Vector2) -> Vector3:
	var vp := Shot.ui_parent()
	var size := (vp as Viewport).get_visible_rect().size if vp is Viewport else Vector2(1920, 1080)
	var aspect := size.x / size.y
	var th := tan(deg_to_rad(_cam.fov) * 0.5)
	var d := Vector3((f.x * 2.0 - 1.0) * th * aspect, (1.0 - f.y * 2.0) * th, -1.0)
	var dir := (_cam.global_basis * d).normalized()
	var from := _cam.global_position
	var t := (R - from.y) / dir.y if absf(dir.y) > 1e-4 else 100.0
	return from + dir * t


func _frac(key: String, default: Vector2) -> Vector2:
	var s := String(Shot.arg(key, ""))
	if s == "":
		return default
	var p := s.split(",")
	return Vector2(float(p[0]), float(p[1]))


func _build_bar() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 8
	Shot.ui_parent().add_child.call_deferred(layer)
	_bar = SpellBar.new()
	layer.add_child(_bar)
	var mana := float(Shot.arg("mana", "60"))
	_bar.set_mana(mana, SpellDefs.MANA_MAX)
	for id in SpellDefs.ORDER:
		_bar.set_affordable(id, float(SpellDefs.SPELLS[id]["cost"]) <= mana)
	var sel := StringName(Shot.arg("select", ""))
	if SpellDefs.SPELLS.has(sel):
		_bar.set_selected(sel)
	if Shot.args.has("highlight"):
		_bar.set_highlight.call_deferred(StringName(Shot.arg("highlight", "rain")))


# --- Self test -------------------------------------------------------------------------------------

func _selftest() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var fails: Array[String] = []
	GameUI.hide_say()  # the early line from _ready
	await get_tree().process_frame
	var done_count := [0]
	GameUI.say_done.connect(func() -> void: done_count[0] += 1)

	# A short line ends by itself and emits say_done once.
	var t0 := Time.get_ticks_msec()
	await GameUI.say("Test", "Hello there.", null, &"villager", 0.5)
	var dt := (Time.get_ticks_msec() - t0) / 1000.0
	if dt < 0.4 or dt > 3.0:
		fails.append("duration line took %.2f s" % dt)
	if done_count[0] != 1:
		fails.append("say_done fired %d times (want 1)" % done_count[0])

	# A new line replaces the current one; both callers resume.
	var resumed := [0]
	var first := func() -> void:
		await GameUI.say("", "A long first line that would take a while to finish typing out.", null, &"echo", 30.0)
		resumed[0] += 1
	first.call()
	await get_tree().process_frame
	var second := func() -> void:
		await GameUI.say("", "The second line.", null, &"system", 0.4)
		resumed[0] += 1
	second.call()
	await get_tree().create_timer(2.5).timeout
	if resumed[0] != 2:
		fails.append("replaced lines resumed %d callers (want 2)" % resumed[0])

	# hide_say ends a line at once.
	var hidden := [false]
	var third := func() -> void:
		await GameUI.say("", "Hidden soon.", null, &"echo", 30.0)
		hidden[0] = true
	third.call()
	await get_tree().process_frame
	GameUI.hide_say()
	await get_tree().process_frame
	if not hidden[0]:
		fails.append("hide_say did not end the line")
	if GameUI.is_saying():
		fails.append("still saying after hide_say")

	# Space skips: first completes the typing, then ends the line.
	var skipped := [false]
	var fourth := func() -> void:
		await GameUI.say("", "Skip me with the space bar, please.", null, &"villager", 30.0)
		skipped[0] = true
	fourth.call()
	await get_tree().process_frame
	for i in 2:
		var ev := InputEventKey.new()
		ev.keycode = KEY_SPACE
		ev.physical_keycode = KEY_SPACE
		ev.pressed = true
		Input.parse_input_event(ev)
		await get_tree().process_frame
		var up := ev.duplicate() as InputEventKey
		up.pressed = false
		Input.parse_input_event(up)
		await get_tree().process_frame
	await get_tree().process_frame
	if not skipped[0]:
		fails.append("two presses of Space did not end the line")

	# Objectives, toasts, markers, info and visibility don't error.
	GameUI.set_objectives("Test", [{id = &"a", text = "One", progress = 0.2, done = false},
			{id = &"b", text = "Two", progress = -1.0, done = false}])
	GameUI.update_objective(&"a", 0.8)
	GameUI.update_objective(&"a", 1.0, true)
	GameUI.update_objective(&"missing", 0.5)
	GameUI.notify("A toast", &"success")
	GameUI.notify("Another", &"warning")
	GameUI.world_marker(&"m", Vector3(0, R, 0), "Here")
	GameUI.world_marker(&"m", Vector3(10, R, 0), "There")
	GameUI.walk_marker(Vector3(0, R, 0))
	GameUI.bubble("Hi", Vector3(0, R, 0), 1.0)
	GameUI.set_world_info({hour = 13.0, season = 0.6, people = 12, life = 0.5, mana = 10.0, mana_max = 100.0})
	GameUI.set_hud_visible(false)
	if GameUI.is_hud_visible():
		fails.append("set_hud_visible(false) ignored")
	GameUI.set_hud_visible(true)
	GameUI.clear_marker(&"m")
	GameUI.clear_objectives()
	await get_tree().create_timer(0.5).timeout

	if fails.is_empty():
		print("hud_test selftest: PASS")
	else:
		for f in fails:
			print("hud_test selftest FAIL: ", f)
	get_tree().quit(0 if fails.is_empty() else 1)


## The backdrop on the ground: black albedo (so decals tint it and light shows them) and the image as
## emission at its screen position, so the ground looks exactly like the screenshot.
const GROUND_SHADER := """shader_type spatial;
render_mode specular_disabled;
uniform sampler2D backdrop : source_color, filter_linear;
void fragment() {
	ALBEDO = vec3(0.0);
	ROUGHNESS = 1.0;
	EMISSION = texture(backdrop, SCREEN_UV).rgb;
}"""
