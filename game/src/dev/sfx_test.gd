extends Node3D
## Plays every Milestone 2 sound in turn for manual listening, then quits.
##   godot --path game res://scenes/dev/sfx_test.tscn
## Sounds are played positionally at several distances from the camera at the origin (the camera is the
## listener); the ambience loops follow, each faded in through Soundscape. Prints what it plays.
## `-- --quick` shortens every wait to 0.4 s, to check the code paths without listening.
## Add `-- --only=thunder,sprout` to play just those ids.

const DISTANCES := [30.0, 120.0, 240.0]  # metres in front of the camera, cycled per sound
const LOOP_ORDER: Array[String] = ["rain", "river", "lava"]

var _quick := false


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	_quick = "--quick" in args
	var only: PackedStringArray = []
	for a in args:
		if a.begins_with("--only="):
			only = a.substr(7).split(",")
	await get_tree().process_frame
	var n := 0
	for id in Sfx.IDS:
		if not only.is_empty() and not String(id) in only:
			continue
		var dist: float = DISTANCES[n % DISTANCES.size()]
		n += 1
		# Variations of an id play one after the other so each is heard.
		var plays := 2 if String(id) == "thunder" else 1
		for k in plays:
			print("sfx %-14s at %3.0f m (%.1f s)" % [id, dist, Sfx.length_of(id)])
			Sfx.play(id, Vector3(0.0, 0.0, -dist))
			await _wait(Sfx.length_of(id) + 0.6)
	print("sfx flat: cast_bloom, then spell_denied")
	Sfx.play(&"cast_bloom")
	await _wait(1.0)
	Sfx.play(&"spell_denied", Vector3.INF, -3.0)
	await _wait(1.0)
	if only.is_empty():
		await _loops()
	print("sfx_test done")
	get_tree().quit()


func _loops() -> void:
	var soundscape := Soundscape.new()
	add_child(soundscape)
	if soundscape.is_muted():
		return
	soundscape.ambience_tau = 0.4
	for loop in LOOP_ORDER:
		print("loop %s" % loop)
		var setter := Callable(soundscape, "set_" + loop)
		setter.call(1.0)
		await _wait(4.0)
		setter.call(0.0)
		await _wait(0.8)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(0.4 if _quick else seconds).timeout
