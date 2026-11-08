// Tree bark (living and petrified). Shares the wind bend with foliage.gdshader so leaves stay on
// their branches: keep wind_bend / wind_speed equal on a tree's bark and leaf materials.
//
// Vertex colours: R = bend weight, G = branch phase, B = ambient occlusion.
// INSTANCE_CUSTOM.x = growth seconds + variation seed (fraction), .y = ash dusting, .z = birth time,
// .w = withering start (see "Growth and withering"; zeros are fine). Growth and wind match
// foliage.gdshader exactly, so the leaves stay on their branches while a tree grows.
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
// vegetation rollout: how much ash the bark's dark texels (its crevices) catch. Charred bark is dark everywhere and carries its own ash in the cracks.
uniform float ash_crevice = 0.8;
// The ash land's dead trees: ash lying on what faces the sky like a light snow (ash_top) and drifted against the foot (ash_foot, over ash_foot_h metres). 0 = off.
uniform float ash_top = 0.0;
uniform float ash_foot = 0.0;
uniform float ash_foot_h = 0.6;
// Petrified trees: crystal veins in the bark (blue-white parts of the texture) glow at night.
uniform vec4 vein_color : source_color = vec4(0.62, 0.82, 1.0, 1.0);
uniform float vein_glow = 0.0;
uniform float vein_threshold = 0.04;
// premium vegetation: per-instance LOD (see foliage_common.gdshaderinc). 0 = off, -1 the near mesh, 1 the far mesh.
instance uniform float lod_role = 0.0;
uniform float lod_begin = 170.0;
uniform float lod_fade = 30.0;
global uniform float veg_lod_scale;

// --- Growth and withering (identical in foliage, bark, crystal and rock.gdshader) ---------------------
// INSTANCE_CUSTOM.x = growth seconds (integer part) + variation seed (fraction); .z = birth time and
// .w = time withering started, both in world_time seconds (0 = always grown / alive). world_time is a
// global uniform that Scatter advances every frame (shader TIME can't be set and wraps). All zeros
// (gallery, plain MeshInstance3D) = fully grown and alive.
global uniform float world_time;
const float WITHER_SECONDS = 8.0;

// x = growth 0..1 (1 = grown), y = withering 0..1 (1 = gone), z = growth seconds, w = age in seconds.
vec4 growth_state(vec4 c) {
	float dur = floor(max(c.x, 0.0));
	float age = world_time - c.z;
	float p = (c.z > 0.0 && dur > 0.0) ? clamp(age / dur, 0.0, 1.0) : 1.0;
	float w = c.w > 0.0 ? clamp((world_time - c.w) / WITHER_SECONDS, 0.0, 1.0) : 0.0;
	return vec4(p, w, dur, age);
}

// Height scale of a growing / withering instance (also scales its wind sway).
float growth_scale(vec4 g) {
	float p = g.x;
	float s = 1.0 - pow(1.0 - p, 2.5) + 0.15 * p * pow(sin(3.14159 * p), 2.0);  // ~2.5% overshoot
	return s * (1.0 - 0.35 * smoothstep(0.0, 0.6, g.y)) * (1.0 - smoothstep(0.3, 1.0, g.y));
}

// Object-space vertex (origin at the base, +Y up). It grows from the base, height a little ahead of
// width, with a slight overshoot and a sway that settles as it reaches full size; it withers by
// slumping (lower, a touch wider, leaning over), then shrinks away.
vec3 growth_vertex(vec3 v, vec4 g, float seed) {
	if (g.x >= 1.0 && g.y <= 0.0) {
		return v;
	}
	float pw = clamp(g.x * 1.1 - 0.1, 0.0, 1.0);
	float sw = 1.0 - pow(1.0 - pw, 2.5) + 0.15 * pw * pow(sin(3.14159 * pw), 2.0);
	float slump = smoothstep(0.0, 0.6, g.y);
	sw *= (1.0 + 0.12 * slump) * (1.0 - smoothstep(0.3, 1.0, g.y));
	vec3 o = vec3(v.x * sw, v.y * growth_scale(g), v.z * sw);
	float a = seed * 6.2832;
	float lean = 0.05 * sin(g.w * 1.9 + seed * 9.0) * sin(3.14159 * g.x) + 0.12 * slump;
	o.xz += vec2(cos(a), sin(a)) * lean * o.y;
	return o;
}
// --- end growth ---

