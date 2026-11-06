extends RefCounted
## Shared look of the HUD: paths, palette, fonts and small builders. The painted pieces come from
## art/inbox/hud_* (installed by art/tools/hud_assets.py); the spell bar's helpers (SpellBar.sprite,
## caption, lining figures) are reused so the whole HUD reads as one hand.

const DIR := "res://assets/ui/hud/"
const SPELLS := "res://assets/ui/spells/"
const TITLE := "res://assets/ui/title/"
const FX := "res://assets/ui/fx/"
const PORTRAITS := "res://assets/ui/portraits/"

const CAPS := preload("res://assets/fonts/Cinzel.ttf")
const SERIF := preload("res://assets/fonts/CormorantGaramond.ttf")
const SERIF_ITALIC := preload("res://assets/fonts/CormorantGaramond-Italic.ttf")

const STONE := Color(0.93, 0.9, 0.84)
const STONE_DIM := Color(0.78, 0.76, 0.72)
const GOLD := Color(1.0, 0.84, 0.52)
const GOLD_PALE := Color(1.0, 0.92, 0.72)
const ASH := Color(0.6, 0.6, 0.63)
const EMBER := Color(1.0, 0.54, 0.16)
const LEAF := Color(0.6, 0.82, 0.38)
const NIGHT := Color(0.043, 0.07, 0.125)


static func tex(path: String) -> Texture2D:
	return load(path) if ResourceLoader.exists(path) else null


static func hud_tex(file: String) -> Texture2D:
	return tex(DIR + file)


## A centred, non-interactive picture of `size` at `center`.
static func sprite(path: String, center: Vector2, size: Vector2) -> TextureRect:
	return SpellBar.sprite(path, center, size)


static func caption(text: String, font: Font, font_size: int, color: Color) -> Label:
	return SpellBar.caption(text, font, font_size, color)


## Garamond with lining figures (its default old-style digits wander up and down).
static func lining(base: Font) -> Font:
	return SpellBar.lining(base)


## Garamond italic with lining figures, for numbers.
static func numbers() -> Font:
	return SpellBar.numbers()


static func additive() -> CanvasItemMaterial:
	return SpellBar.additive()


static func shader(key: String, code: String) -> Shader:
	return SpellBar.shader(key, code)


## A label with a soft dark glow around the letters, so light text reads over a bright world.
static func soft_label(text: String, font: Font, font_size: int, color: Color, glow := 0.55) -> Label:
	var l := caption(text, font, font_size, color)
	l.add_theme_color_override("font_shadow_color", Color(0.02, 0.03, 0.06, glow))
	l.add_theme_constant_override("shadow_offset_x", 0)
	l.add_theme_constant_override("shadow_offset_y", 1)
	l.add_theme_constant_override("shadow_outline_size", maxi(6, font_size / 3))
	return l


## A 9-sliced painted panel.
static func plate(file: String, margins: Vector4i, content: Vector4 = Vector4.ZERO) -> StyleBoxTexture:
	var sb := StyleBoxTexture.new()
	sb.texture = hud_tex(file)
	sb.texture_margin_left = margins.x
	sb.texture_margin_top = margins.y
	sb.texture_margin_right = margins.z
	sb.texture_margin_bottom = margins.w
	sb.content_margin_left = content.x
	sb.content_margin_top = content.y
	sb.content_margin_right = content.z
	sb.content_margin_bottom = content.w
	return sb


## Plays nicely in screenshots: no fade-ins when shooting (every frame takes seconds on lavapipe).
static func quick() -> bool:
	return Shot.slow_frames()


## The camera that renders the player's view (the screenshot camera while shooting).
static func camera() -> Camera3D:
	return Shot.view_camera()


## Screen position (in the 1920x1080-based canvas) of a world point, and whether it is in front of the
## camera. The canvas is stretched, so viewport pixels are scaled into canvas units.
static func to_canvas(cam: Camera3D, world_pos: Vector3, canvas: CanvasItem) -> Vector3:
	if cam == null:
		return Vector3(0, 0, -1)
	var behind := cam.is_position_behind(world_pos)
	var p := cam.unproject_position(world_pos)
	# unproject_position works in the camera viewport's pixels; map them into this canvas.
	var vp := cam.get_viewport()
	var cv := canvas.get_viewport()
	if vp and cv:
		var vs := Vector2(vp.get_visible_rect().size)
		var cs := canvas.get_viewport_rect().size
		if vs.x > 0.0 and vs.y > 0.0:
			p = p / vs * cs
	return Vector3(p.x, p.y, -1.0 if behind else 1.0)
