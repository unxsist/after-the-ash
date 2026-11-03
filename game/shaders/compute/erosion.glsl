#[compute]
#version 450
// Hydraulic erosion on the cube-sphere ("virtual pipes", after Mei, Decaudin & Hu 2007).
// One shader, several passes selected by `p.pass`:
//   0 neighbors  build the neighbour table (once): each texel's 4 neighbours, across cube faces too
//   1 rain       add water (and drain it into the sea)
//   2 flux       outflow through 4 virtual pipes from water-surface height differences
//   3 water      update water depth from in/outflow, derive velocity and slope
//   4 erode      dissolve or deposit sediment depending on transport capacity, evaporate
//   5 advect     carry sediment along the velocity field (semi-Lagrangian, via the cube sampler)
//   6 thermal    let over-steep slopes slump (keeps peaks from turning into needles): new heights into
//                slump_img (race-free, M7); with slump_wet only where water runs (wet banks give way)
//   7 settle     height <- slump_img
// Live (M7): marsh (cover.r) holds water back, roots (cover.g) bind the soil, and `flow` becomes a running
// average of the discharge (m^2/s, for waterfalls and foam) instead of a total. At generation the cover is
// empty and flow_decay 0, so the pre-erosion is unchanged.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, r32f) uniform restrict imageCube height_img;
layout(set = 0, binding = 1, r32f) uniform restrict imageCube water_img;
layout(set = 0, binding = 2, r32f) uniform restrict imageCube sediment_img;
layout(set = 0, binding = 3) uniform samplerCube sediment_prev;
layout(set = 0, binding = 4, rgba32f) uniform restrict imageCube flux_img;
layout(set = 0, binding = 5, rgba32f) uniform restrict imageCube vel_img;   // xyz velocity (m/s), w = sin(slope)
layout(set = 0, binding = 6, rgba32ui) uniform restrict uimageCube nb_img;
layout(set = 0, binding = 7, r32f) uniform restrict imageCube flow_img;     // accumulated discharge
layout(set = 0, binding = 8, rgba8) uniform restrict readonly imageCube cover_img; // marsh, roots, fertile, damp
layout(set = 0, binding = 9, r32f) uniform restrict imageCube slump_img;          // thermal scratch

layout(push_constant, std430) uniform Params {
	float pass_id;
	float size;
	float dt;
	float rain;
	float capacity;    // Kc
	float dissolve;    // Ks
	float deposit;     // Kd
	float evaporate;   // Ke
	float cell;        // texel size in meters
	float radius;
	float talus;       // max stable height difference per cell for thermal erosion
	float rain_seed;
	float flow_decay;  // 0: flow accumulates (generation); > 0: running average rate per second (live)
	float marsh_hold;  // share of the outflow marsh holds back
	float root_bind;   // share of the dissolving roots prevent
	float slump_wet;   // 1: thermal slumping only on wet ground (banks), weighted by the water; 0: everywhere
	float live;        // 1 (M7, WorldSim): friction-limited erosion that never digs pits; 0 at generation
	float pad0;
	float pad1;
	float pad2;
} p;

#include "common.glslinc"
#include "sim_window.glslinc"

const float G = 9.81;

vec3 face_st(vec3 d, out int face) {
	vec3 a = abs(d);
	float sc, tc, ma;
	if (a.x >= a.y && a.x >= a.z) {
		ma = a.x;
		if (d.x > 0.0) { face = 0; sc = -d.z; tc = -d.y; } else { face = 1; sc = d.z; tc = -d.y; }
	} else if (a.y >= a.z) {
		ma = a.y;
		if (d.y > 0.0) { face = 2; sc = d.x; tc = d.z; } else { face = 3; sc = d.x; tc = -d.z; }
	} else {
		ma = a.z;
		if (d.z > 0.0) { face = 4; sc = d.x; tc = -d.y; } else { face = 5; sc = -d.x; tc = -d.y; }
	}
	return vec3(0.5 * (sc / ma + 1.0), 0.5 * (tc / ma + 1.0), 0.0);
}

ivec3 texel_of(vec3 d) {
	int face;
	vec3 st = face_st(d, face);
	int n = int(p.size);
	return ivec3(clamp(ivec2(st.xy * p.size), ivec2(0), ivec2(n - 1)), face);
}

const ivec2 OFFS[4] = ivec2[4](ivec2(1, 0), ivec2(-1, 0), ivec2(0, 1), ivec2(0, -1));

ivec3 raw_neighbor(ivec3 id, int k) {
	vec2 st = (vec2(id.xy) + 0.5 + vec2(OFFS[k])) / p.size;
	return texel_of(cube_dir(id.z, st));
}

uint pack_nb(ivec3 t, int j) {
	return uint(t.z) | (uint(t.x) << 3) | (uint(t.y) << 14) | (uint(j) << 25);
}
ivec3 nb_texel(uint v) {
	return ivec3(int((v >> 3) & 2047u), int((v >> 14) & 2047u), int(v & 7u));
}
int nb_back(uint v) {
	return int((v >> 25) & 3u);
}

