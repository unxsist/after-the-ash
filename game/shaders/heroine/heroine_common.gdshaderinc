// Shared by the heroine's materials (src/heroine/heroine_looks.gd).
//
// Vertex colours (baked by art/blender/heroine): R = sway (wind flutter weight), G = ambient
// occlusion, B = ash dust on hems / glow on embers, A = face projection mask (skin) or trim
// visibility (wool). UV2 = the face projection (skin, eyes) or the gold trim band (wool).
//
// Lighting follows planet_light.gdshaderinc: sky light is added as emission, the sun and moon go
// through a custom light() with cloud and planet shadows. On top: a soft rim so she separates from
// the ground when seen from above, and wrap/sheen terms per material.
#ifndef HEROINE_COMMON_INC
#define HEROINE_COMMON_INC

#include "res://shaders/include/planet_light.gdshaderinc"

uniform float rim_strength : hint_range(0.0, 2.0) = 0.35;
uniform vec4 rim_tint : source_color = vec4(1.0, 0.84, 0.6, 1.0);
uniform float ambient_strength : hint_range(0.0, 2.0) = 1.0;
// M8: readability from the god's-eye cameras. Past about 15 m she gains a soft self-lift (she is the one figure the
// player must find, and her dark hair and wool would otherwise sink into the grass); close up it is gone.
uniform float far_lift : hint_range(0.0, 2.0) = 0.5;
uniform float flutter : hint_range(0.0, 0.1) = 0.0;
// Ember light from the staff (set every frame by the heroine; w = strength, 0 = off). Lit in the
// shader rather than by an OmniLight3D alone, so it stays soft and cheap.
uniform vec4 ember_pos = vec4(0.0);
uniform vec4 ember_color : source_color = vec4(1.0, 0.55, 0.2, 1.0);

varying vec3 v_world;
varying vec3 v_world_normal;
varying float v_cloud;
varying vec3 v_local;

// Milestone 7, the spirit glide: `dissolve` (0 = whole, 1 = gone; the heroine sets it through
// HeroineLooks.set_all) takes her apart into light from the feet up, glowing where she breaks up, and
// puts her back together the same way. Every material calls HERO_DISSOLVE last in fragment().
uniform float dissolve : hint_range(0.0, 1.0) = 0.0;
uniform vec4 dissolve_color : source_color = vec4(1.0, 0.8, 0.48, 1.0);

float hero_hash(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

float hero_vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(hero_hash(i), hero_hash(i + vec3(1.0, 0.0, 0.0)), f.x);
	float b = mix(hero_hash(i + vec3(0.0, 1.0, 0.0)), hero_hash(i + vec3(1.0, 1.0, 0.0)), f.x);
	float c = mix(hero_hash(i + vec3(0.0, 0.0, 1.0)), hero_hash(i + vec3(1.0, 0.0, 1.0)), f.x);
	float d = mix(hero_hash(i + vec3(0.0, 1.0, 1.0)), hero_hash(i + vec3(1.0, 1.0, 1.0)), f.x);
	return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);
}

// 0 at her feet, 1 at the crown, broken up by noise on the body (model space, so it moves with her).
float hero_dissolve_value(vec3 world, vec3 origin) {
	vec3 up = normalize(origin);
	float h = clamp(dot(world - origin, up) / 1.8, 0.0, 1.0);
	float n = hero_vnoise(v_local * 11.0) * 0.6 + hero_vnoise(v_local * 29.0) * 0.4;
	return h * 0.6 + n * 0.4;
}

#define HERO_DISSOLVE if (dissolve > 0.0) { float hd_v = hero_dissolve_value(v_world, NODE_POSITION_WORLD) - (dissolve * 1.12 - 0.06); if (hd_v < 0.0) { discard; } EMISSION += dissolve_color.rgb * 9.0 * (1.0 - smoothstep(0.0, 0.07, hd_v)) * min(dissolve * 8.0, 1.0); }

// Wind flutter (metres), weighted by the vertex colour's sway channel. `wind` is world space.
vec3 hero_flutter(vec3 vertex, vec4 col, mat4 model, float time) {
	vec3 wl = wind * mat3(model);
	float s = col.r;
	float ph = dot(vertex, vec3(7.1, 5.3, 6.7));
	float g = 0.55 + 0.45 * sin(time * 0.9 + ph * 0.3);
	vec3 w = wl * (0.6 * sin(time * 2.7 + ph) + 0.4 * sin(time * 4.3 + ph * 1.7)) * g;
	w.y *= 0.3;
	return (w + wl * 0.35 * g) * flutter * s * s;
}

// Call in vertex() after any displacement (varyings can only be written there, not in functions).
#define HERO_VERTEX_COMMON v_local = VERTEX; v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz); v_cloud = cloud_shadow(v_world);

