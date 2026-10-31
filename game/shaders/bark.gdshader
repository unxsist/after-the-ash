// Tree bark (living and petrified). Shares the wind bend with foliage.gdshader so leaves stay on
// their branches: keep wind_bend / wind_speed equal on a tree's bark and leaf materials.
//
// Vertex colours: R = bend weight, G = branch phase, B = ambient occlusion.
// INSTANCE_CUSTOM.x = variation seed, INSTANCE_CUSTOM.y = ash dusting (zeros are fine).
shader_type spatial;
render_mode cull_back, specular_schlick_ggx;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float brightness = 1.0;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.9;
uniform float hue_variation : hint_range(0.0, 0.5) = 0.1;
// Moss creeping up the shaded lower trunk.
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float moss_amount : hint_range(0.0, 1.0) = 0.0;
uniform float moss_height = 1.6;
// Wind (see foliage.gdshader).
uniform float wind_bend = 0.35;
uniform float wind_speed = 1.0;
// Ash.
uniform sampler2D ash_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 ash_color : source_color = vec4(1.0);  // multiplies the ash texture
uniform float ash_base : hint_range(0.0, 1.0) = 0.0;
uniform float ash_scale = 0.35;
// Petrified trees: crystal veins in the bark (blue-white parts of the texture) glow at night.
uniform vec4 vein_color : source_color = vec4(0.62, 0.82, 1.0, 1.0);
uniform float vein_glow = 0.0;
uniform float vein_threshold = 0.04;

varying vec3 v_world_normal;
varying vec3 v_obj_pos;
varying float v_seed;
varying float v_ash;

vec3 wind_offset(vec3 vtx, vec4 col, mat4 model, float seed, float time) {
	vec3 w = vec3(dot(wind, normalize(model[0].xyz)), dot(wind, normalize(model[1].xyz)),
			dot(wind, normalize(model[2].xyz)));
	w.y = 0.0;
	float phase = seed * 6.2832 + dot(model[3].xyz, vec3(0.031, 0.017, 0.023));
	float t = time * wind_speed;
	float gust = 0.55 + 0.35 * sin(t * 0.37 + phase * 0.5) + 0.25 * sin(t * 0.93 + phase);
	float sway = gust + 0.18 * sin(t * 1.7 + phase * 2.3);
	float bend = col.r * col.r;
	vec3 off = w * bend * wind_bend * sway;
	off.y -= length(off) * 0.35 * col.r;
	return off;
}

void vertex() {
	v_seed = INSTANCE_CUSTOM.x;
	v_ash = clamp(INSTANCE_CUSTOM.y + ash_base, 0.0, 1.0);
	v_obj_pos = VERTEX;
	VERTEX += wind_offset(VERTEX, COLOR, MODEL_MATRIX, v_seed, TIME);
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	vec3 col = tex.rgb * tint.rgb * brightness;
	col *= 1.0 + (v_seed - 0.5) * hue_variation * 2.0;
	vec3 nmap = texture(normal_tex, UV).rgb;
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 up = normalize(world_pos);
	vec3 wn = normalize(v_world_normal);
	float ao = COLOR.b;

	// Moss: lower trunk, more on the upward / shaded side.
	if (moss_amount > 0.0) {
		vec3 moss = texture(moss_tex, UV * vec2(1.0, 1.4)).rgb;
		float h = 1.0 - smoothstep(0.0, moss_height, v_obj_pos.y);
		float m = moss_amount * h * (0.6 + 0.4 * tex.g / max(dot(tex.rgb, vec3(0.333)), 0.01) - 0.4)
				* (0.7 + 0.3 * dot(wn, up));
		m = smoothstep(0.15, 0.45, m + (1.0 - tex.r * 2.0) * 0.2);
		col = mix(col, moss, m);
	}
	// Ash: settles on top of branches and in the bark crevices.
	vec3 ash_t = texture(ash_tex, v_obj_pos.xz * ash_scale + v_obj_pos.y * 0.1).rgb;
	float lum = dot(tex.rgb, vec3(0.3, 0.59, 0.11));
	float facing = clamp(dot(wn, up) * 0.6 + 0.5, 0.0, 1.0);
	float ash = clamp(v_ash * (facing * 1.3 + (0.55 - lum) * 0.8), 0.0, 1.0);
	ash = smoothstep(0.1, 0.7, ash) * v_ash + ash * (1.0 - v_ash) * 0.3;
	col = mix(col, ash_t * ash_color.rgb, ash);

	ALBEDO = col;
	ROUGHNESS = roughness;
	NORMAL_MAP = nmap;
	NORMAL_MAP_DEPTH = normal_strength * (1.0 - ash * 0.6);
	AO = ao;
	AO_LIGHT_AFFECT = 0.4;
	EMISSION += ALBEDO * sky_ambient(world_pos, wn) * ao;

	if (vein_glow > 0.0) {
		float vein = smoothstep(vein_threshold, vein_threshold + 0.05, tex.b - tex.r)
				* smoothstep(0.45, 0.7, lum);
		float night = 1.0 - daylight(world_pos);
		EMISSION += vein_color.rgb * vein * vein_glow * (0.15 + night * 0.85);
	}
}
