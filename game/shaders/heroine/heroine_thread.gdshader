// Gold-thread embroidery patches on the mantle (heroine_vine_motif.png, alpha-tested). They lie on
// the cloth with its own weights and sway, flutter with it, and sit a hair toward the camera so they
// never sink into it. The thread glints along its satin stitches.
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform sampler2D motif_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 thread_tint : source_color = vec4(1.1, 0.95, 0.72, 1.0);
uniform float alpha_cut : hint_range(0.05, 0.95) = 0.45;
uniform float lift = 0.0015;
uniform vec4 ash_color : source_color = vec4(0.5, 0.5, 0.48, 1.0);
uniform float ash : hint_range(0.0, 1.0) = 0.5;

void vertex() {
	VERTEX += hero_flutter(VERTEX, COLOR, MODEL_MATRIX, TIME);
	HERO_VERTEX_COMMON
	// Toward the camera by a hair (a depth bias without polygon offset).
	vec4 vp = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vp.xyz += normalize(-vp.xyz) * lift;
	POSITION = PROJECTION_MATRIX * vp;
}

void fragment() {
	vec4 t = texture(motif_tex, UV);
	ALPHA = t.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	float dust = clamp(COLOR.b, 0.0, 1.0) * ash;
	vec3 base = t.rgb * thread_tint.rgb;
	base = mix(base, ash_color.rgb * (0.7 + dot(base, vec3(0.3, 0.59, 0.11)) * 0.4), dust * 0.6);
	ALBEDO = base;
	METALLIC = 0.6 * (1.0 - dust);
	ROUGHNESS = mix(0.36, 0.9, dust);
	SPECULAR = 0.5;
	float ao = COLOR.g;
	AO = ao;
	EMISSION = hero_ambient(base * 0.75, NORMAL, VIEW, INV_VIEW_MATRIX, ao);
	HERO_DISSOLVE
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	float ndl = dot(NORMAL, LIGHT);
	DIFFUSE_LIGHT += LIGHT_COLOR * clamp((ndl + 0.3) / 1.69, 0.0, 1.0) * shade / PI * (1.0 - METALLIC * 0.6);
	SPECULAR_LIGHT += LIGHT_COLOR * ALBEDO * 1.6 * hero_ggx(NORMAL, LIGHT, VIEW, ROUGHNESS, 1.0) * shade;
}
