extends Node
## Saving and continuing a world (Milestone 6, contract; the engine part fills it in).
## Every system that has state registers itself and implements:
##     func save_state() -> Dictionary      # plain data (numbers, strings, arrays, dictionaries, PackedArrays)
##     func load_state(d: Dictionary) -> void
## SaveGame writes all of it (plus the world's GPU cubemaps) to user://saves/<slot>/, compressed, autosaves
## every few minutes and on quit, and the title's Continue loads the last save. See the plan of milestone 6.

signal saved(slot: String)
signal loaded(slot: String)

const AUTOSAVE_SECONDS := 240.0

var _systems := {}  # key -> Node


## A system with state joins the save (key is stable across versions: "tribe", "village", "caster", ...).
func register(key: String, node: Node) -> void:
	_systems[key] = node


func unregister(key: String) -> void:
	_systems.erase(key)


func has_save(_slot := "slot0") -> bool:
	return false


## Writes everything. The stub saves nothing.
func save(slot := "slot0") -> void:
	saved.emit(slot)


## Main calls this after the world exists (instead of a fresh start) when the player chose Continue.
func load_into(_main: Node, slot := "slot0") -> bool:
	loaded.emit(slot)
	return false
