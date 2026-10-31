// The sea: a sphere at sea level. Light is absorbed along the real path through the water (from the
// depth buffer), the seabed shows through with refraction, and the surface reflects a sky estimate.
shader_type spatial;
render_mode cull_back, depth_draw_always, specular_schlick_ggx;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform samplerCube height_map : filter_linear, repeat_disable;
uniform samplerCube surface_map : filter_linear, repeat_disable;
uniform sampler2D wave_a : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D wave_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D foam_noise : filter_linear_mipmap, repeat_enable;

uniform vec3 shallow_color : source_color = vec3(0.05, 0.25, 0.28);
uniform vec3 deep_color : source_color = vec3(0.008, 0.05, 0.11);
uniform vec3 ash_water_color : source_color = vec3(0.30, 0.34, 0.34);
uniform vec3 absorption = vec3(0.45, 0.11, 0.07);
uniform float wave_scale = 18.0;
uniform float wave_strength = 0.35;

varying vec3 v_world;
varying float v_cloud;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec3 sample_waves(vec3 p, vec3 up) {
	// Two scrolling layers, mapped from the two most aligned axis planes.
	vec3 w = pow(abs(up), vec3(4.0));
	w /= w.x + w.y + w.z;
	vec2 drift = vec2(TIME * 0.012, TIME * 0.007);
	vec3 n = vec3(0.0);
	vec2 uvs[3] = {p.zy, p.xz, p.xy};
	for (int i = 0; i < 3; i++) {
		if (w[i] < 0.02) continue;
		vec2 uv = uvs[i] / wave_scale;
		vec3 a = texture(wave_a, uv + drift).xyz * 2.0 - 1.0;
		vec3 b = texture(wave_b, uv * 2.3 - drift * 1.7).xyz * 2.0 - 1.0;
		vec2 t = (a.xy + b.xy * 0.6) * wave_strength;
		vec3 off = i == 0 ? vec3(0.0, t.y, t.x) : (i == 1 ? vec3(t.x, 0.0, t.y) : vec3(t.x, t.y, 0.0));
		n += off * w[i];
	}
	return normalize(up + n - up * dot(n, up));
}

// Rough estimate of the sky seen in a direction from a point on the planet.
vec3 sky_estimate(vec3 dir, vec3 up) {
	float e = dot(up, sun_direction);
	float day = smoothstep(-0.1, 0.3, e);
	float h = clamp(dot(dir, up), 0.0, 1.0);
	vec3 zenith = vec3(0.10, 0.25, 0.60);
	vec3 horizon = vec3(0.55, 0.70, 0.85);
	vec3 sky = mix(horizon, zenith, pow(h, 0.5)) * day;
	float dusk = smoothstep(-0.2, 0.0, e) * (1.0 - smoothstep(0.0, 0.35, e));
	float toward_sun = pow(max(dot(normalize(dir - up * dot(dir, up)), normalize(sun_direction - up * e)), 0.0), 3.0);
	sky += vec3(1.0, 0.45, 0.2) * dusk * toward_sun * (1.0 - h) * 1.2;
	sky += vec3(0.01, 0.015, 0.03) * (1.0 - day);
	return sky * 1.15;
}

void fragment() {
	vec3 up = normalize(v_world);
	vec3 n = sample_waves(v_world, up);
	vec3 V = normalize(CAMERA_POSITION_WORLD - v_world);
	float dist = length(CAMERA_POSITION_WORLD - v_world);
	// Waves flatten out with distance (and from orbit) so the sea doesn't sparkle into noise.
	float far_k = smoothstep(60.0, 450.0, dist);
	n = normalize(mix(n, up, far_k * 0.6));

	// Path length through the water behind this pixel.
	float raw_depth = texture(depth_tex, SCREEN_UV).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	behind.xyz /= behind.w;
	float path = max(length(behind.xyz) - length(VERTEX), 0.0);
	if (raw_depth <= 0.0) path = 200.0;

	float seabed = textureLod(height_map, up, 0.0).r;
	float column = max(-seabed, 0.0);

	vec3 vn = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	vec2 refr_uv = SCREEN_UV + vn.xy * 0.03 * smoothstep(0.0, 4.0, path) / max(dist * 0.02, 1.0);
	// Don't refract things that are in front of the water.
	float refr_depth = texture(depth_tex, refr_uv).r;
	vec4 refr_pos = INV_PROJECTION_MATRIX * vec4(refr_uv * 2.0 - 1.0, refr_depth, 1.0);
	refr_pos.xyz /= refr_pos.w;
	if (length(refr_pos.xyz) < length(VERTEX)) refr_uv = SCREEN_UV;
	vec3 scene = textureLod(screen_tex, refr_uv, 0.0).rgb;

	float day = daylight(v_world);
	v_cloud = cloud_shadow(v_world);
	float ash = texture(surface_map, up).r;
	vec3 body = mix(shallow_color, deep_color, 1.0 - exp(-column * 0.09));
	body = mix(body, ash_water_color * mix(0.6, 1.0, exp(-column * 0.1)), ash * 0.55);
	vec3 lit = body * (sky_ambient(v_world, up) * 1.4 + sun_color.rgb * max(dot(up, sun_direction), 0.0) * 0.55 * v_cloud);
	vec3 trans = exp(-absorption * path * 0.6);
	vec3 water = scene * trans + lit * (1.0 - trans);

	float fres = 0.02 + 0.98 * pow(1.0 - max(dot(n, V), 0.0), 5.0);
	fres *= mix(1.0, 0.7, far_k);
	vec3 refl = sky_estimate(reflect(-V, n), up) * mix(0.75, 1.0, v_cloud);

	// Foam where the sea meets the shore, pulsing slowly.
	float shore = 1.0 - smoothstep(0.0, 0.45, min(column, path * 0.5));
	float fn = texture(foam_noise, v_world.xz * 0.11 + vec2(TIME * 0.01)).r * texture(foam_noise, v_world.zy * 0.07 - vec2(TIME * 0.013)).r;
	float band = 0.5 + 0.5 * sin(column * 9.0 - TIME * 1.1 + fn * 6.0);
	float foam = clamp(shore * (0.25 + band * 0.6) * smoothstep(0.12, 0.4, fn * 1.6), 0.0, 1.0) * 0.85;
	foam *= 1.0 - smoothstep(180.0, 520.0, dist); // foam lines would outline every coast from orbit

	ALBEDO = vec3(0.85, 0.88, 0.88) * foam;
	ROUGHNESS = mix(mix(0.04, 0.16, far_k), 0.7, foam);
	METALLIC = 0.0;
	SPECULAR = 0.5 * (1.0 - foam);
	NORMAL = vn;
	EMISSION = mix(water + refl * fres * (0.25 + 0.75 * day), vec3(0.0), foam) + vec3(0.85) * foam * sky_ambient(v_world, up);
}

void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
	}
	planet_light(NORMAL, LIGHT, VIEW, LIGHT_COLOR, shade, ROUGHNESS, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
