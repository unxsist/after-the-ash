#[compute]
#version 450
// Spell brushes: every active effect adds water, life, height, lava or cover with a smooth falloff.
// One dispatch per simulation step applies all of them. Amounts are per simulated second (SpellPhysics).

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, r32f) uniform restrict imageCube height_img;
layout(set = 0, binding = 1, r32f) uniform restrict imageCube water_img;
layout(set = 0, binding = 2, rgba32f) uniform restrict imageCube eco_img;   // ash, life, moisture, fire
layout(set = 0, binding = 3, rg32f) uniform restrict imageCube lava_img;    // depth, temperature
layout(set = 0, binding = 4, std430) restrict readonly buffer Brushes {
	// pairs: (center dir xyz, radius rad), (type, amount per sim-second, p0, p1)
	vec4 brush[];
};
layout(set = 0, binding = 5, rgba32f) uniform restrict imageCube cover_img; // marsh, roots, fertile, ground water

layout(push_constant, std430) uniform Params {
	float size;
	float dt;
	float count;
	float pad;
} p;

#include "common.glslinc"
#define SIM_MARSH
#include "sim_common.glslinc"
#include "sim_window.glslinc"

const int WATER = 0;    // springs: metres of water per second at the centre
const int LIFE = 1;     // seed: raise life toward `amount`, and moisten a little
const int UPLIFT = 2;   // metres per second, broad dome
const int LAVA = 3;     // metres of lava per second at the vent, at full heat
const int CONE = 4;     // volcano cone: metres per second, steep, with a crater
const int RAIN = 5;     // a soaking: metres of rain per second at the centre (the soil drinks most of it,
                        // eco.glsl); p0 = ash washed off per metre of rain
const int WETLAND = 6;  // marsh per second at the centre: wet ground, ground water, shallow hollows for pools
const int ROOTBIND = 7; // roots per second at the centre: bind the soil against erosion
const int BRIDGE = 8;   // a root bridge's growing tip: raises the ground toward `amount` (m above sea level)
const int STILLNESS = 10; // the Stillness holds a place until she heals it (Main, on a new journey): life gone, ash
                          // back, the soil and the ground water dry. Sets the state at once, whatever the amount.
const int ASH_WIND = 9; // the Stillness's ash front (Mission 2): an ellipse across its path (radius = half its
                        // width, half as deep along the path), travelling along p1 (an angle in the centre's
                        // tangent frame, AshWind.frame()). On dry, bare, unrooted land it lays `amount` ash per
                        // second (less under life), wilts young life by p0 per second and dries the soil; wet
                        // soil, water, marsh and roots shelter the ground (AshWind.exposure() mirrors this).