// Sky light, the ember's glow, a warm bounce at dusk, moonlight at night and the rim, all as emission
// (space is black).
vec3 hero_ambient(vec3 albedo, vec3 n_view, vec3 view, mat4 inv_view, float ao) {
	vec3 wn = normalize((inv_view * vec4(n_view, 0.0)).xyz);
	vec3 sky = sky_ambient(v_world, wn) * ambient_strength;
	vec3 e = albedo * sky * ao;
	vec3 up = normalize(v_world);
	float sun_e = dot(up, sun_direction);
	float day = daylight(v_world);
	float ndu = dot(wn, up);
	// Dusk: the low sun warms the land and the land warms her from below and from the sun's side.
	float dusk = smoothstep(-0.16, 0.02, sun_e) * (1.0 - smoothstep(0.05, 0.35, sun_e));
	vec3 sun_flat = normalize(sun_direction - up * sun_e + up * 0.05);
	float toward_sun = clamp(dot(wn, sun_flat) * 0.5 + 0.5, 0.0, 1.0);
	e += albedo * vec3(0.62, 0.34, 0.17) * dusk * (0.55 - 0.45 * ndu) * (0.35 + 0.65 * toward_sun) * 0.42 * ao;
	// Night: a cool moon fill and a silver edge.
	float night = 1.0 - smoothstep(-0.18, 0.05, sun_e);
	float moon_up = smoothstep(-0.05, 0.3, dot(up, moon_direction));
	float ndm = clamp((dot(wn, moon_direction) + 0.35) / 1.35, 0.0, 1.0);
	e += albedo * vec3(0.10, 0.15, 0.27) * ndm * night * (0.35 + 0.65 * moon_up) * 0.55 * ao;
	if (ember_pos.w > 0.0) {
		vec3 d = ember_pos.xyz - v_world;
		float r = length(d);
		float fall = ember_pos.w / (1.0 + r * r * 6.0);
		float ndl = clamp(dot(wn, d / max(r, 1e-4)) * 0.6 + 0.4, 0.0, 1.0);
		e += albedo * ember_color.rgb * fall * ndl * mix(ao, 1.0, 0.5);
	}
	float f = pow(1.0 - clamp(dot(n_view, view), 0.0, 1.0), 3.0);
	float sun_up = clamp(sun_e * 0.5 + 0.5, 0.0, 1.0);
	vec3 rim_day = rim_tint.rgb * (0.4 + 0.6 * sun_color.rgb) * (0.35 + 0.65 * sun_up);
	vec3 rim_night = vec3(0.22, 0.32, 0.55) * (0.45 + 0.55 * moon_up);
	vec3 rim = mix(rim_night, rim_day, day) + vec3(1.0, 0.55, 0.28) * dusk * 0.5;
	// The rim is light reflected by the surface, so it takes the surface's colour (dark wool stays
	// green at grazing angles instead of turning beige).
	e += rim * f * rim_strength * mix(0.6, 1.0, ao) * (albedo * 1.8 + 0.03);
	float far = smoothstep(15.0, 55.0, length(v_world - inv_view[3].xyz));
	if (far > 0.0) {
		vec3 lift = mix(vec3(0.20, 0.24, 0.34), vec3(0.92, 0.88, 0.80), day);
		e += albedo * lift * far * far_lift + rim * pow(1.0 - clamp(dot(n_view, view), 0.0, 1.0), 2.0) * far * far_lift * 0.25 * (albedo + 0.05);
	}
	return e;
}

float hero_shade(float attenuation, bool directional, vec3 light_view, mat4 inv_view) {
	float shade = attenuation;
	if (directional) {
		shade *= v_cloud * planet_shadow(v_world, (inv_view * vec4(light_view, 0.0)).xyz);
	}
	return shade;
}

// GGX with Schlick's Fresnel from `f0` (0.04 for cloth, skin and wood; 1.0 = the caller applies its own
// Fresnel or colour, as metals do). Without the Fresnel term rough dielectrics get a white sheen many
// times too strong (light() receives the light's specular in SPECULAR_AMOUNT, not the material's).
float hero_ggx(vec3 n, vec3 l, vec3 v, float roughness, float f0) {
	vec3 h = normalize(v + l);
	float ndl = clamp(dot(n, l), 0.0, 1.0);
	float ndh = clamp(dot(n, h), 0.0, 1.0);
	float ndv = max(dot(n, v), 1e-4);
	float a = max(roughness * roughness, 0.002);
	float a2 = a * a;
	float dd = ndh * ndh * (a2 - 1.0) + 1.0;
	float D = a2 / (PI * dd * dd);
	float k = (roughness + 1.0) * (roughness + 1.0) / 8.0;
	float G = (ndl / (ndl * (1.0 - k) + k)) * (ndv / (ndv * (1.0 - k) + k));
	float F = f0 + (1.0 - f0) * pow(1.0 - clamp(dot(v, h), 0.0, 1.0), 5.0);
	return D * G * F / (4.0 * ndv) * ndl;
}

#endif
