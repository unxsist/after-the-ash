extends Node
## Dev: loads scripts with the autoloads present and reports compile errors (godot --headless res://scenes/dev/compile_check.tscn).

func _ready() -> void:
	var bad := 0
	for p in ["res://src/tribe/village.gd", "res://src/tribe/tribe.gd", "res://src/tribe/crowd.gd",
			"res://src/spells/caster.gd", "res://src/save/save_game.gd", "res://src/tribe/tribe_defs.gd", "res://src/main.gd",
			"res://src/mission/mission_director.gd", "res://src/mission/first_rain.gd", "res://src/narrative/dialogue.gd",
			"res://src/ui/game_ui.gd", "res://src/ui/spell_bar.gd", "res://src/fx/spell_fx.gd",
			"res://src/camera/planet_camera.gd", "res://src/sim/world_sim.gd", "res://src/planet/scatter.gd",
			# M7 dynamics
			"res://src/sim/spell_physics.gd", "res://src/sim/world_reactions.gd", "res://src/sim/dyn_demo.gd",
			"res://src/sim/sim_lab.gd", "res://src/sky/weather.gd",
			# M7 light
			"res://src/ui/game_settings.gd", "res://src/sky/time_of_day.gd", "res://src/sky/atmosphere_effect.gd",
			"res://src/dev/perf_views.gd", "res://src/dev/perf_warmup.gd", "res://src/dev/perf_sky_test.gd",
			"res://src/dev/perf_run.gd",
			# M8 missions
			"res://src/mission/roots_wind.gd", "res://src/mission/mission_places.gd", "res://src/sim/ash_wind.gd",
			"res://src/fx/ash_wind_fx.gd", "res://src/narrative/speakers.gd",
			# M8 opening
			"res://src/intro/opening.gd", "res://src/intro/opening_overlay.gd", "res://src/intro/opening_fx.gd",
			"res://src/ui/title_screen.gd"]:
		var s: Script = load(p)
		if s == null or not s.can_instantiate():
			print("compile_check: FAIL ", p)
			bad += 1
	print("compile_check: ", "PASS" if bad == 0 else "FAIL")
	get_tree().quit(bad)
