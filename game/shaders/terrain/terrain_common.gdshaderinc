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
// M8 world: fbm3, its two fine octaves fading to their mean with `k` (their cost goes with them at k = 0): far away
// they're below a pixel anyway, and every terrain pixel used to pay for them twice.
float fbm3_lod(vec3 p, float k) {
	float n = vnoise(p) * 0.5 + vnoise(p * 2.03) * 0.25 + 0.09375;
	if (k > 0.0) n += (vnoise(p * 4.07) * 0.125 + vnoise(p * 8.1) * 0.0625 - 0.09375) * k;
	return n;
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

// Caustics: the net of light that waves focus on a shallow bed. An iterated domain warp (after Dave Hoskins), which
// gives the thin, curved, uneven filaments of real caustics at a fraction of a Voronoi web's cost (it replaced
// one that read as cracked glass from the player's cameras). uv is in tiles; `iterations` 3 or 5. 0..1.
float caustic_net(vec2 uv, float t, int iterations) {
	vec2 p = mod(uv * 6.28318531, 6.28318531) - 250.0;
	vec2 i = p;
	float c = 1.0;
	const float INTEN = 0.005;
	for (int n = 0; n < iterations; n++) {
		float tt = t * (1.0 - 3.5 / float(n + 1));
		i = p + vec2(cos(tt - i.x) + sin(tt + i.y), sin(tt - i.y) + cos(tt + i.x));
		c += 1.0 / length(vec2(p.x / (sin(i.x + tt) / INTEN), p.y / (cos(i.y + tt) / INTEN)));
	}
	c /= float(iterations);
	c = 1.17 - pow(c, 1.4);
	return clamp(pow(abs(c), 8.0), 0.0, 1.0);
}

// Sea foam: a lacy web of bubbles (Voronoi cell borders) broken up by noise. 0..1.
// M8 world: the lace is a GPT-image of real sea foam (assets/textures/terrain/foam_lace.png, about 6 m a tile, set by
// Terrain.gd): one or two planar projections and two layers drifting apart, so it keeps changing. It replaced a Voronoi
// web that read as cracked glass from every play camera, and costs a quarter of it (a 3x3x3 cell search per pixel).
uniform sampler2D foam_lace_tex : filter_linear_mipmap, repeat_enable;
uniform bool has_foam_lace = false;

float foam_lace_tex2(vec2 q, float t) {
	float a = texture(foam_lace_tex, q / 6.1 + vec2(t * 0.011, t * 0.006)).r;
	float b = texture(foam_lace_tex, q.yx / 4.3 + vec2(0.37 - t * 0.008, 0.71 + t * 0.013)).r;
	return clamp(a * 0.75 + a * b * 1.1 + b * 0.12, 0.0, 1.0);
}

float foam_lace(vec3 p, float t) {
	if (has_foam_lace) {
		vec3 an = abs(normalize(p));
		float m = max(an.x, max(an.y, an.z));
		// The plane the surface faces most, the next one blending in only near the cube's diagonals.
		float f = an.y >= m ? foam_lace_tex2(p.xz, t) : (an.x >= m ? foam_lace_tex2(p.zy, t) : foam_lace_tex2(p.xy, t));
		vec3 r = an;
		if (an.y >= m) r.y = -1.0; else if (an.x >= m) r.x = -1.0; else r.z = -1.0;
		float m2 = max(r.x, max(r.y, r.z));
		float k = 0.5 * (1.0 - smoothstep(0.0, 0.06, m - m2));
		if (k > 0.002) {
			float f2 = r.y >= m2 ? foam_lace_tex2(p.xz, t) : (r.x >= m2 ? foam_lace_tex2(p.zy, t) : foam_lace_tex2(p.xy, t));
			f = mix(f, f2, k);
		}
		return f;
	}
	// Warped cells of uneven line width, and the web only holds together in patches: a whole web of straight
	// borders reads as cracked tiles on every beach.
	vec3 warp = vec3(vnoise(p * 0.8), vnoise(p * 0.8 + 7.1), vnoise(p * 0.8 + 13.7)) - 0.5;
	vec2 v = voronoi(p * 1.3 + warp * 1.6 + vec3(0.0, t * 0.05, 0.0));
	float web = 1.0 - smoothstep(0.015, 0.1 + 0.2 * vnoise(p * 2.3), v.y - v.x);
	float patches = smoothstep(0.34, 0.66, vnoise(p * 0.55 + vec3(t * 0.03)));
	float blobs = smoothstep(0.35, 0.75, vnoise(p * 3.1 + vec3(t * 0.1)));
	return clamp(web * (0.15 + 0.85 * patches) * 0.8 + blobs * 0.45, 0.0, 1.0);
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
	float ts = max(dot(normalize(flat_dir + up * 1e-4), normalize(flat_sun + up * 1e-4)), 0.0);
	// M8 world: at a low sun the sky is a gradient around the sun: violet-blue overhead and away from it, rose on the
	// way, gold and ember low down right under it. (One wide orange lobe made every far sea a flat pink sheet.)
	float low_k = (1.0 - h) * (1.0 - h);
	sky = mix(sky, vec3(0.10, 0.15, 0.34), dusk * 0.8);
	sky += vec3(0.36, 0.25, 0.44) * dusk * ts * ts * low_k * 0.45;  // (a dusky mauve: a rose lobe here was the pink band in the sea at 18:00)
	sky += vec3(1.0, 0.44, 0.14) * dusk * pow(ts, 26.0) * low_k * 1.5;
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

// ---- Rain and wet surfaces (M7 ground) --------------------------------------------------------------
// Where it is raining right now: the spell storms and natural showers that the atmosphere draws (at most
// four cells). Terrain.gd copies them from AtmosphereEffect.storms + natural_storms every frame. Columns of
// rain_cells: xyz = the cell's centre direction, w = intensity 0..1 (0 = unused); rain_radii = each cell's
// angular radius in radians. The same falloff as Caster.rain_at / Weather.rain_at.
global uniform mat4 rain_cells;
global uniform vec4 rain_radii;

float rain_at(vec3 up) {
	float r = 0.0;
	for (int i = 0; i < 4; i++) {
		vec4 c = rain_cells[i];
		if (c.w <= 0.001) continue;
		float ang = acos(clamp(dot(up, c.xyz), -1.0, 1.0));
		r = max(r, c.w * (1.0 - smoothstep(rain_radii[i] * 0.5, rain_radii[i] * 1.3, ang)));
	}
	return r;
}

// Rain ripples: rings spreading from drops that land at random spots and times. One drop site per cell of
// `cell` meters; `uv` is in meters on the water plane. Returns the surface slope (rise per meter along u, v)
// to tilt the normal with.
vec2 ripple_layer(vec2 uv, float t, float cell, float seed) {
	vec2 g = uv / cell;
	vec2 id = floor(g);
	vec2 f = fract(g) - 0.5;
	float h1 = hash3(vec3(id, seed));
	float h2 = hash3(vec3(id.yx + 17.0, seed + 3.0));
	vec2 dv = f - (vec2(h1, h2) - 0.5) * 0.3;
	float period = 0.9 + h1 * 0.7;
	float age = fract(t / period + h2);
	float r = length(dv);
	float w = 0.045;
	float x = (r - age * 0.36) / w;
	float env = (1.0 - age) * (1.0 - age) * exp(-x * x);
	// d/dr of sin(3x) exp(-x^2), with the envelope; cut where the ring would cross the cell's edge.
	float dh = (3.0 * cos(3.0 * x) - 2.0 * x * sin(3.0 * x)) * env / w * (1.0 - smoothstep(0.36, 0.48, r));
	return dv / max(r, 1e-4) * dh * 0.004 / cell;
}

// Two staggered layers of drops; `amount` 0..1 (how hard it rains).
vec2 rain_ripples(vec2 uv, float t, float amount) {
	vec2 s = ripple_layer(uv, t, 0.32, 1.0);
	s += ripple_layer(uv * 1.27 + vec2(0.37, 0.61), t * 1.13, 0.32, 7.0) * step(0.35, amount);
	// Wide rings on top: the small ones (10 cm) can't be seen from the player's cameras.
	s += ripple_layer(uv + vec2(0.13, 0.47), t * 0.62, 1.9, 13.0) * 2.4;
	return s * amount;
}

// M8 world: rings for the play cameras, up to about 1.3 m across, each one a clean circle. From 40-100 m the small rings
// above alias into the "faint chop", so `rain_ripples` fades out there and only these remain.
vec2 rain_rings_big(vec2 uv, float t, float amount) {
	vec2 s = ripple_layer(uv * 0.91 + vec2(0.71, 0.23), t * 0.5, 3.2, 19.0);
	s += ripple_layer(uv * 0.73 + vec2(0.17, 0.83), t * 0.41, 3.2, 23.0) * 0.8;
	return s * amount * 2.4;
}

// ---- Screen-space reflections (M7 ground) ---------------------------------------------------------
// Marches a reflected ray through the depth buffer (view space). Returns the colour it hits in rgb and a
// confidence in a (0: no hit, use the sky). `steps` sets the cost (8 to 24); `jitter` 0..1 per pixel hides
// banding between steps.
vec4 ssr_trace(sampler2D depth_tex, sampler2D screen_tex, mat4 proj, mat4 inv_proj, vec3 pos_v, vec3 r_v,
		int steps, float max_dist, float jitter) {
	float prev_t = 0.0;
	float t = 0.0;
	float fs = float(steps);
	for (int i = 0; i < 24; i++) {
		if (i >= steps) break;
		float k = (float(i) + jitter) / fs;
		t = max_dist * k * k + 0.15;
		vec3 q = pos_v + r_v * t;
		if (q.z > -0.05) break;  // passed behind the camera
		vec4 c = proj * vec4(q, 1.0);
		vec2 uv = c.xy / c.w * 0.5 + 0.5;
		if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) break;
		float d = textureLod(depth_tex, uv, 0.0).r;
		vec4 b = inv_proj * vec4(uv * 2.0 - 1.0, d, 1.0);
		float scene_z = b.z / b.w;
		float thick = max(0.6, (t - prev_t) * 1.5);
		if (q.z < scene_z && q.z > scene_z - thick) {
			// Refine between the last miss and this hit.
			float lo = prev_t;
			float hi = t;
			for (int j = 0; j < 4; j++) {
				float mid = (lo + hi) * 0.5;
				vec3 qm = pos_v + r_v * mid;
				vec4 cm = proj * vec4(qm, 1.0);
				vec2 um = cm.xy / cm.w * 0.5 + 0.5;
				vec4 bm = inv_proj * vec4(um * 2.0 - 1.0, textureLod(depth_tex, um, 0.0).r, 1.0);
				if (qm.z < bm.z / bm.w) hi = mid; else lo = mid;
			}
			vec3 qh = pos_v + r_v * hi;
			vec4 ch = proj * vec4(qh, 1.0);
			vec2 uh = ch.xy / ch.w * 0.5 + 0.5;
			vec2 edge = smoothstep(vec2(0.0), vec2(0.08), uh) * smoothstep(vec2(1.0), vec2(0.92), uh);
			float conf = edge.x * edge.y * (1.0 - smoothstep(0.6, 1.0, t / max_dist));
			return vec4(textureLod(screen_tex, uh, 0.0).rgb, conf);
		}
		prev_t = t;
	}
	return vec4(0.0);
}

#endif
