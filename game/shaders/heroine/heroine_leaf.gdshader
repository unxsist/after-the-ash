// Leaves and the flower on the heroine (kit atlas with alpha): two-sided cards, light shining
// through them, a gentle flutter.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform sampler2D kit_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float alpha_cut : hint_range(0.05, 0.95) = 0.5;
uniform vec4 translucency_color : source_color = vec4(0.7, 0.85, 0.25, 1.0);
uniform float translucency : hint_range(0.0, 3.0) = 1.0;

void vertex() {
	VERTEX += hero_flutter(VERTEX, COLOR, MODEL_MATRIX, TIME);
	hero_vertex_common(VERTEX, NORMAL, MODEL_MATRIX);
}

void fragment() {
	vec4 t = texture(kit_tex, UV);
	ALPHA = t.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	ALBEDO = t.rgb;
	ROUGHNESS = 0.55;
	SPECULAR = 0.35;
	float ao = COLOR.g;
	EMISSION = hero_ambient(t.rgb, NORMAL, VIEW, INV_VIEW_MATRIX, ao) * 0.9;
	BACKLIGHT = translucency_color.rgb * translucency;
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	float ndl = dot(NORMAL, LIGHT);
	DIFFUSE_LIGHT += LIGHT_COLOR * clamp(abs(ndl) * 0.8 + 0.2, 0.0, 1.0) * shade / PI;
	float through = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 3.0);
	DIFFUSE_LIGHT += BACKLIGHT * through * LIGHT_COLOR * shade / PI;
	SPECULAR_LIGHT += LIGHT_COLOR * hero_ggx(NORMAL, LIGHT, VIEW, 0.45) * shade * 0.3;
}
