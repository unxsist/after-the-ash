extends Node
## Dialogue (autoload): who says what, with their voice. A speaker id maps to a name, a portrait and a
## voice (the fallen god's echo speaks in ethereal chimes; villagers in a gibberish Bloom tongue), and
## the text appears through GameUI. Owned by the narrative part (the plan of milestone 5); this
## file starts as a stub with the agreed API.

signal line_started(speaker: StringName, text: String)
signal finished

var busy := false


## Says one line and waits until it is done (await Dialogue.say(...)). `at` = world position for
## positional voices (villagers); Vector3.INF = not positional (the echo).
func say(speaker: StringName, text: String, at := Vector3.INF) -> void:
	busy = true
	line_started.emit(speaker, text)
	await GameUI.say(String(speaker).capitalize(), text, null, &"echo" if speaker == &"echo" else &"villager")
	busy = false


## Plays lines in order: [{speaker, text, at (optional)}]. Emits `finished`.
func play(lines: Array) -> void:
	for l in lines:
		await say(l.speaker, l.text, l.get("at", Vector3.INF))
	finished.emit()


## A short line from someone in the world, shown as a bubble (does not block).
func bark(speaker: StringName, text: String, at: Vector3) -> void:
	GameUI.bubble(text, at)


## Lines from the shared script (assets/narrative/lines.json), by key.
func line(key: String) -> String:
	return key
