class_name MissionStep
extends RefCounted
## One step of a mission (run by MissionDirector): story lines when it starts, an objective with an
## optional progress bar and world marker, a completion condition polled from the world, hints for a
## player who is idle or stuck, and a small celebration when it is done.
##
## Lines are dictionaries {speaker, key, text}: `key` is looked up in the shared script
## (assets/narrative/lines.json, through Dialogue.line) and `text` is the fallback when it is missing.

var id: StringName
## Objective tracker text ("" = a story beat with no objective of its own).
var objective := ""
## () -> float: 0..1 shown as a bar on the objective, or -1 for none. Empty = no bar.
var progress := Callable()
## () -> bool: polled a few times a second once the intro has played. Empty = done at once.
var done := Callable()
## () -> bool: checked when the step comes up; true = skip it silently (already achieved, e.g. a slope
## that is green before the step begins). Empty = never.
var skip_if := Callable()
## () -> Vector3: where the world marker stands (Vector3.INF = none). Empty = no marker.
var marker := Callable()
var marker_label := ""
## Played before the objective appears, and after the step is done.
var intro: Array = []
var outro: Array = []
## Spoken right after the objective appears (the how-to that refers to the marker); the step polls
## its condition meanwhile.
var brief: Array = []
## Toast when the step is done ("" = none).
var toast := ""
## Hints, tried in order: {after (step seconds), idle (seconds without a player action, default 8),
## when (Callable -> bool, optional), lines (optional), toast (optional), action (Callable, optional),
## repeat (seconds, optional: fire again after this long while still stuck)}.
var hints: Array = []
## Guidance when the step starts (before the intro), when its objective appears, every poll while it
## runs (with the poll interval in game seconds), and when it is done (before the outro).
var on_enter := Callable()
var on_active := Callable()
var on_update := Callable()
var on_done := Callable()


func _init(step_id: StringName) -> void:
	id = step_id
