// Hair cards (the locks over the cap, flyaways, the loose locks at her temples, the braids' tassels):
// alpha-tested strands from heroine_hair_cards.png (root at the top of each column), darker at the
// root, two shifted Kajiya-Kay highlights along the strand (V), light glowing through the thin tips
// when she is backlit, and the wind on loose ends (vertex red).
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform sampler2D hair_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float alpha_cut : hint_range(0.05, 0.95) = 0.42;
uniform float wrap : hint_range(0.0, 1.0) = 0.4;
uniform vec4 spec1 : source_color = vec4(1.0, 0.95, 0.88, 1.0);
uniform vec4 spec2 : source_color = vec4(0.85, 0.55, 0.32, 1.0);
uniform float spec_strength : hint_range(0.0, 3.0) = 0.7;
uniform float shift1 = -0.10;
uniform float shift2 = 0.10;
uniform float gloss1 = 70.0;
uniform float gloss2 = 16.0;
uniform vec4 backlight_color : source_color = vec4(0.75, 0.42, 0.22, 1.0);

varying vec3 v_strand;
varying float v_root;

void vertex() {
	VERTEX += hero_flutter(VERTEX, COLOR, MODEL_MATRIX, TIME);
	HERO_VERTEX_COMMON
	v_strand = normalize((MODELVIEW_MATRIX * vec4(BINORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 h = texture(hair_tex, UV);
	ALPHA = h.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	// Darker toward the roots (UV.y = 0 at the root in Godot's convention).
	v_root = 1.0 - smoothstep(0.0, 0.35, UV.y);
	vec3 albedo = h.rgb * tint.rgb * mix(1.0, 0.7, v_root);
	ALBEDO = albedo;
	ROUGHNESS = 0.55;
	float ao = COLOR.g * mix(1.0, 0.75, v_root);
	AO = ao;
	AO_LIGHT_AFFECT = 0.5;
	BACKLIGHT = backlight_color.rgb * (1.0 - h.a * 0.5);
	EMISSION = hero_ambient(albedo, NORMAL, VIEW, INV_VIEW_MATRIX, ao);
	HERO_DISSOLVE
}

float kk(vec3 t, vec3 h, float gloss) {
	float th = dot(t, h);
	float s = sqrt(max(1.0 - th * th, 0.0));
	return pow(s, gloss);
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / ((1.0 + wrap) * (1.0 + wrap)), 0.0, 1.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * diff * shade / PI;
	float through = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 4.0);
	DIFFUSE_LIGHT += BACKLIGHT * through * LIGHT_COLOR * shade / PI;
	vec3 t = normalize(v_strand);
	vec3 h = normalize(LIGHT + VIEW);
	vec3 t1 = normalize(t + NORMAL * shift1);
	vec3 t2 = normalize(t + NORMAL * shift2);
	float vis = smoothstep(-0.1, 0.3, ndl);
	vec3 s = spec1.rgb * kk(t1, h, gloss1) + spec2.rgb * ALBEDO * 4.0 * kk(t2, h, gloss2);
	SPECULAR_LIGHT += LIGHT_COLOR * s * spec_strength * vis * shade * 0.25 * (1.0 - v_root * 0.6);
}
