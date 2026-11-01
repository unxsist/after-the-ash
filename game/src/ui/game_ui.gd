extends Node
## GameUI (autoload): the in-game HUD facade. Everything that shows information during play goes
## through here, so missions, dialogue and Main never touch HUD nodes directly. Owned by the HUD
## part (see the plan of milestone 5); this file starts as a stub with the agreed API.

## A line of dialogue finished showing (or was skipped).
signal say_done

## Shows a line of dialogue: speaker name plate, portrait, text (typed out), for `duration` seconds
## (0 = from the text length). `style` is &"echo" (the fallen god: ethereal, centred, no portrait frame),
## &"villager" or &"system".
func say(speaker_name: String, text: String, portrait: Texture2D = null, style := &"villager", duration := 0.0) -> void:
	print("[GameUI.say] %s: %s" % [speaker_name, text])
	await get_tree().create_timer(duration if duration > 0.0 else 1.5 + text.length() * 0.05).timeout
	say_done.emit()


func hide_say() -> void:
	pass


## A short subtitle floating above someone in the world (villager chatter).
func bubble(text: String, world_pos: Vector3, duration := 3.0) -> void:
	print("[GameUI.bubble] ", text)


## Objectives: items = [{id: StringName, text: String, progress: float (-1 = none, 0..1), done: bool}].
func set_objectives(title: String, items: Array) -> void:
	print("[GameUI.objectives] ", title, " ", items)


func update_objective(id: StringName, progress: float = -1.0, done := false) -> void:
	pass


func clear_objectives() -> void:
	pass


## A toast in the corner: kind = &"info" | &"success" | &"warning".
func notify(text: String, kind := &"info") -> void:
	print("[GameUI.notify] ", text)


## A beacon in the world pointing at an objective (a soft light column plus an edge-of-screen arrow
## when off screen).
func world_marker(id: StringName, pos: Vector3, label := "") -> void:
	pass


func clear_marker(id: StringName) -> void:
	pass


## Where the heroine was sent (a small ring on the ground, fading).
func walk_marker(pos: Vector3) -> void:
	pass


func set_hud_visible(on: bool) -> void:
	pass


## Main feeds the info cluster every second or so.
func set_world_info(info: Dictionary) -> void:
	pass  # {hour: float, season: float, people: int, life: float (0..1), mana: float, mana_max: float}
