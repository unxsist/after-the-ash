extends Node
## Dev: loads every script under res://src with the autoloads present and reports the ones that fail to
## compile (godot --headless res://scenes/dev/perf_check.tscn). Broader than compile_check, which lists a few.

func _ready() -> void:
	var bad: PackedStringArray = []
	var n := 0
	for path in _scripts("res://src"):
		n += 1
		var s: Script = load(path)
		if s == null or not s.can_instantiate():
			bad.append(path)
	print("perf_check: %d scripts, %s" % [n, "PASS" if bad.is_empty() else "FAIL " + ", ".join(bad)])
	get_tree().quit(bad.size())


func _scripts(dir: String) -> PackedStringArray:
	var out: PackedStringArray = []
	for d in DirAccess.get_directories_at(dir):
		out.append_array(_scripts(dir.path_join(d)))
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	return out
