// The heroine's cloth, leather and wood: a tiling texture tinted per material, an optional gold
// embroidery band (UV2, vertex alpha = visibility) that glints like thread, torn and moth-eaten hems
// (heroine_hem_mask.png in the strip below the band, also UV2), ash dust on the hems (vertex blue), a
// darker lining on back faces, fabric sheen at grazing angles, and wind flutter.
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 uv_scale = vec2(1.0, 1.0);
uniform vec4 tint : source_color = vec4(1.0);
uniform float normal_depth : hint_range(0.0, 3.0) = 0.8;
uniform float roughness : hint_range(0.0, 1.0) = 0.85;
uniform float specular : hint_range(0.0, 1.0) = 0.3;
uniform float sheen : hint_range(0.0, 2.0) = 0.5;
uniform vec4 sheen_tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float wrap : hint_range(0.0, 1.0) = 0.3;
uniform vec4 lining : source_color = vec4(0.75, 0.75, 0.75, 1.0);
uniform sampler2D trim_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float trim : hint_range(0.0, 1.0) = 0.0;
uniform vec4 trim_tint : source_color = vec4(1.0, 0.92, 0.75, 1.0);
uniform vec4 ash_color : source_color = vec4(0.62, 0.61, 0.6, 1.0);
uniform float ash : hint_range(0.0, 1.0) = 0.0;
// M8: the dust map (ash_stain.png): where the dust soaks in, and at a large scale a mottling that breaks up the tile's
// repetition. `macro` = how strong the mottling is.
uniform sampler2D stain_tex : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float stain_scale = 0.61;
uniform float macro : hint_range(0.0, 1.0) = 0.0;
// The clasp's shape comes from its texture.
uniform float albedo_alpha : hint_range(0.0, 1.0) = 0.0;
// Torn hems: UV2.x below the trim band (u < 0.33) encodes the height above the hem line
// (hero_geo._trim_uv: TRIM_W metres per 0.30 of u), UV2.y the length along it (TRIM_V per unit).
uniform sampler2D hem_mask : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float tear : hint_range(0.0, 1.0) = 0.0;
uniform float tear_zone = 0.045;
uniform float tear_period = 0.26;
const float TRIM_W = 0.068;
const float TRIM_V = 0.2267;

void vertex() {
	VERTEX += hero_flutter(VERTEX, COLOR, MODEL_MATRIX, TIME);
	HERO_VERTEX_COMMON
}

void fragment() {
	vec2 uv = UV * uv_scale;
	vec4 alb = texture(albedo_tex, uv);
	vec3 base = alb.rgb * tint.rgb;
	if (macro > 0.0) {
		base *= 1.0 + macro * (texture(stain_tex, UV * 0.17).r - 0.45) * 0.55;
	}
	vec3 nm = texture(normal_tex, uv).rgb;
	float metal = 0.0;
	float rough = roughness;
	if (trim > 0.0) {
		vec2 tuv = UV2;
		float inside = step(0.33, tuv.x) * step(tuv.x, 0.67);
		vec4 t = texture(trim_tex, vec2(clamp(tuv.x, 0.0, 1.0), tuv.y));
		float a = smoothstep(0.35, 0.7, t.a) * inside * COLOR.a * trim;
		base = mix(base, t.rgb * trim_tint.rgb, a);
		metal = a * 0.65;
		rough = mix(rough, 0.38, a);
		nm = mix(nm, vec3(0.5, 0.5, 1.0), a * 0.5);
	}
	float alpha = 1.0;
	// (u = 0.332 is the band's edge itself: only the strip below it tears.)
	if (tear > 0.0 && UV2.x > -1.0 && UV2.x < 0.33) {
		float d = (UV2.x - 0.35) / 0.30 * TRIM_W + 0.004;
		float f = clamp(-d / tear_zone, 0.0, 1.0);
		alpha = texture(hem_mask, vec2(UV2.y * TRIM_V / tear_period, 0.36 + f * 0.6)).r;
		alpha = mix(1.0, alpha, tear);
	}
	alpha = mix(alpha, min(alpha, alb.a), albedo_alpha);
	ALPHA = alpha;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	float dust = clamp(COLOR.b, 0.0, 1.0) * ash;
	if (ash > 0.0) {
		// Soaked in unevenly: more dust where the map is bright, wicking higher in streaks.
		float st = texture(stain_tex, UV * stain_scale).r;
		dust = smoothstep(0.12, 0.72, dust * (0.35 + 1.25 * st) + dust * dust * 0.4);
	}
	float lum = dot(base, vec3(0.3, 0.59, 0.11));
	base = mix(base, ash_color.rgb * (0.75 + lum * 0.5), dust * 0.85);
	if (!FRONT_FACING) {
		base *= lining.rgb;
	}
	ALBEDO = base;
	METALLIC = metal;
	ROUGHNESS = mix(rough, 1.0, dust * 0.5);
	SPECULAR = specular;
	NORMAL_MAP = nm;
	NORMAL_MAP_DEPTH = normal_depth;
	float ao = COLOR.g;
	AO = ao;
	AO_LIGHT_AFFECT = 0.4;
	EMISSION = hero_ambient(base * (1.0 - metal * 0.5), NORMAL, VIEW, INV_VIEW_MATRIX, ao);
	HERO_DISSOLVE
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / ((1.0 + wrap) * (1.0 + wrap)), 0.0, 1.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * diff * shade / PI * (1.0 - METALLIC);
	// Fabric sheen: fibres light up at grazing view angles on the lit side.
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float sh = pow(1.0 - ndv, 4.0) * clamp(ndl * 0.5 + 0.5, 0.0, 1.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * sheen_tint.rgb * sh * sheen * shade / PI;
	vec3 spec_col = mix(vec3(1.0), ALBEDO * 1.6, METALLIC);
	SPECULAR_LIGHT += LIGHT_COLOR * spec_col * hero_ggx(NORMAL, LIGHT, VIEW, ROUGHNESS, mix(0.04, 1.0, METALLIC)) * shade
			* mix(SPECULAR_AMOUNT, 1.6, METALLIC);
}
