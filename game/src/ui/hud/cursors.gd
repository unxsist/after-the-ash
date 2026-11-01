extends Node
## Painted cursor states (art/inbox/hud_kit_world/cursors.png): default (a slim gold arrow), hover
## (with an ember at its tip, over anything clickable), cast (a gold reticle with an ember centre,
## while a spell is chosen), invalid (the reticle in ash with an ember slash: the spell can't land
## there) and walk (the arrow over a little ring: a click sends the heroine).
##
## The states map onto Godot's cursor shapes, so controls with `mouse_default_cursor_shape =
## CURSOR_POINTING_HAND` get the hover cursor for free. Over the world the state follows the caster
## (found through the current scene's `caster`), unless one is forced with GameUI.set_cursor().

const Kit := preload("res://src/ui/hud/hud_kit.gd")

const SHAPES := {
	&"default": Input.CURSOR_ARROW,
	&"hover": Input.CURSOR_POINTING_HAND,
	&"cast": Input.CURSOR_CROSS,
	&"walk": Input.CURSOR_MOVE,
	&"invalid": Input.CURSOR_FORBIDDEN,
}
## Hotspots in the 48 px images: the arrows' tip, the reticles' centre.
const HOTSPOTS := {
	&"default": Vector2(3, 3), &"hover": Vector2(3, 3), &"walk": Vector2(3, 3),
	&"cast": Vector2(24, 24), &"invalid": Vector2(24, 24),
}

var _enabled := false
var _forced := &""
var _state := &""


func enable() -> void:
	if _enabled or Shot.active() or DisplayServer.get_name() == "headless":
		return
	_enabled = true
	for k: StringName in SHAPES:
		var t := Kit.hud_tex("cursor_%s.png" % k)
		if t:
			Input.set_custom_mouse_cursor(t, SHAPES[k], HOTSPOTS[k])


func force(state: StringName) -> void:
	_forced = state


func _process(_delta: float) -> void:
	if not _enabled:
		return
	var s := _forced if _forced != &"" else _auto()
	if s != _state:
		_state = s
		Input.set_default_cursor_shape(SHAPES.get(s, Input.CURSOR_ARROW))


func _auto() -> StringName:
	var scene := get_tree().current_scene
	var caster: Node = scene.get("caster") if scene else null
	if caster == null or not bool(caster.get("enabled")):
		return &"default"
	if get_viewport().gui_get_hovered_control() != null:
		return &"default"
	if StringName(caster.get("selected")) != &"":
		return &"cast" if bool(caster.get("_target_ok")) else &"invalid"
	var hero: Variant = caster.get("hero")
	if hero is Node3D and is_instance_valid(hero):
		return &"walk"
	return &"default"
