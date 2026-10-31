#[compute]
#version 450
// The living surface. Flowing water scours ash away, wet ground holds moisture, and life grows
// where it is damp and ash-free and spreads to its neighbours. Lava burns everything it touches.
// The float state (eco) is published to the rgba8 `surface` the renderers and the CPU read.
//   0 init     eco <- surface (once, after world generation)
//   1 update   new eco into eco_tmp (reads neighbours)
//   2 publish  eco <- eco_tmp; write surface and surface2

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, rgba32f) uniform restrict imageCube eco_img;    // ash, life, moisture, crystal
layout(set = 0, binding = 1, rgba32f) uniform restrict imageCube eco_tmp;
layout(set = 0, binding = 2, r32f) uniform restrict readonly imageCube water_img;
layout(set = 0, binding = 3, rgba32f) uniform restrict readonly imageCube vel_img;
layout(set = 0, binding = 4, rg32f) uniform restrict readonly imageCube lava_img;
layout(set = 0, binding = 5, rgba8) uniform restrict imageCube surface_img;
layout(set = 0, binding = 6, rgba8) uniform restrict imageCube surface2_img; // basalt, wet, heat, lava
layout(set = 0, binding = 7, rgba32ui) uniform restrict readonly uimageCube nb_img;

layout(push_constant, std430) uniform Params {
	float pass_id;
	float size;
	float dt;
	float growth;     // life spread rate per second
	float scour;      // ash removed per (m/s of flow) per second
	float drying;     // moisture lost per second
	float wilt;       // life lost per second when dry or ashen
	float seed_rate;  // spontaneous greening of very damp, clean ground
} p;

#include "sim_common.glslinc"

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	int n = int(p.size);
	if (id.x >= n || id.y >= n) return;
	int pass_id = int(p.pass_id + 0.5);

	if (pass_id == 0) {
		imageStore(eco_img, id, imageLoad(surface_img, id));
		imageStore(surface2_img, id, vec4(0.0));
		return;
	}

	if (pass_id == 1) {
		vec4 e = imageLoad(eco_img, id);
		float w = imageLoad(water_img, id).r;
		vec3 vel = imageLoad(vel_img, id).xyz;
		vec2 lava = imageLoad(lava_img, id).rg;
		uvec4 nbs = imageLoad(nb_img, id);
		float nb_life = 0.0;
		float nb_moist = 0.0;
		for (int k = 0; k < 4; k++) {
			vec4 en = imageLoad(eco_img, nb_texel(nbs[k]));
			nb_life = max(nb_life, en.g);
			nb_moist += en.b * 0.25;
		}
		float wet = clamp(w / 0.04, 0.0, 1.0);
		float speed = length(vel);

		// Ash: flowing water carries it off; standing water slowly turns it to mud and soil.
		e.r -= p.dt * (p.scour * speed * wet + 0.004 * wet);
		// Moisture: water soaks the ground, damp spreads into the banks, everything dries slowly.
		e.b += p.dt * (wet * 0.25 + (nb_moist - e.b) * 0.08) - p.dt * p.drying * (1.0 - wet);
		e.b = clamp(e.b, 0.0, 1.0);
		// Crystals dissolve in water and never outlast the ash they grow from.
		e.a = min(e.a - p.dt * 0.02 * wet, e.r);

		// Life: grows on damp, clean ground from living neighbours (or spontaneously when very damp),
		// drowns under deep water, wilts when dry or buried in ash.
		float suit = smoothstep(0.25, 0.6, e.b) * (1.0 - smoothstep(0.15, 0.55, e.r)) * (1.0 - smoothstep(0.8, 2.5, w));
		float source = max(e.g, nb_life * 0.6) + p.seed_rate * smoothstep(0.65, 0.9, e.b);
		e.g += p.dt * p.growth * suit * source * (1.0 - e.g);
		float stress = smoothstep(0.2, 0.05, e.b) + smoothstep(0.5, 0.9, e.r) + smoothstep(1.5, 4.0, w);
		e.g -= p.dt * p.wilt * stress * e.g;

		// Lava burns life, ash and crystals to nothing.
		if (lava.x > 0.005) {
			e.g = 0.0;
			e.r = 0.0;
			e.a = 0.0;
			e.b = 0.0;
		}
		imageStore(eco_tmp, id, clamp(e, 0.0, 1.0));
		return;
	}

	if (pass_id == 2) {
		vec4 e = imageLoad(eco_tmp, id);
		imageStore(eco_img, id, e);
		imageStore(surface_img, id, e);
		float w = imageLoad(water_img, id).r;
		vec2 lava = imageLoad(lava_img, id).rg;
		vec4 s2 = imageLoad(surface2_img, id);
		// Basalt weathers slowly as life takes hold on it.
		s2.r = max(s2.r - p.dt * 0.002 * e.g, 0.0);
		s2.g = mix(s2.g, clamp(w / 0.05, 0.0, 1.0), min(p.dt * 0.8, 1.0)); // wetness (eases)
		s2.b = lava.x > 0.005 ? lava.y : max(s2.b - p.dt * 0.05, 0.0);    // heat, lingering
		s2.a = clamp(lava.x / 0.6, 0.0, 1.0);                               // lava cover
		imageStore(surface2_img, id, s2);
		return;
	}
}
