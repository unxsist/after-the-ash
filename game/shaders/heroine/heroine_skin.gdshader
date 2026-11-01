// The heroine's skin: the painted face (projected, UV2) blended over a colour-matched skin tile by
// the vertex alpha; wrap lighting with a warm subsurface tint at the terminator; soft specular.
shader_type spatial;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform sampler2D face_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D skin_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D skin_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 tile_scale = vec2(1.0, 1.0);
uniform vec4 tint : source_color = vec4(1.0);
// The painted face has warm light baked in; pull the colour back toward a natural albedo.
uniform float saturation : hint_range(0.0, 1.5) = 0.72;
uniform vec4 sss_color : source_color = vec4(0.95, 0.38, 0.22, 1.0);
uniform float sss : hint_range(0.0, 1.0) = 0.45;
uniform float wrap : hint_range(0.0, 1.0) = 0.4;
uniform float roughness : hint_range(0.0, 1.0) = 0.52;
uniform float specular : hint_range(0.0, 1.0) = 0.35;

void vertex() {
	HERO_VERTEX_COMMON
}

void fragment() {
	float m = clamp(COLOR.a, 0.0, 1.0);
	vec3 tile = texture(skin_tex, UV * tile_scale).rgb;
	vec3 face = texture(face_tex, UV2).rgb;
	vec3 albedo = mix(tile, face, m);
	albedo = mix(vec3(dot(albedo, vec3(0.3, 0.59, 0.11))), albedo, saturation) * tint.rgb;
	ALBEDO = albedo;
	NORMAL_MAP = texture(skin_normal, UV * tile_scale).rgb;
	NORMAL_MAP_DEPTH = mix(0.35, 0.12, m);
	// Lips and the eye area a little glossier (the painted face's darker, redder areas).
	float lip = clamp((face.r - face.g) * 3.0 - 0.6, 0.0, 1.0) * m;
	ROUGHNESS = mix(roughness, 0.36, lip);
	SPECULAR = specular;
	float ao = COLOR.g;
	AO = ao;
	AO_LIGHT_AFFECT = 0.35;
	EMISSION = hero_ambient(albedo, NORMAL, VIEW, INV_VIEW_MATRIX, ao);
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / ((1.0 + wrap) * (1.0 + wrap)), 0.0, 1.0);
	// Light bleeding through the skin near the terminator, warm and reddish.
	float scatter = smoothstep(-wrap, 0.35, ndl) * (1.0 - smoothstep(0.0, 0.6, ndl));
	vec3 sss_term = sss_color.rgb * scatter * sss;
	DIFFUSE_LIGHT += LIGHT_COLOR * (diff + sss_term) * shade / PI;
	SPECULAR_LIGHT += LIGHT_COLOR * hero_ggx(NORMAL, LIGHT, VIEW, ROUGHNESS) * shade * SPECULAR_AMOUNT * 0.6;
}
