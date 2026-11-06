// Hair (the cap, braids and loose strands): strands run along V (the binormal), lit with two
// shifted Kajiya-Kay highlights (a white primary toward the tips, a warm secondary), wrap diffuse,
// and the wind on loose ends.
shader_type spatial;
render_mode cull_back;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform sampler2D hair_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D hair_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 uv_scale = vec2(1.0, 1.0);
uniform vec4 tint : source_color = vec4(1.0);
uniform float wrap : hint_range(0.0, 1.0) = 0.35;
uniform vec4 spec1 : source_color = vec4(1.0, 0.95, 0.88, 1.0);
uniform vec4 spec2 : source_color = vec4(0.85, 0.55, 0.32, 1.0);
uniform float spec_strength : hint_range(0.0, 3.0) = 0.6;
uniform float shift1 = -0.08;
uniform float shift2 = 0.12;
uniform float gloss1 = 80.0;
uniform float gloss2 = 18.0;
uniform float self_light : hint_range(0.0, 1.0) = 0.55;

varying vec3 v_strand;
varying float v_jitter;
varying float v_cap;
uniform float saturation : hint_range(0.0, 1.5) = 0.72;

void vertex() {
	VERTEX += hero_flutter(VERTEX, COLOR, MODEL_MATRIX, TIME);
	HERO_VERTEX_COMMON
	v_strand = normalize((MODELVIEW_MATRIX * vec4(BINORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 uv = UV * uv_scale;
	vec4 h = texture(hair_tex, uv);
	// M8: blue 0 = the cap under the locks: dark depth, no sheen. Saturation keeps her hair brown, not red.
	v_cap = 1.0 - clamp(COLOR.b * 2.0, 0.0, 1.0);
	vec3 albedo = h.rgb * tint.rgb * mix(1.0, 0.42, v_cap);
	albedo = mix(vec3(dot(albedo, vec3(0.3, 0.59, 0.11))), albedo, saturation);
	ALBEDO = albedo;
	NORMAL_MAP = texture(hair_normal, uv).rgb;
	NORMAL_MAP_DEPTH = 0.6;
	ROUGHNESS = 0.6;
	v_jitter = clamp((dot(h.rgb, vec3(0.33)) - 0.12) * 1.5, -0.3, 0.3);
	float ao = COLOR.g;
	AO = ao;
	AO_LIGHT_AFFECT = 0.5;
	EMISSION = hero_ambient(albedo, NORMAL, VIEW, INV_VIEW_MATRIX, ao);
	HERO_DISSOLVE
}

float kk(vec3 t, vec3 h, float gloss) {
	float th = dot(t, h);
	float s = sqrt(max(1.0 - th * th, 0.0));
	return pow(s, gloss);
}

void light() {
	// M8: hair is full of tiny self-shadows the shadow map can only render as hard blocks: keep a good share of the
	// sun on it inside its own shadow.
	float shade = hero_shade(mix(ATTENUATION, 1.0, self_light), LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / ((1.0 + wrap) * (1.0 + wrap)), 0.0, 1.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * diff * shade / PI;
	vec3 t = normalize(v_strand);
	vec3 h = normalize(LIGHT + VIEW);
	vec3 t1 = normalize(t + NORMAL * (shift1 + v_jitter * 0.05));
	vec3 t2 = normalize(t + NORMAL * (shift2 + v_jitter * 0.05));
	float vis = smoothstep(-0.1, 0.3, ndl);
	vec3 s = spec1.rgb * kk(t1, h, gloss1) + spec2.rgb * ALBEDO * 1.6 * kk(t2, h, gloss2);
	SPECULAR_LIGHT += LIGHT_COLOR * s * spec_strength * vis * shade * 0.25 * (1.0 - v_cap);
}
