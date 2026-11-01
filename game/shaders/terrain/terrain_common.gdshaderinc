// Shared by the terrain, the sea and the rivers: value noise, a Voronoi web, the sky colour estimate
// for wet reflections, and the surf clock that keeps breaking waves (ocean.gdshader) and the swash
// running up the beach (terrain.gdshader) in step.
#ifndef TERRAIN_COMMON_INC
#define TERRAIN_COMMON_INC

// The wind that shaped the land over centuries (dunes, ripples, streaks). A constant on purpose: the
// live breeze (`wind`) may change, but landforms must not swim. Matches TimeOfDay's default wind.
const vec3 PREVAILING_WIND = vec3(0.92307692, 0.0, 0.38461538);

// Hash without sine (Dave Hoskins). Reduces with fract first, so large world coordinates stay precise.
float hash3(vec3 p3) {
	p3 = fract(p3 * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}
float hash1(float n) {
	return fract(sin(n * 0.1373 + 1.31) * 43758.5453);
}
float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), f.x), mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x), mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
float fbm3(vec3 p) {
	return vnoise(p) * 0.5 + vnoise(p * 2.03) * 0.25 + vnoise(p * 4.07) * 0.125 + vnoise(p * 8.1) * 0.0625;
}
float fbm2o(vec3 p) {
	return vnoise(p) * 0.667 + vnoise(p * 2.03) * 0.333;
}

// Distances to the nearest and second-nearest of a jittered grid of points (3D Voronoi).
vec2 voronoi(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int z = -1; z <= 1; z++)
	for (int y = -1; y <= 1; y++)
	for (int xx = -1; xx <= 1; xx++) {
		vec3 o = vec3(float(xx), float(y), float(z));
		vec3 r = o + vec3(hash3(i + o), hash3(i + o + 17.0), hash3(i + o + 31.0)) - f;
		float d = dot(r, r);
		if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
	}
	return sqrt(vec2(d1, d2));
}

// Caustic web: bright where the cell borders of a drifting Voronoi pattern meet.
float caustic(vec3 x) {
	vec2 v = voronoi(x);
	return 1.0 - smoothstep(0.0, 0.25, v.y - v.x);
}

// Sea foam: a lacy web of bubbles (Voronoi cell borders) broken up by noise. 0..1.
float foam_lace(vec3 p, float t) {
	vec2 v = voronoi(p * 1.3 + vec3(0.0, t * 0.05, 0.0));
	float web = 1.0 - smoothstep(0.02, 0.22, v.y - v.x);
	float blobs = smoothstep(0.35, 0.75, vnoise(p * 3.1 + vec3(t * 0.1)));
	return clamp(web * 0.8 + blobs * 0.45, 0.0, 1.0);
}

// Rough estimate of the sky seen in a direction from a point on the planet (for wet reflections).
vec3 sky_estimate(vec3 dir, vec3 up, vec3 sun_dir) {
	float e = dot(up, sun_dir);
	float day = smoothstep(-0.1, 0.3, e);
	float h = clamp(dot(dir, up), 0.0, 1.0);
	vec3 zenith = vec3(0.10, 0.25, 0.60);
	vec3 horizon = vec3(0.55, 0.70, 0.85);
	vec3 sky = mix(horizon, zenith, pow(h, 0.5)) * day;
	float dusk = smoothstep(-0.2, 0.0, e) * (1.0 - smoothstep(0.0, 0.35, e));
	vec3 flat_dir = dir - up * dot(dir, up);
	vec3 flat_sun = sun_dir - up * e;
	float toward_sun = pow(max(dot(normalize(flat_dir + up * 1e-4), normalize(flat_sun + up * 1e-4)), 0.0), 3.0);
	sky += vec3(1.0, 0.45, 0.2) * dusk * toward_sun * (1.0 - h) * 1.2;
	sky += vec3(0.01, 0.015, 0.03) * (1.0 - day);
	return sky * 1.15;
}

// ---- The surf clock -------------------------------------------------------------------------------
// Waves reach the beach every SURF_PERIOD seconds. Neighbouring stretches of coast get theirs a little
// apart, so each wave sweeps along the shore instead of landing everywhere at once.
const float SURF_PERIOD = 8.0;
// Cycles of delay for a crest at `depth` meters to reach the waterline (waves slow in shallow water).
const float SURF_TRAVEL = 0.55;

float surf_phase(vec3 p) {
	return vnoise(p * 0.028) * 1.7 + vnoise(p * 0.083 + 13.0) * 0.45;
}

// Clock for the swash at this spot: x = time in waves; fract(x) = 0 when a wave reaches the waterline.
float surf_clock(vec3 p, float t) {
	return t / SURF_PERIOD + surf_phase(p);
}

// How big wave number `n` is here (0..1). Varies along the coast and from wave to wave.
float surf_strength(vec3 p, float n) {
	return vnoise(p * 0.045 + vec3(n * 3.71, n * 1.37, 0.0));
}

// The swash is measured in meters inland from the waterline (terrain.gdshader estimates that distance
// from height and slope), so it keeps its width on steep and flat beaches alike.
// How far up the beach wave `n` runs.
float swash_max(vec3 p, float n) {
	return mix(1.4, 3.4, surf_strength(p, n));
}

const float SWASH_BASE = -0.6;   // where the swash starts and ends (just out in the water)
const float SWASH_RISE = 0.3;    // fraction of a cycle spent running up the beach

// The swash's edge (meters inland) at cycle position u (0..1) for a wave reaching up to rmax.
float swash_edge(float u, float rmax) {
	if (u < SWASH_RISE) {
		float k = 1.0 - u / SWASH_RISE;
		return mix(SWASH_BASE, rmax, 1.0 - k * k);
	}
	return mix(rmax, SWASH_BASE, (u - SWASH_RISE) / (1.0 - SWASH_RISE));
}

// When (cycle position) the retreating backwash uncovers the ground x meters inland; > 1 if never covered.
float swash_uncover(float x, float rmax) {
	if (x >= rmax) return 2.0;
	return SWASH_RISE + (1.0 - SWASH_RISE) * (rmax - x) / max(rmax - SWASH_BASE, 1e-3);
}

#endif
