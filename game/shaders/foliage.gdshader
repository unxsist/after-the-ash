// Leaf cards, grass, ferns and flowers: alpha-tested, two-sided, backlit translucency, wind.
//
// Vertex colours (baked by art/blender): R = bend weight (0 at the trunk base, 1 at the tips),
// G = flutter phase, B = ambient occlusion, A = card flutter weight (0 at the attachment).
// The mesh normals are bent outward from the crown / clump, so lighting uses them instead of the
// flat card normal and ignores back-face flipping.
// INSTANCE_CUSTOM.x = variation seed 0..1, INSTANCE_CUSTOM.y = ash dusting 0..1 (zeros are fine).
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, specular_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float alpha_cut : hint_range(0.05, 0.95) = 0.45;
// Keeps distant (mipmapped) cards from thinning out: raises alpha with the mip level.
uniform float alpha_mip_boost : hint_range(0.0, 1.0) = 0.22;
uniform vec4 translucency_color : source_color = vec4(0.62, 0.78, 0.18, 1.0);
uniform float translucency : hint_range(0.0, 3.0) = 1.0;
uniform float wrap : hint_range(0.0, 1.0) = 0.45;
uniform float sheen : hint_range(0.0, 1.0) = 0.12;
uniform float ambient_strength : hint_range(0.0, 2.0) = 1.0;
// Per-instance and per-card variation.
uniform float hue_variation : hint_range(0.0, 0.5) = 0.12;
uniform float card_variation : hint_range(0.0, 0.5) = 0.12;
uniform vec4 dry_color : source_color = vec4(0.78, 0.74, 0.32, 1.0);
// Wind: displacement in meters at bend weight 1 and |wind| = 1.
uniform float wind_bend = 0.35;
uniform float wind_speed = 1.0;
uniform float flutter = 0.06;
// Ash dusting (INSTANCE_CUSTOM.y, plus a base amount for always-dusty assets).
uniform vec4 ash_color : source_color = vec4(0.56, 0.56, 0.55, 1.0);
uniform float ash_base : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_world_normal;
varying float v_seed;
varying float v_ash;

vec3 wind_offset(vec3 vtx, vec4 col, mat4 model, float seed, float time) {
	// Object-space wind direction at world magnitude, so big instances bend further.
	vec3 w = vec3(dot(wind, normalize(model[0].xyz)), dot(wind, normalize(model[1].xyz)),
			dot(wind, normalize(model[2].xyz)));
	w.y = 0.0;
	float strength = length(wind);
	float phase = seed * 6.2832 + dot(model[3].xyz, vec3(0.031, 0.017, 0.023));
	float t = time * wind_speed;
	float gust = 0.55 + 0.35 * sin(t * 0.37 + phase * 0.5) + 0.25 * sin(t * 0.93 + phase);
	float sway = gust + 0.18 * sin(t * 1.7 + phase * 2.3);
	float bend = col.r * col.r;
	vec3 off = w * bend * wind_bend * sway;
	off.y -= length(off) * 0.35 * col.r;  // branches dip a little as they swing
	return off;
}

void vertex() {
	v_seed = INSTANCE_CUSTOM.x;
	v_ash = clamp(INSTANCE_CUSTOM.y + ash_base, 0.0, 1.0);
	vec3 off = wind_offset(VERTEX, COLOR, MODEL_MATRIX, v_seed, TIME);
	float strength = length(wind);
	float t = TIME * wind_speed;
	float fl = sin(t * 6.3 + COLOR.g * 6.2832 + v_seed * 11.0) + 0.5 * sin(t * 10.1 + COLOR.g * 19.0);
	off += NORMAL * fl * flutter * COLOR.a * (0.25 + strength);
	VERTEX += off;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	vec2 texel = UV * vec2(textureSize(albedo_tex, 0));
	vec2 dx = dFdx(texel);
	vec2 dy = dFdy(texel);
	float mip = max(0.0, 0.5 * log2(max(dot(dx, dx), dot(dy, dy))));
	ALPHA = tex.a * (1.0 + mip * alpha_mip_boost);
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;

	vec3 col = tex.rgb * tint.rgb;
	// Variation: per card (vertex G) and per instance (seed) toward dry yellow-green or deeper green.
	float v = (COLOR.g - 0.5) * card_variation + (v_seed - 0.5) * hue_variation * 2.0;
	col = mix(col, col * dry_color.rgb * 1.6, clamp(v, 0.0, 1.0));
	col *= 1.0 + min(v, 0.0) * 1.2;
	// Ash settles on the upward-facing leaves first.
	vec3 wn = normalize(v_world_normal);
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 up = normalize(world_pos);
	float lum = dot(col, vec3(0.3, 0.59, 0.11));
	float ash = clamp(v_ash * (0.75 + 0.5 * dot(wn, up)), 0.0, 1.0);
	col = mix(col, ash_color.rgb * (0.65 + lum * 0.9), ash);
	ALBEDO = col;
	ROUGHNESS = 0.8;
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	float ao = COLOR.b;
	AO = ao;
	AO_LIGHT_AFFECT = 0.55;
	EMISSION += ALBEDO * sky_ambient(world_pos, wn) * ao * ambient_strength;
	// Night: keep foliage from going pitch black under moonlight.
	BACKLIGHT = translucency_color.rgb * translucency * (1.0 - ash * 0.8);
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0);
	diff *= diff * 0.6 + 0.4;
	DIFFUSE_LIGHT += diff * ATTENUATION * LIGHT_COLOR / PI;
	// Light shining through the leaves toward the viewer.
	float through = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 3.0);
	float back = clamp(-ndl * 0.5 + 0.5, 0.0, 1.0);
	DIFFUSE_LIGHT += BACKLIGHT * (through * 0.8 + back * 0.25) * ATTENUATION * LIGHT_COLOR / PI;
	vec3 h = normalize(LIGHT + VIEW);
	SPECULAR_LIGHT += pow(clamp(dot(NORMAL, h), 0.0, 1.0), 18.0) * sheen * clamp(ndl, 0.0, 1.0)
			* ATTENUATION * LIGHT_COLOR / PI;
}
