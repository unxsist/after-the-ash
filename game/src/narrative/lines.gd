extends RefCounted
## The shared script, assets/narrative/lines.json: {lines: {key: {speaker, text} | text}}.
##
## Keys are dotted: `arrival.1`, `shrine.meet.2`, `bark.child.3`, `hint.rain.1`, `objective.rain`. A key
## with numbered children (`bark.child` -> bark.child.1..N) is a group: `entry(group)` picks one at random
## (never the same twice in a row), `sequence(group)` lists them in order. A plain-string entry takes its
## speaker from the key: bark.<speaker>.* (event barks like bark.rain.* default to `villager`),
## hint.* = echo.
## Texts may start with an {emotion} tag; `split_tag()` separates it.

const Speakers := preload("res://src/narrative/speakers.gd")
const PATH := "res://assets/narrative/lines.json"

var _lines := {}      # key -> {speaker: StringName, text: String}
var _by_text := {}    # text (with and without its tag) -> key, for voices made per line (the echo's)
var _last := {}       # group -> last key picked
var _hint_next := {}  # group -> index of the next hint


func _init(path := PATH) -> void:
	if not FileAccess.file_exists(path):
		push_warning("Dialogue: no script at %s" % path)
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or not data.has("lines"):
		push_warning("Dialogue: can't read %s" % path)
		return
	for key: String in data.lines:
		var e: Variant = data.lines[key]
		if e is String:
			_lines[key] = {"speaker": _speaker_from_key(key), "text": e}
		elif e is Dictionary:
			_lines[key] = {"speaker": StringName(e.get("speaker", _speaker_from_key(key))), "text": String(e.get("text", ""))}
		else:
			continue
		var t: String = _lines[key].text
		_by_text[t] = key
		_by_text[split_tag(t)[0]] = key


static func _speaker_from_key(key: String) -> StringName:
	var parts := key.split(".")
	if parts[0] == "hint":
		return &"echo"
	if parts[0] == "bark" and parts.size() > 2:
		if parts[1] in Speakers.ALL:
			return StringName(parts[1])
		return &"villager"
	return &"system"


## The key of a line by its text (with or without its {emotion} tag); "" when it isn't in the script.
func key_of(text: String) -> String:
	return _by_text.get(text, _by_text.get(split_tag(text)[0], ""))


func has(key: String) -> bool:
	return _lines.has(key) or not _children(key).is_empty()


func keys() -> Array:
	return _lines.keys()


## The keys of a group in order: `arrival` -> [arrival.1, arrival.2, ...] (numbered children only).
func _children(group: String) -> Array:
	var out := []
	var n := 1
	while _lines.has("%s.%d" % [group, n]):
		out.append("%s.%d" % [group, n])
		n += 1
	return out


## The entry {key, speaker, text} for a key, or for a random member of a group. {} if unknown.
func entry(key: String) -> Dictionary:
	if _lines.has(key):
		var e: Dictionary = _lines[key]
		return {"key": key, "speaker": e.speaker, "text": e.text}
	var kids := _children(key)
	if kids.is_empty():
		return {}
	var pick: String = kids.pick_random()
	if kids.size() > 1:
		while pick == _last.get(key, ""):
			pick = kids.pick_random()
	_last[key] = pick
	return entry(pick)


## The entries of a group in order (the beats of a mission step).
func sequence(group: String) -> Array:
	var out := []
	for k: String in _children(group):
		out.append(entry(k))
	return out


## The next hint of a group, in order, starting over after the last: hint.rain.1, .2, .3, .1, ...
func next_hint(group: String) -> Dictionary:
	var kids := _children(group)
	if kids.is_empty():
		return entry(group)
	var i: int = _hint_next.get(group, 0) % kids.size()
	_hint_next[group] = i + 1
	return entry(kids[i])


## "{worried}The wells are low." -> ["The wells are low.", &"worried"]. No tag: the emotion is &"".
static func split_tag(text: String) -> Array:
	var t := text.strip_edges()
	if t.begins_with("{"):
		var close := t.find("}")
		if close > 1:
			return [t.substr(close + 1).strip_edges(), StringName(t.substr(1, close - 1).strip_edges().to_lower())]
	return [t, &""]


## Guesses an emotion for an untagged line from its punctuation.
static func guess_emotion(text: String) -> StringName:
	var t := text.strip_edges()
	if t.ends_with("?"):
		return &"question"
	if t.ends_with("!"):
		return &"happy"
	return &"calm"

