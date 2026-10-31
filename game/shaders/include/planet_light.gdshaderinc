// Shared lighting for everything that lives on the planet (terrain, water, foliage, people).
//
// The planet sits at the origin and space is black, so the Environment's ambient light is (nearly)
// off. Instead, sky light depends on where a surface is on the globe: blue by day, warm at dusk, dark
// blue at night (plus moonlight). Add it as emission:
//     EMISSION += ALBEDO * sky_ambient(world_pos, world_normal) * ao;
// `world_pos` / `world_normal` are world space (the planet is at the origin, so normalize(world_pos)
// is "up").
#ifndef PLANET_LIGHT_INC
#define PLANET_LIGHT_INC

global uniform vec3 sun_direction;   // unit vector from the planet toward the sun
global uniform vec4 sun_color;
global uniform vec3 moon_direction;  // unit vector toward the moon
global uniform float planet_radius;  // sea level, meters
global uniform float atmosphere_height;
global uniform vec3 cloud_offset;    // drift of the cloud field (shared with the atmosphere pass)
global uniform float cloud_coverage;
global uniform vec3 wind;            // world-space wind; length = strength (0..~3)

// >0 where the sun is above the horizon, <0 at night.
float sun_elevation(vec3 world_pos) {
	return dot(normalize(world_pos), sun_direction);
}

// 0 at night, 1 in full day, smooth through twilight.
float daylight(vec3 world_pos) {
	return smoothstep(-0.12, 0.3, sun_elevation(world_pos));
}

vec3 sky_ambient(vec3 world_pos, vec3 world_normal) {
	vec3 up = normalize(world_pos);
	float e = dot(up, sun_direction);
	float day = smoothstep(-0.12, 0.35, e);
	float dusk = smoothstep(-0.22, 0.0, e) * (1.0 - smoothstep(0.02, 0.32, e));
	vec3 day_sky = vec3(0.30, 0.45, 0.72);
	vec3 dusk_sky = vec3(0.60, 0.34, 0.30);
	vec3 night_sky = vec3(0.010, 0.016, 0.032);
	vec3 sky = mix(night_sky, day_sky, day) + dusk_sky * dusk * 0.55;
	float moon = smoothstep(-0.1, 0.4, dot(up, moon_direction));
	sky += vec3(0.020, 0.030, 0.055) * moon * (1.0 - day);
	float hemi = 0.5 + 0.5 * dot(world_normal, up);
	vec3 bounce = vec3(0.26, 0.23, 0.20) * day * 0.3;
	return mix(bounce, sky, hemi);
}

#endif
