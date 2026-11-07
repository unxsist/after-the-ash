// Liora's hair cards (2026-11-07 polish, art/blender/heroine/meshy_hair_liora.py): alpha-cut locks from
// liora_hair_cards.png (GPT image: eight locks, root at the top of each column) over the Meshy ribbon strips, which stay
// underneath as a dark, matte layer (heroine_meshy.gdshader).
//
// Vertex colour: R = sway (toward the tips), G = occlusion (darker roots), B = the lock's tone, A = layer (0 dense,
// 0.5 wavy, 1 wisps). The strand runs along V (the binormal). Lit like the rest of her (heroine_common: sky as
// emission, the ember's glow, rim, far lift, the glide's dissolve), with a soft wrap, light through the thin tips when
// she is backlit, and two Kajiya-Kay highlights along the strands, broad and faint: soft hair, not metal.
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform sampler2D hair_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// (the painted locks are chestnut; the concept's hair is a softer, darker brown)
uniform vec4 tint : source_color = vec4(1.0);
uniform float tint_gain : hint_range(0.0, 3.0) = 0.85;
uniform float saturation : hint_range(0.0, 1.5) = 0.5;
uniform float alpha_cut : hint_range(0.05, 0.95) = 0.45;
uniform float wrap : hint_range(0.0, 1.0) = 0.45;
uniform vec4 spec1 : source_color = vec4(1.0, 0.9, 0.8, 1.0);
uniform vec4 spec2 : source_color = vec4(0.9, 0.6, 0.38, 1.0);
uniform float spec_strength : hint_range(0.0, 3.0) = 0.32;
uniform float shift1 = -0.08;
uniform float shift2 = 0.12;
uniform float gloss1 = 48.0;
uniform float gloss2 = 12.0;
uniform float self_light : hint_range(0.0, 1.0) = 0.45;
uniform vec4 backlight_color : source_color = vec4(0.55, 0.3, 0.16, 1.0);
uniform float root_dark : hint_range(0.0, 1.0) = 0.35;
uniform float tone_range : hint_range(0.0, 1.0) = 0.22;

varying vec3 v_strand;
varying float v_root;

void vertex() {
	VERTEX += hero_flutter(VERTEX, COLOR, MODEL_MATRIX, TIME);
	HERO_VERTEX_COMMON
	v_strand = normalize((MODELVIEW_MATRIX * vec4(BINORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 h = texture(hair_tex, UV);
	// (the roots fade into the scalp: no cut edge along the part)
	ALPHA = h.a * smoothstep(0.0, 0.07, UV.y);
	// Fine hairs lose coverage in the mipmaps: the cut falls with the texture's level, so the locks keep their body
	// at a distance (and the wisps thin out instead of vanishing).
	vec2 texel = UV * vec2(textureSize(hair_tex, 0));
	float lod = 0.5 * log2(max(max(dot(dFdx(texel), dFdx(texel)), dot(dFdy(texel), dFdy(texel))), 1e-6));
	ALPHA_SCISSOR_THRESHOLD = mix(alpha_cut, 0.2, smoothstep(0.5, 3.5, lod));
	v_root = 1.0 - smoothstep(0.0, 0.3, UV.y);
	float tone = 1.0 + (COLOR.b - 0.5) * 2.0 * tone_range;
	vec3 albedo = mix(vec3(dot(h.rgb, vec3(0.3, 0.59, 0.11))), h.rgb, saturation) * tint.rgb * tint_gain * tone;
	albedo *= 1.0 - v_root * root_dark;
	ALBEDO = albedo;
	ROUGHNESS = 0.7;
	SPECULAR = 0.2;
	float ao = mix(1.0, COLOR.g, 0.8);
	AO = ao;
	AO_LIGHT_AFFECT = 0.4;
	BACKLIGHT = backlight_color.rgb * (1.0 - h.a * 0.5);
	EMISSION = hero_ambient(albedo, NORMAL, VIEW, INV_VIEW_MATRIX, ao);
	HERO_DISSOLVE
}

float kk(vec3 t, vec3 h, float gloss) {
	float th = dot(t, h);
	return pow(sqrt(max(1.0 - th * th, 0.0)), gloss);
}

void light() {
	// (hair is full of small self-shadows the shadow map draws as hard blocks: some sun stays inside them)
	float shade = hero_shade(mix(ATTENUATION, 1.0, self_light), LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / ((1.0 + wrap) * (1.0 + wrap)), 0.0, 1.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * diff * shade / PI;
	float through = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 4.0);
	DIFFUSE_LIGHT += BACKLIGHT * through * LIGHT_COLOR * shade / PI;
	vec3 t = normalize(v_strand);
	vec3 hv = normalize(LIGHT + VIEW);
	vec3 t1 = normalize(t + NORMAL * shift1);
	vec3 t2 = normalize(t + NORMAL * shift2);
	float vis = smoothstep(-0.1, 0.4, ndl);
	vec3 s = spec1.rgb * kk(t1, hv, gloss1) * 0.5 + spec2.rgb * ALBEDO * 3.0 * kk(t2, hv, gloss2);
	// (the ember is a point light a forearm away: its highlights would gild the whole head at night)
	float near = LIGHT_IS_DIRECTIONAL ? 1.0 : 0.3;
	SPECULAR_LIGHT += LIGHT_COLOR * s * spec_strength * vis * shade * 0.25 * (1.0 - v_root * 0.7) * near;
}