vec3 dir_of(ivec3 id) {
	return normalize(cube_dir(id.z, (vec2(id.xy) + 0.5) / p.size));
}

float comp(vec4 v, int k) {
	return k == 0 ? v.x : (k == 1 ? v.y : (k == 2 ? v.z : v.w));
}

void main() {
	ivec3 id = sim_id();
	int n = int(p.size);
	if (id.x >= n || id.y >= n) return;
	int pass_id = int(p.pass_id + 0.5);

	if (pass_id == 0) {
		uvec4 packed;
		for (int k = 0; k < 4; k++) {
			ivec3 nb = raw_neighbor(id, k);
			// Which of the neighbour's pipes points back at us?
			int back = 0;
			float best = 1e9;
			vec3 me = dir_of(id);
			for (int j = 0; j < 4; j++) {
				ivec3 bb = raw_neighbor(nb, j);
				float dd = (bb == id) ? -1.0 : distance(dir_of(bb), me);
				if (dd < best) { best = dd; back = j; }
			}
			packed[k] = pack_nb(nb, back);
		}
		imageStore(nb_img, id, packed);
		return;
	}

	float h = imageLoad(height_img, id).r;
	float w = imageLoad(water_img, id).r;

	if (pass_id == 1) {
		// Uneven rain: storm cells move with the seed so valleys don't all fill alike.
		vec3 d = dir_of(id);
		float cells = smoothstep(-0.2, 0.6, snoise(d * 3.0 + vec3(p.rain_seed * 1.7, p.rain_seed * 0.3, p.rain_seed)));
		w += p.rain * p.dt * (0.3 + 1.4 * cells);
		if (h < 0.0) w = 0.0; // the sea swallows the runoff
		imageStore(water_img, id, vec4(w));
		return;
	}

	uvec4 nbs = imageLoad(nb_img, id);

	if (pass_id == 2) {
		vec4 f = imageLoad(flux_img, id);
		float surf = h + w;
		vec4 nf;
		for (int k = 0; k < 4; k++) {
			ivec3 nb = nb_texel(nbs[k]);
			float wn = imageLoad(water_img, nb).r;
			float dh = surf - (imageLoad(height_img, nb).r + wn);
			if (p.live > 0.5) {
				// Live (M7): the pipe is as deep as the water in it (the classic model's fixed 1 m^2 pipe throws
				// a film of rain a cell per step), with Manning friction (n = 0.035), so a sheet of runoff creeps,
				// soaks in and gathers, while streams run and water on steep slopes races (waterfalls).
				float depth = clamp(max(w, 0.5 * (w + wn)), 1e-4, 2.0);
				float v = comp(f, k) / (p.cell * depth);
				v = (v * 0.995 + p.dt * G * dh / p.cell) / (1.0 + p.dt * G * 0.0012 * v / pow(depth, 1.3333));
				nf[k] = clamp(v, 0.0, 12.0) * p.cell * depth;
			} else {
				nf[k] = max(0.0, comp(f, k) * 0.995 + p.dt * G * dh / p.cell);
			}
		}
		nf *= 1.0 - p.marsh_hold * imageLoad(cover_img, id).r;
		float total = nf.x + nf.y + nf.z + nf.w;
		float k = total > 0.0 ? min(1.0, w * p.cell * p.cell / (total * p.dt)) : 0.0;
		imageStore(flux_img, id, nf * k);
		return;
	}

	if (pass_id == 3) {
		vec4 out_f = imageLoad(flux_img, id);
		vec4 in_f;
		for (int k = 0; k < 4; k++) {
			uint v = nbs[k];
			in_f[k] = comp(imageLoad(flux_img, nb_texel(v)), nb_back(v));
		}
		float dv = p.dt * ((in_f.x + in_f.y + in_f.z + in_f.w) - (out_f.x + out_f.y + out_f.z + out_f.w));
		float w2 = max(w + dv / (p.cell * p.cell), 0.0);
		float avg = max(0.5 * (w + w2), 1e-3);
		float flow_s = 0.5 * ((out_f.x - in_f.x) + (in_f.y - out_f.y));
		float flow_t = 0.5 * ((out_f.z - in_f.z) + (in_f.w - out_f.w));
		vec3 d = dir_of(id);
		vec2 st = (vec2(id.xy) + 0.5) / p.size;
		float e = 0.5 / p.size;
		vec3 ts = normalize(cube_dir(id.z, st + vec2(e, 0.0)) - cube_dir(id.z, st - vec2(e, 0.0)));
		vec3 tt = normalize(cube_dir(id.z, st + vec2(0.0, e)) - cube_dir(id.z, st - vec2(0.0, e)));
		vec3 vel = (ts * flow_s + tt * flow_t) / (p.cell * avg);
		vel -= d * dot(vel, d);
		// Slope from the neighbours' ground heights.
		float hx = imageLoad(height_img, nb_texel(nbs[0])).r - imageLoad(height_img, nb_texel(nbs[1])).r;
		float hy = imageLoad(height_img, nb_texel(nbs[2])).r - imageLoad(height_img, nb_texel(nbs[3])).r;
		float grad = length(vec2(hx, hy)) / (2.0 * p.cell);
		float sin_slope = grad / sqrt(1.0 + grad * grad);
		imageStore(water_img, id, vec4(w2));
		imageStore(vel_img, id, vec4(vel, sin_slope));
		return;
	}

	if (pass_id == 4) {
		vec4 v = imageLoad(vel_img, id);
		float s = imageLoad(sediment_img, id).r;
		float speed = length(v.xyz);
		float erode_speed = speed;
		float floor_room = 1e9;
		float slope = v.w;
		if (p.live > 0.5) {
			// Live: the water's own slope drives it (over a pool or a spring's basin the surface is flat, so they
			// silt up instead of digging craters; over a thin run it is the ground's slope), a sheet of water a
			// few mm deep has friction (Manning, n ~ 0.03), so thin runoff after rain barely erodes while streams
			// do; and no texel is dug below its lowest neighbour, so channels deepen from downstream, not as pits.
			float lowest = h;
			vec4 sn;
			for (int k = 0; k < 4; k++) {
				ivec3 t = nb_texel(nbs[k]);
				float hn = imageLoad(height_img, t).r;
				lowest = min(lowest, hn);
				sn[k] = hn + imageLoad(water_img, t).r;
			}
			float sg = length(vec2(sn.x - sn.y, sn.z - sn.w)) / (2.0 * p.cell);
			slope = min(v.w, sg / sqrt(1.0 + sg * sg));
			erode_speed = min(speed, 33.0 * pow(max(w, 0.0), 0.6667) * sqrt(max(slope, 0.01)));
			floor_room = max(h - lowest, 0.0) * 0.3;
		}
		float cap = p.capacity * max(slope, 0.03) * erode_speed * clamp(w, 0.0, 1.0);
		if (cap > s) {
			float bind = 1.0 - p.root_bind * imageLoad(cover_img, id).g;
			float amt = min(min(p.dissolve * bind * (cap - s) * p.dt, 0.05), floor_room);
			h -= amt;
			s += amt;
		} else {
			float amt = p.deposit * (s - cap) * p.dt;
			h += amt;
			s -= amt;
		}
		if (h < 0.0 && w <= 0.0) {
			// Sediment reaching the sea settles out.
			h += s;
			s = 0.0;
		}
		w *= 1.0 - p.evaporate * p.dt;
		float flow = imageLoad(flow_img, id).r;
		if (p.flow_decay > 0.0) flow = mix(flow, speed * w, min(p.flow_decay * p.dt, 1.0));
		else flow += speed * w * p.dt;
		imageStore(height_img, id, vec4(h));
		imageStore(sediment_img, id, vec4(s));
		imageStore(water_img, id, vec4(w));
		imageStore(flow_img, id, vec4(flow));
		return;
	}

	if (pass_id == 5) {
		vec3 d = dir_of(id);
		vec3 vel = imageLoad(vel_img, id).xyz;
		vec3 back = normalize(d - vel * p.dt / p.radius);
		imageStore(sediment_img, id, vec4(textureLod(sediment_prev, back, 0.0).r));
		return;
	}

	if (pass_id == 6) {
		// Each texel gives away a share of its excess over steeper-than-talus neighbours and takes
		// back from steeper higher neighbours. Every pair uses the same factor (wetness, roots), so
		// material is conserved; reading old heights and writing the scratch keeps it free of races.
		// Banks of streams and pools give way, not hillsides under a film of rain.
		float wet = smoothstep(0.02, 0.1, w);
		float roots = imageLoad(cover_img, id).g;
		float delta = 0.0;
		for (int k = 0; k < 4; k++) {
			ivec3 t = nb_texel(nbs[k]);
			float hn = imageLoad(height_img, t).r;
			float pair = 1.0;
			float tal = p.talus;
			if (p.slump_wet > 0.5) {
				pair = max(wet, smoothstep(0.02, 0.1, imageLoad(water_img, t).r));
				// Roots hold a bank: it stands much steeper (about 65 degrees when fully rooted) and gives way slowly.
				float rk = max(roots, imageLoad(cover_img, t).g);
				pair *= 1.0 - 0.6 * rk;
				tal *= 1.0 + 2.5 * rk;
			}
			float diff = h - hn;
			if (diff > tal) delta -= (diff - tal) * 0.12 * pair;
			else if (-diff > tal) delta += (-diff - tal) * 0.12 * pair;
		}
		imageStore(slump_img, id, vec4(h + delta));
		return;
	}

	if (pass_id == 7) {
		imageStore(height_img, id, vec4(imageLoad(slump_img, id).r));
		return;
	}
}