void main() {
	ivec3 id = sim_id();
	int n = int(p.size);
	if (id.x >= n || id.y >= n) return;
	vec3 d = normalize(cube_dir(id.z, (vec2(id.xy) + 0.5) / p.size));
	float h = imageLoad(height_img, id).r;
	float w = imageLoad(water_img, id).r;
	vec4 eco = imageLoad(eco_img, id);
	vec2 lava = imageLoad(lava_img, id).rg;
	vec4 cv = imageLoad(cover_img, id);
	bool changed = false;
	for (int i = 0; i < int(p.count); i++) {
		vec4 a = brush[i * 2];
		vec4 b = brush[i * 2 + 1];
		float ang = acos(clamp(dot(d, a.xyz), -1.0, 1.0));
		if (ang > a.w) continue;
		float t = ang / a.w;
		int type = int(b.x + 0.5);
		float amt = b.y * p.dt;
		changed = true;
		if (type == WATER) {
			w += amt * (1.0 - smoothstep(0.35, 1.0, t)) * (0.85 + 0.3 * snoise(d * 60.0));
		} else if (type == RAIN) {
			// Even over most of the area, thinning out at the edge, a little patchy.
			float f = (1.0 - smoothstep(0.5, 1.0, t)) * (0.8 + 0.4 * smoothstep(-0.6, 0.6, snoise(d * 45.0)));
			w += amt * f;
			eco.r -= amt * f * b.z * eco.r;
		} else if (type == LIFE) {
			float f = 1.0 - smoothstep(0.4, 1.0, t + snoise(d * 40.0) * 0.15);
			eco.g = max(eco.g, b.y * f);
			eco.b = max(eco.b, b.z * f);
		} else if (type == UPLIFT) {
			float f = cos(t * 1.5708);
			h += amt * f * f;
		} else if (type == LAVA) {
			float f = 1.0 - smoothstep(0.0, 1.0, t);
			lava.x += amt * f;
			lava.y = max(lava.y, f > 0.05 ? 1.0 : lava.y);
		} else if (type == CONE) {
			// A volcano's flanks rise steeply toward a rim, with a shallow crater inside.
			float rim = 0.22;
			float f = t < rim ? mix(0.85, 1.0, t / rim) : pow(1.0 - (t - rim) / (1.0 - rim), 1.6);
			h += amt * f;
		} else if (type == WETLAND) {
			// Marsh with a ragged edge; the soil and the ground water fill, and the ground settles a little into
			// hollows (p0 = metres of settling per second) where the ground water wells up as pools (eco.glsl).
			float edge = snoise(d * 30.0) * 0.18;
			float f = 1.0 - smoothstep(0.55, 1.0, t + edge);
			cv.r = min(cv.r + amt * f, 1.0);
			cv.a = max(cv.a, 0.95 * f);
			eco.b = max(eco.b, 0.95 * f);
			eco.g = max(eco.g, 0.25 * f);
			eco.r -= amt * f * 0.8 * eco.r;
			float hollow = marsh_hollow(d);
			if (h > 0.3) h -= p.dt * b.z * f * hollow * (1.0 - cv.r * 0.5);
		} else if (type == ROOTBIND) {
			float edge = snoise(d * 26.0) * 0.15;
			float f = 1.0 - smoothstep(0.5, 1.0, t + edge);
			cv.g = min(cv.g + amt * f, 1.0);
			eco.g = max(eco.g, 0.2 * f);
			eco.b = max(eco.b, 0.3 * f);
		} else if (type == STILLNESS) {
			float f = (1.0 - smoothstep(0.72, 1.0, t + snoise(d * 24.0) * 0.08)) * step(0.3, h);
			eco.r = mix(eco.r, max(eco.r, 0.62 + 0.14 * snoise(d * 31.0)), f);
			eco.g *= 1.0 - f;
			eco.b = mix(eco.b, min(eco.b, 0.22), f);
			cv.a *= 1.0 - f;
		} else if (type == ASH_WIND) {
			vec3 c = a.xyz;
			vec3 tt = normalize(cross(c, abs(c.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
			vec3 bt = cross(c, tt);
			vec3 along = tt * cos(b.w) + bt * sin(b.w);
			vec3 q = d - c * dot(d, c);
			float e = length(vec2(dot(q, along) / (a.w * 0.5), dot(q, cross(c, along)) / a.w));
			float f = 1.0 - smoothstep(0.45, 1.0, e + snoise(d * 22.0) * 0.15);
			if (f <= 0.0) continue;
			float soaked = smoothstep(0.72, 0.95, eco.b);  // (rain-soaked: ordinary damp soil, about 0.7 here, shelters nothing)
			float pooled = smoothstep(0.004, 0.03, w);
			// (Bound roots shelter: Rootbind's, not the half-strength roots any old growth has grown by itself.)
			float shelter = clamp(max(max(cv.r * 1.4, smoothstep(0.5, 0.85, cv.g)), max(soaked, pooled)), 0.0, 1.0);
			float expo = (1.0 - shelter) * step(0.3, h) * f;
			float young = 1.0 - 0.35 * smoothstep(0.6, 0.95, eco.g);
			eco.r += amt * expo * (1.0 - 0.6 * eco.g);
			eco.g -= p.dt * b.z * expo * young * eco.g;
			eco.b -= amt * 1.6 * expo;  // (it dries the soil hard: that is what stops the soil's own growth under it)
		} else if (type == BRIDGE) {
			// The tip of a growing root bridge: a rounded causeway of rooted ground up to `amount` (absolute
			// height), rising quickly under the tip. Water on it runs off by itself.
			float f = 1.0 - smoothstep(0.55, 1.0, t);
			float top = b.y - 0.35 * t * t;
			if (top > h) {
				h = mix(h, top, min(p.dt * 2.5 * f, 1.0));
				eco.r *= 0.5;
				eco.g = max(eco.g, 0.6 * f);
				eco.b = max(eco.b, 0.7 * f);
				cv.g = max(cv.g, f);
			}
		}
	}
	if (!changed) return;
	imageStore(height_img, id, vec4(h));
	imageStore(water_img, id, vec4(w));
	imageStore(eco_img, id, clamp(eco, 0.0, 1.0));
	imageStore(lava_img, id, vec4(lava, 0.0, 0.0));
	imageStore(cover_img, id, cv);
}
