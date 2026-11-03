#[compute]
#version 450
// Lava: a viscous version of the virtual-pipes water model. Hot lava runs, cooling lava stiffens,
// and cold lava solidifies into the ground (height) and marks it as basalt. Water and the sea
// quench it fast, which is how lava builds new land out into the sea.
//   0 flux     outflow through 4 pipes, scaled by fluidity (temperature)
//   1 update   new depth and heat-weighted temperature into lava_tmp; cooling
//   2 settle   copy lava_tmp back, solidify cold lava into height, boil off water on hot lava

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, r32f) uniform restrict imageCube height_img;
layout(set = 0, binding = 1, r32f) uniform restrict imageCube water_img;
layout(set = 0, binding = 2, rg32f) uniform restrict imageCube lava_img;
layout(set = 0, binding = 3, rg32f) uniform restrict imageCube lava_tmp;
layout(set = 0, binding = 4, rgba32f) uniform restrict imageCube lava_flux;
layout(set = 0, binding = 5, rgba32ui) uniform restrict readonly uimageCube nb_img;
layout(set = 0, binding = 6, rgba8) uniform restrict imageCube surface2_img; // basalt, wet, heat, lava
layout(set = 0, binding = 7, std430) restrict buffer Events {
	uint events[];  // world reactions (sim_common.glslinc): lava meeting water reports steam
};

layout(push_constant, std430) uniform Params {
	float pass_id;
	float size;
	float dt;
	float cell;
	float cooling;     // temperature lost per second in air
	float quench;      // extra cooling factor in water and under the sea
	float fluidity;    // flow scale at full heat
	float solid_temp;  // below this temperature lava sets into rock
} p;

#define SIM_EVENTS
#include "sim_common.glslinc"
#include "sim_window.glslinc"

const float G = 9.81;

void main() {
	ivec3 id = sim_id();
	int n = int(p.size);
	if (id.x >= n || id.y >= n) return;
	int pass_id = int(p.pass_id + 0.5);
	vec2 lv = imageLoad(lava_img, id).rg;

	if (pass_id == 0) {
		float h = imageLoad(height_img, id).r;
		uvec4 nbs = imageLoad(nb_img, id);
		vec4 f = imageLoad(lava_flux, id);
		if (lv.x <= 1e-4) {
			imageStore(lava_flux, id, vec4(0.0));
			return;
		}
		// Thick, slow and stiffening as it cools.
		float flow = p.fluidity * smoothstep(p.solid_temp, 0.75, lv.y);
		float surf = h + lv.x;
		vec4 nf;
		for (int k = 0; k < 4; k++) {
			ivec3 nb = nb_texel(nbs[k]);
			float dh = surf - (imageLoad(height_img, nb).r + imageLoad(lava_img, nb).r);
			nf[k] = max(0.0, comp4(f, k) * 0.6 + p.dt * G * flow * dh / p.cell);
		}
		float total = nf.x + nf.y + nf.z + nf.w;
		float k = total > 0.0 ? min(1.0, lv.x * p.cell * p.cell / (total * p.dt)) : 0.0;
		imageStore(lava_flux, id, nf * k);
		return;
	}

	if (pass_id == 1) {
		uvec4 nbs = imageLoad(nb_img, id);
		vec4 out_f = imageLoad(lava_flux, id);
		float vin = 0.0;
		float heat_in = 0.0;
		for (int k = 0; k < 4; k++) {
			uint v = nbs[k];
			ivec3 nb = nb_texel(v);
			float q = comp4(imageLoad(lava_flux, nb), nb_back(v)) * p.dt;
			vin += q;
			heat_in += q * imageLoad(lava_img, nb).g;
		}
		float vout = (out_f.x + out_f.y + out_f.z + out_f.w) * p.dt;
		float area = p.cell * p.cell;
		float keep = max(lv.x * area - vout, 0.0);
		float vol = keep + vin;
		float depth = vol / area;
		float temp = vol > 1e-6 ? (keep * lv.y + heat_in) / vol : 0.0;
		float h = imageLoad(height_img, id).r;
		float w = imageLoad(water_img, id).r;
		float wet = clamp(w / 0.05, 0.0, 1.0) + (h < 0.0 ? 1.0 : 0.0);
		// Thin sheets lose heat faster than deep flows.
		temp -= p.dt * p.cooling * (1.0 + p.quench * wet) * (1.0 + 0.6 / (depth + 0.3));
		// Steam where hot lava meets water or the sea (M7: WorldReactions shows the plumes).
		if (wet > 0.05 && temp > 0.2 && depth > 0.005) report_event(id, n, EV_STEAM, min(wet, 1.0) * smoothstep(0.2, 0.8, temp));
		imageStore(lava_tmp, id, vec4(depth, max(temp, 0.0), 0.0, 0.0));
		return;
	}

	if (pass_id == 2) {
		vec2 t = imageLoad(lava_tmp, id).rg;
		vec4 s2 = imageLoad(surface2_img, id);
		if (t.x > 0.0 && (t.y < p.solid_temp || t.x < 0.01)) {
			// Set into rock: new ground, marked as fresh basalt.
			float h = imageLoad(height_img, id).r;
			imageStore(height_img, id, vec4(h + t.x));
			s2.r = 1.0;
			imageStore(surface2_img, id, s2);
			t = vec2(0.0);
		}
		if (t.x > 0.0 && t.y > 0.3) {
			// Hot lava boils off the water sitting on it.
			float w = imageLoad(water_img, id).r;
			if (w > 0.0) imageStore(water_img, id, vec4(w * (1.0 - min(p.dt * 2.0, 1.0))));
			if (w > 0.01) report_event(id, n, EV_STEAM, smoothstep(0.01, 0.1, w) * t.y);
		}
		imageStore(lava_img, id, vec4(t, 0.0, 0.0));
		return;
	}
}
