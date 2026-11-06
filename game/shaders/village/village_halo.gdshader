// Soft glows around the village's lanterns, lamps and lit doorways: one MultiMesh of camera-facing
// quads, drawn additively, so the lights read as warm points from the god camera (30-150 m) without
// a light each. INSTANCE_CUSTOM: r = how lit (0..1, per building, VillageLife), g = size in metres,
// b = flicker seed, a = strength. `energy` follows the village's glow through the evening.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

#include "res://shaders/fx/fx_common.gdshaderinc"

uniform sampler2D tex : source_color, hint_default_black, filter_linear_mipmap, repeat_disable;
uniform vec4 color : source_color = vec4(1.0, 0.56, 0.24, 1.0);
uniform float energy = 0.0;
// Far away a halo keeps at least this many pixels (and dims only partly), so lanterns stay visible.
uniform float min_pixels = 9.0;  // (M8 world: from 4: at night from the far camera the village should read as lit)
uniform float soft_distance = 0.35;

varying float v_dim;
varying float v_lit;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	float s = max(INSTANCE_CUSTOM.g, 0.01);
	float dist = length(CAMERA_POSITION_WORLD - c);
	float px = fx_pixel_size(dist, PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y) * min_pixels;
	float g = max(s, px);
	v_dim = sqrt(s / g);
	// Toward the camera a little, so the lantern's own shell doesn't cut the glow in half.
	vec3 base = c + normalize(CAMERA_POSITION_WORLD - c) * min(0.35, s * 0.4);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(vec4(INV_VIEW_MATRIX[0].xyz * g, 0.0),
			vec4(INV_VIEW_MATRIX[1].xyz * g, 0.0), vec4(INV_VIEW_MATRIX[2].xyz, 0.0), vec4(base, 1.0));
	float h = INSTANCE_CUSTOM.b * 61.0;
	float fl = 0.86 + 0.08 * sin(TIME * 7.3 + h) + 0.06 * sin(TIME * 12.9 + h * 1.7);
	v_lit = INSTANCE_CUSTOM.r * INSTANCE_CUSTOM.a * fl;
}

void fragment() {
	float t = texture(tex, UV).r;
	float soft = fx_soft(texture(depth_texture, SCREEN_UV).r, SCREEN_UV, -VERTEX.z, INV_PROJECTION_MATRIX, soft_distance);
	ALBEDO = color.rgb * energy * v_lit;
	ALPHA = clamp(t * t * v_dim * soft, 0.0, 1.0);
}
