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

global uniform vec4 cloud_params;    // cloud bottom, cloud top (m above sea), shape scale (1/m), coverage
global uniform float cloud_rotation;  // weather drift around the planet's axis (radians)
global uniform samplerCube weather_map : filter_linear;
global uniform sampler3D cloud_shape : filter_linear, repeat_enable;

// How much sunlight reaches a point through the clouds (1 = clear). Mirrors the atmosphere pass's
// cloud density at the middle of the cloud layer, softened.
float cloud_shadow(vec3 world_pos) {
	float rc = planet_radius + mix(cloud_params.x, cloud_params.y, 0.3);
	float b = dot(world_pos, sun_direction);
	float c = dot(world_pos, world_pos) - rc * rc;
	float t = -b + sqrt(max(b * b - c, 0.0));
	vec3 cp = world_pos + sun_direction * t;
	vec3 d = normalize(cp);
	float a = cloud_rotation;
	vec3 wd = vec3(d.x * cos(a) - d.z * sin(a), d.y, d.x * sin(a) + d.z * cos(a));
	float cov = clamp(texture(weather_map, wd).r + (cloud_params.w - 0.5) * 0.8, 0.0, 1.0);
	vec4 s = texture(cloud_shape, cp * cloud_params.z + cloud_offset);
	float fbm_w = s.g * 0.625 + s.b * 0.25 + s.a * 0.125;
	float base = (s.r - (fbm_w - 1.0)) / (2.0 - fbm_w);
	float dens = clamp((base * 0.85 - (1.0 - cov)) / max(cov, 0.05), 0.0, 1.0);
	return 1.0 - smoothstep(0.0, 0.35, dens) * 0.72;
}

// The planet's own shadow for a directional light (sun or moon), as a soft terminator. Needed because
// terrain beyond the horizon is culled and never reaches the shadow map.
float planet_shadow(vec3 world_pos, vec3 light_dir_world) {
	return smoothstep(-0.05, 0.05, dot(normalize(world_pos), light_dir_world));
}

// Standard Lambert + GGX for a custom light(), with `shade` (shadows times cloud_shadow) applied.
// Usage inside light() (v_world = world position and v_cloud = cloud_shadow(v_world), both varyings):
//     float shade = ATTENUATION;
//     if (LIGHT_IS_DIRECTIONAL) shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
//     planet_light(NORMAL, LIGHT, VIEW, LIGHT_COLOR, shade, ROUGHNESS, DIFFUSE_LIGHT, SPECULAR_LIGHT);
void planet_light(vec3 n, vec3 l, vec3 v, vec3 light_color, float shade, float roughness,
		inout vec3 diffuse, inout vec3 specular) {
	float ndl = clamp(dot(n, l), 0.0, 1.0);
	if (ndl <= 0.0) return;
	diffuse += light_color * ndl * shade / PI;
	vec3 h = normalize(v + l);
	float ndh = clamp(dot(n, h), 0.0, 1.0);
	float ndv = max(dot(n, v), 1e-4);
	float a = max(roughness * roughness, 0.002);
	float a2 = a * a;
	float dd = ndh * ndh * (a2 - 1.0) + 1.0;
	float D = a2 / (PI * dd * dd);
	float k = (roughness + 1.0) * (roughness + 1.0) / 8.0;
	float G = (ndl / (ndl * (1.0 - k) + k)) * (ndv / (ndv * (1.0 - k) + k));
	float F = 0.04 + 0.96 * pow(1.0 - clamp(dot(v, h), 0.0, 1.0), 5.0);
	specular += light_color * (D * G * F / (4.0 * ndv)) * shade;
}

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
	vec3 day_sky = vec3(0.33, 0.42, 0.58);
	vec3 dusk_sky = vec3(0.44, 0.30, 0.38);  // (M8 world: rose-violet: shadows stay cool against the low sun)
	// M7 light: a soft blue night (a touch brighter and bluer than M6), more so under the moon.
	vec3 night_sky = vec3(0.026, 0.038, 0.076);
	vec3 sky = mix(night_sky, day_sky, day) + dusk_sky * dusk * 0.55;
	// M8 world: the blue hour. After sunset the whole sky still glows, and the land keeps its shape in it.
	sky += vec3(0.085, 0.115, 0.22) * smoothstep(-0.34, -0.1, e) * (1.0 - smoothstep(-0.08, 0.1, e));
	float moon = smoothstep(-0.1, 0.4, dot(up, moon_direction));
	sky += vec3(0.044, 0.066, 0.122) * moon * (1.0 - day);
	float hemi = 0.5 + 0.5 * dot(world_normal, up);
	vec3 bounce = vec3(0.26, 0.23, 0.20) * day * 0.48;  // (undersides stay readable, not black)
	return mix(bounce, sky, hemi);
}

#endif