varying vec3 v_world_normal;
varying vec3 v_obj_pos;
varying vec3 v_up;
varying float v_cloud;
varying float v_seed;
varying float v_ash;
varying flat vec4 v_growth;

vec3 wind_offset(vec4 col, mat4 model, float seed, float time) {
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
	v_seed = fract(INSTANCE_CUSTOM.x);
	v_ash = clamp(INSTANCE_CUSTOM.y + ash_base, 0.0, 1.0);
	v_growth = growth_state(INSTANCE_CUSTOM);
	v_obj_pos = VERTEX;
	VERTEX = growth_vertex(VERTEX, v_growth, v_seed);
	VERTEX += wind_offset(COLOR, MODEL_MATRIX, v_seed, TIME) * growth_scale(v_growth);
	// premium vegetation: the near and far wood of a tree swap at the middle of the hand-over (see foliage_common.gdshaderinc).
	if (lod_role != 0.0) {
		float s = max(veg_lod_scale, 0.01);
		float m = (length(CAMERA_POSITION_WORLD - MODEL_MATRIX[3].xyz) - lod_begin * s) / max(lod_fade * s, 0.001);
		if ((lod_role < 0.0 && m >= 0.5) || (lod_role > 0.0 && m < 0.5)) {
			VERTEX = vec3(0.0);
		}
	}
	vec3 world_v = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_up = normalize(world_v);
	v_cloud = cloud_shadow(world_v);
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	// Trunks right in front of the camera dissolve (dithered), like the leaves.
	float near_k = smoothstep(2.0, 6.0, length(VERTEX));
	if (near_k < 0.999 && fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715)))) > near_k) discard;
	vec4 tex = texture(albedo_tex, UV);
	// M7 nature: far away the bark's fine contrast and normal detail settle (they only crawl at a few
	// pixels per trunk); the trunk keeps its colour and lighting.
	float calm = smoothstep(30.0, 150.0, length(VERTEX));
	tex.rgb = mix(tex.rgb, textureLod(albedo_tex, UV, 7.0).rgb, calm * 0.6);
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
	float ash = clamp(v_ash * (facing * 1.3 + (0.55 - lum) * ash_crevice), 0.0, 1.0);
	ash = smoothstep(0.1, 0.7, ash) * v_ash + ash * (1.0 - v_ash) * 0.3;
	if (ash_top + ash_foot > 0.0) {
		float lies = smoothstep(0.3, 0.75, dot(wn, up) + (lum - 0.3) * 0.5) * ash_top;
		float drift = ash_foot * (1.0 - smoothstep(0.0, ash_foot_h, v_obj_pos.y + (lum - 0.3) * 0.3));
		ash = max(ash, clamp(lies + drift, 0.0, 1.0) * (1.0 - v_growth.y));
	}
	col = mix(col, ash_t * ash_color.rgb, ash);
	// Withering: the wood dries out to a pale, dead grey.
	float dry = smoothstep(0.0, 0.6, v_growth.y);
	col = mix(col, vec3(dot(col, vec3(0.3, 0.59, 0.11))) * vec3(1.0, 0.95, 0.9) * 0.85, dry * 0.7);

	ALBEDO = col;
	ROUGHNESS = roughness;
	NORMAL_MAP = nmap;
	NORMAL_MAP_DEPTH = normal_strength * (1.0 - ash * 0.6) * (1.0 - 0.7 * calm);
	AO = ao;
	AO_LIGHT_AFFECT = 0.4;
	EMISSION += ALBEDO * sky_ambient(world_pos, wn) * ao;

	if (vein_glow > 0.0) {
		float vein = smoothstep(vein_threshold, vein_threshold + 0.05, tex.b - tex.r)
				* smoothstep(0.45, 0.7, lum);
		float night = 1.0 - daylight(world_pos);
		EMISSION += vein_color.rgb * vein * vein_glow * (0.15 + night * 0.85) * (1.0 - v_growth.y);
	}
}

// M8 world: the planet's own shadow and the clouds' (the default light had neither: the sun under the world lit
// trunks orange all night).
void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * smoothstep(-0.05, 0.05, dot(v_up, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz));
	}
	planet_light(NORMAL, LIGHT, VIEW, LIGHT_COLOR, shade, ROUGHNESS, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
