#[compute]
#version 450
// Spell brushes: every active effect adds water, life, height or lava with a smooth falloff.
// One dispatch per simulation step applies all of them.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, r32f) uniform restrict imageCube height_img;
layout(set = 0, binding = 1, r32f) uniform restrict imageCube water_img;
layout(set = 0, binding = 2, rgba32f) uniform restrict imageCube eco_img;   // ash, life, moisture, crystal
layout(set = 0, binding = 3, rg32f) uniform restrict imageCube lava_img;    // depth, temperature
layout(set = 0, binding = 4, std430) restrict readonly buffer Brushes {
	vec4 brush[];  // pairs: (center dir xyz, radius rad), (type, amount per sim-second, unused, unused)
};

layout(push_constant, std430) uniform Params {
	float size;
	float dt;
	float count;
	float pad;
} p;

#include "common.glslinc"

const int WATER = 0;   // rain, springs: metres of water per second at the centre
const int LIFE = 1;    // seed: raise life toward `amount`, and moisten a little
const int UPLIFT = 2;  // metres per second, broad dome
const int LAVA = 3;    // metres of lava per second at the vent, at full heat
const int CONE = 4;    // volcano cone: metres per second, steep, with a crater

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	int n = int(p.size);
	if (id.x >= n || id.y >= n) return;
	vec3 d = normalize(cube_dir(id.z, (vec2(id.xy) + 0.5) / p.size));
	float h = imageLoad(height_img, id).r;
	float w = imageLoad(water_img, id).r;
	vec4 eco = imageLoad(eco_img, id);
	vec2 lava = imageLoad(lava_img, id).rg;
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
		} else if (type == LIFE) {
			float f = 1.0 - smoothstep(0.4, 1.0, t + snoise(d * 40.0) * 0.15);
			eco.g = max(eco.g, b.y * f);
			eco.b = max(eco.b, 0.45 * f);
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
			float f = t < rim ? mix(0.55, 1.0, t / rim) : pow(1.0 - (t - rim) / (1.0 - rim), 1.6);
			h += amt * f;
		}
	}
	if (!changed) return;
	imageStore(height_img, id, vec4(h));
	imageStore(water_img, id, vec4(w));
	imageStore(eco_img, id, eco);
	imageStore(lava_img, id, vec4(lava, 0.0, 0.0));
}
