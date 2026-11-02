extends Node
## Dev: loads scripts with the autoloads present and reports compile errors (godot --headless res://scenes/dev/compile_check.tscn).

func _ready() -> void:
	var bad := 0
	for p in ["res://src/tribe/village.gd", "res://src/tribe/tribe.gd", "res://src/tribe/crowd.gd",
			"res://src/spells/caster.gd", "res://src/save/save_game.gd", "res://src/tribe/tribe_defs.gd", "res://src/main.gd"]:
		var s: Script = load(p)
		if s == null or not s.can_instantiate():
			print("compile_check: FAIL ", p)
			bad += 1
	print("compile_check: ", "PASS" if bad == 0 else "FAIL")
	get_tree().quit(bad)
