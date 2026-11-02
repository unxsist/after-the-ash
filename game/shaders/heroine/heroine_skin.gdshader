// The heroine's skin: the painted face (projected, UV2) blended over a colour-matched skin tile by
// the vertex alpha. Light wraps further in red than in blue (a cheap pre-integrated subsurface look),
// glossier on the forehead, nose, cheekbones and lips, a warm blush on the cheeks and the nose, and
// the baked occlusion darkens sunlight too, so the sockets, nostrils and the corners of the mouth keep
// their depth in direct sun.
shader_type spatial;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform sampler2D face_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D skin_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D skin_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 tile_scale = vec2(1.0, 1.0);
uniform vec4 tint : source_color = vec4(1.0);
// The painted face has a little soft light baked in; keep most of its colour.
uniform float saturation : hint_range(0.0, 1.5) = 0.92;
uniform vec4 sss_color : source_color = vec4(0.95, 0.38, 0.22, 1.0);
uniform float sss : hint_range(0.0, 1.0) = 0.35;
// Per-channel wrap (red light reaches furthest past the terminator).
uniform vec3 wrap_rgb = vec3(0.48, 0.24, 0.16);
uniform float roughness : hint_range(0.0, 1.0) = 0.55;
uniform float specular : hint_range(0.0, 1.0) = 0.4;
uniform float blush : hint_range(0.0, 1.0) = 0.5;
uniform float ao_direct : hint_range(0.0, 1.0) = 0.6;

varying float v_ao;
varying float v_gloss;

void vertex() {
	HERO_VERTEX_COMMON
}

float spot(vec2 uv, vec2 c, vec2 r) {
	vec2 d = (uv - c) / r;
	return clamp(1.0 - dot(d, d), 0.0, 1.0);
}

void fragment() {
	float m = clamp(COLOR.a, 0.0, 1.0);
	vec3 tile = texture(skin_tex, UV * tile_scale).rgb;
	vec3 face = texture(face_tex, UV2).rgb;
	vec3 albedo = mix(tile, face, m);
	albedo = mix(vec3(dot(albedo, vec3(0.3, 0.59, 0.11))), albedo, saturation) * tint.rgb;
	// Face regions in the painted face's image space (UV2: eyes at (0.39, 0.39) and (0.61, 0.39)).
	vec2 f = UV2;
	float cheeks = spot(f, vec2(0.355, 0.515), vec2(0.075, 0.06)) + spot(f, vec2(0.645, 0.515), vec2(0.075, 0.06));
	float nose = spot(f, vec2(0.5, 0.505), vec2(0.04, 0.05));
	float lips = spot(f, vec2(0.5, 0.612), vec2(0.075, 0.034));
	albedo *= mix(vec3(1.0), vec3(1.08, 0.93, 0.92), clamp((cheeks * 0.8 + nose * 0.6) * blush * m, 0.0, 1.0));
	ALBEDO = albedo;
	NORMAL_MAP = texture(skin_normal, UV * tile_scale).rgb;
	NORMAL_MAP_DEPTH = mix(0.35, 0.15, m);
	float tzone = spot(f, vec2(0.5, 0.25), vec2(0.17, 0.09)) + nose + spot(f, vec2(0.5, 0.43), vec2(0.03, 0.07))
			+ (spot(f, vec2(0.33, 0.47), vec2(0.06, 0.035)) + spot(f, vec2(0.67, 0.47), vec2(0.06, 0.035))) * 0.7;
	v_gloss = clamp(tzone, 0.0, 1.0) * m;
	ROUGHNESS = mix(mix(roughness, 0.38, v_gloss), 0.30, clamp(lips * 1.5, 0.0, 1.0) * m);
	SPECULAR = specular;
	float ao = COLOR.g;
	v_ao = ao;
	AO = ao;
	AO_LIGHT_AFFECT = 0.0;
	EMISSION = hero_ambient(albedo, NORMAL, VIEW, INV_VIEW_MATRIX, ao);
	HERO_DISSOLVE
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	float occ = mix(1.0, v_ao, ao_direct);
	float ndl = dot(NORMAL, LIGHT);
	vec3 w = wrap_rgb;
	vec3 diff = clamp((vec3(ndl) + w) / ((1.0 + w) * (1.0 + w)), 0.0, 1.0);
	// Light bleeding through the skin near the terminator, warm and reddish.
	float scatter = smoothstep(-w.r, 0.3, ndl) * (1.0 - smoothstep(0.0, 0.55, ndl));
	vec3 sss_term = sss_color.rgb * scatter * sss;
	DIFFUSE_LIGHT += LIGHT_COLOR * (diff + sss_term) * shade * occ / PI;
	// A soft oily sheen: GGX with Fresnel, a broader second lobe on the glossy areas.
	vec3 h = normalize(LIGHT + VIEW);
	float fres = 0.028 + 0.972 * pow(1.0 - clamp(dot(VIEW, h), 0.0, 1.0), 5.0);
	float s1 = hero_ggx(NORMAL, LIGHT, VIEW, ROUGHNESS, 1.0);
	float s2 = hero_ggx(NORMAL, LIGHT, VIEW, min(ROUGHNESS + 0.25, 1.0), 1.0) * 0.5;
	SPECULAR_LIGHT += LIGHT_COLOR * (s1 + s2) * fres * 4.0 * shade * occ * SPECULAR_AMOUNT * (0.6 + 0.6 * v_gloss);
}
