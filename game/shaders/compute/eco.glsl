#[compute]
#version 450
// The living surface (Milestone 7: soil water, ground water, marsh, roots and fire).
//
// Water on the ground soaks into the soil (moisture) as fast as the soil can drink, wet soil drains on into
// the ground water, the ground water keeps the soil above it damp and wells up in marshes, and the sun dries
// soil and evaporates open water. Flowing water scours ash; living, damp ground works ash into soil; dead,
// dry land slowly gathers drifting ash again. Life grows on damp ground and creeps outward from its living
// neighbours, wilts when dry, buried or drowned. Dry growth catches fire from lava and burning neighbours
// and burns out, leaving fertile scars. Lava burns everything. Rates come from SpellPhysics.SIM (push
// constants, per simulated second; one step is STEP_DT seconds).
//   0 init     eco and cover from the generated surface (once, after world generation)
//   1 update   terms that read neighbours: eco -> eco_tmp, cover -> cover_tmp
//   2 publish  local exchanges between water, soil and ground water; write eco, water, cover and the
//              published rgba8 surface, surface2 and cover
//   3 migrate  a Milestone 6 save: eco.a held crystals (fire now), and there was no cover yet
//
// eco (float): ash, life, moisture (soil water, 0..1 of SOIL m), fire (burning, 0..1)
// cover (float state; published as rgba8 cover): marsh, roots, fertile (burn scars), ground water (0..1 of
// GW m). The published cover's alpha is the soil's dampness for renderers instead (ground water stays here).

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, rgba32f) uniform restrict imageCube eco_img;
layout(set = 0, binding = 1, rgba32f) uniform restrict imageCube eco_tmp;
layout(set = 0, binding = 2, r32f) uniform restrict imageCube water_img;
layout(set = 0, binding = 3, rgba32f) uniform restrict readonly imageCube vel_img;
layout(set = 0, binding = 4, rg32f) uniform restrict readonly imageCube lava_img;
layout(set = 0, binding = 5, rgba8) uniform restrict imageCube surface_img;   // ash, life, moisture, crystals
layout(set = 0, binding = 6, rgba8) uniform restrict imageCube surface2_img;  // basalt, wet, heat, lava
layout(set = 0, binding = 7, rgba32ui) uniform restrict readonly uimageCube nb_img;
layout(set = 0, binding = 8, rgba32f) uniform restrict imageCube cover_f;
layout(set = 0, binding = 9, rgba32f) uniform restrict imageCube cover_tmp;
layout(set = 0, binding = 10, rgba8) uniform restrict writeonly imageCube cover_img;  // marsh, roots, fertile, damp
layout(set = 0, binding = 11, r32f) uniform restrict readonly imageCube height_img;
layout(set = 0, binding = 12, std430) restrict buffer Events {
	uint events[];  // world reactions (see sim_common.glslinc): steam cells, then fire cells
};

layout(push_constant, std430) uniform Params {
	float pass_id;
	float size;
	float dt;
	float step;
	vec4 sun;          // xyz = direction to the sun, w = 1 when known (else everything gets half sun)
	float growth;      // life growth per second on ideal ground
	float wilt;        // life lost per second under full stress
	float scour;       // ash removed per (m/s of flow) per second under running water
	float dry;         // soil moisture lost per second in full sun (bare, dead ground)
	float infil;       // m/s of water dry soil drinks
	float soil;        // m of water that saturates the soil (moisture 0 -> 1)
	float perc;        // m/s wet soil drains into the ground water (at saturation)
	float gw;          // m of water that fills the ground water (0 -> 1)
	float capil;       // soil moisture per second the ground water lifts toward 0.8 * ground water
	float evap;        // m/s open water evaporates in full sun
	float drift;       // ash per second drifting onto dead, dry land
	float marsh_rate;  // marsh spread per second along saturated ground
	float fire_rate;   // chance per second that dry growth next to fire catches
	float gw_flow;     // ground water exchange with neighbours per second
	float pad0;
	float pad1;
} p;

#define SIM_EVENTS
#include "common.glslinc"
#define SIM_MARSH
#include "sim_common.glslinc"
#include "sim_window.glslinc"

float eco_hash(vec3 q) {
	q = fract(q * 0.1031);
	q += dot(q, q.zyx + 31.32);
	return fract((q.x + q.y) * q.z);
}

// How much sun reaches a point (0.15 at night, 1 at noon); 0.6 everywhere when the sun is unknown.
float sun_at(vec3 d) {
	if (p.sun.w < 0.5) return 0.6;
	return mix(0.15, 1.0, smoothstep(-0.05, 0.5, dot(d, p.sun.xyz)));
}

void main() {
	ivec3 id = sim_id();
	int n = int(p.size);
	if (id.x >= n || id.y >= n) return;
	int pass_id = int(p.pass_id + 0.5);
	float h = imageLoad(height_img, id).r;

	if (pass_id == 0 || pass_id == 3) {
		vec4 s = imageLoad(surface_img, id);
		vec4 e = imageLoad(eco_img, id);
		if (pass_id == 0) {
			e = vec4(s.rgb, 0.0);
			imageStore(surface2_img, id, vec4(0.0));
		} else {
			e.a = 0.0;
		}
		imageStore(eco_img, id, e);
		// The ground water starts where the world was generated damp: the oases, old watercourses, the coast.
		float gw = h < 0.3 ? 1.0 : clamp(s.b * 1.15, 0.0, 1.0);
		imageStore(cover_f, id, vec4(0.0, 0.0, 0.0, gw));
		imageStore(cover_img, id, vec4(0.0, 0.0, 0.0, smoothstep(0.45, 0.9, e.b)));
		return;
	}

	if (pass_id == 1) {
		vec4 e = imageLoad(eco_img, id);
		vec4 cv = imageLoad(cover_f, id);
		float w = imageLoad(water_img, id).r;
		vec3 vel = imageLoad(vel_img, id).xyz;
		vec2 lava = imageLoad(lava_img, id).rg;
		uvec4 nbs = imageLoad(nb_img, id);
		float nb_life = 0.0;
		float nb_moist = 0.0;
		float nb_fire = 0.0;
		float nb_marsh = 0.0;
		float nb_gw = 0.0;
		float nb_lava = 0.0;
		float nb_ash = 0.0;
		float hmin = h;
		float hmax = h;
		for (int k = 0; k < 4; k++) {
			ivec3 t = nb_texel(nbs[k]);
			vec4 en = imageLoad(eco_img, t);
			float hn = imageLoad(height_img, t).r;
			hmin = min(hmin, hn);
			hmax = max(hmax, hn);
			nb_ash += en.r * 0.25;
			vec4 cn = imageLoad(cover_f, t);
			vec2 ln = imageLoad(lava_img, t).rg;
			nb_life = max(nb_life, en.g);
			nb_moist += en.b * 0.25;
			nb_fire = max(nb_fire, en.a);
			nb_marsh = max(nb_marsh, cn.r);
			nb_gw += cn.a * 0.25;
			nb_lava = max(nb_lava, ln.x > 0.005 ? ln.y : 0.0);
		}
		float wet = clamp(w / 0.04, 0.0, 1.0);
		float speed = length(vel);
		vec3 d = normalize(cube_dir(id.z, (vec2(id.xy) + 0.5) / p.size));
		float land = step(0.3, h);

		// Ash: running water carries it off, standing water slowly turns it to mud, living damp ground
		// works it into soil; on dead land far from life it slowly drifts back (not under water, marsh or roots).
		e.r -= p.dt * (p.scour * speed * wet + 0.004 * wet + 0.0015 * e.g * smoothstep(0.25, 0.6, e.b));
		// Drifting ash settles on gentle ground: in from ashier surroundings (a cleared patch fills from its
		// edges) and as a light dusting everywhere (toward 0.7, never full ash again).
		float flat_k = 1.0 - smoothstep(0.6, 1.4, (hmax - hmin) / 2.45);
		float dead = (1.0 - smoothstep(0.01, 0.08, max(e.g, nb_life))) * (1.0 - wet) * (1.0 - cv.r) * (1.0 - cv.g)
			* land * flat_k;
		e.r += p.dt * dead * (p.drift * max(0.7 - e.r, 0.0) + 100.0 * p.drift * max(nb_ash - e.r, 0.0));

		// Moisture wicks sideways into drier ground (banks of rivers and lakes); the rest is local (pass 2).
		e.b += p.dt * (nb_moist - e.b) * 0.06;

		// Life: grows on damp ground (soil moisture above about 0.4: a seed on dry ash withers) from a seed, from
		// living neighbours or from marsh. A living neighbour seeds only a little (0.08), so a front creeps out
		// about 4-8 m a game minute over damp ground and stops where it is dry. Traces of life (under about 0.05)
		// don't spread by themselves, and bare ground only sprouts by itself over full ground water (spring banks,
		// lake shores), within a few minutes; a passing rain alone doesn't green dead ash. Ash slows growth unless
		// the soil is wet; deep water drowns it (marsh plants stand in the shallows).
		float ash_block = smoothstep(0.35, 0.85, e.r) * (1.0 - 0.6 * smoothstep(0.3, 0.7, e.b));
		float drown = smoothstep(0.8 + 0.6 * cv.r, 2.5, w);
		float suit = smoothstep(0.38, 0.62, e.b) * (1.0 - ash_block) * (1.0 - drown);
		float source = max(e.g * smoothstep(0.02, 0.08, e.g), nb_life * smoothstep(0.02, 0.08, nb_life) * 0.08)
			+ 0.002 * smoothstep(0.75, 0.95, cv.a) * smoothstep(0.6, 0.9, e.b) * (1.0 - e.r) + 0.3 * cv.r;
		e.g += p.dt * p.growth * (1.0 + 1.5 * cv.r) * suit * source * (1.0 - e.g);
		float stress = smoothstep(0.36, 0.14, e.b) * (1.0 - 0.5 * cv.g) + 0.6 * smoothstep(0.6, 0.95, e.r)
			+ smoothstep(1.5, 4.0, w) * (1.0 - 0.5 * cv.r);
		e.g -= p.dt * p.wilt * stress * e.g;

		// Fire: dry growth catches from hot lava or a burning neighbour, burns its fuel away and goes out.
		// Wet ground, marsh and water stop it.
		float dryness = smoothstep(0.38, 0.18, e.b) * (1.0 - cv.r) * (1.0 - wet) * land;
		if (e.a < 0.05 && e.g > 0.12 && dryness > 0.0) {
			float spark = max(smoothstep(0.3, 0.6, nb_lava), smoothstep(0.35, 0.7, nb_fire));
			float chance = p.dt * p.fire_rate * spark * dryness * smoothstep(0.12, 0.5, e.g);
			if (eco_hash(vec3(vec2(id.xy) + 0.37, float(id.z) * 17.0 + p.step * 0.618)) < chance) e.a = 1.0;
		}
		if (e.a > 0.0) {
			e.g -= p.dt * 0.3 * e.g;                      // the fuel burns
			e.b -= p.dt * 0.01;                           // and dries the ground
			e.a -= p.dt * (0.06 + 0.6 * (1.0 - smoothstep(0.02, 0.12, e.g)) + 2.0 * wet);
			cv.b = max(cv.b, 0.8 * smoothstep(0.0, 0.4, e.a)); // a fertile burn scar
			cv.g -= p.dt * 0.03 * cv.g;                   // roots smoulder
		}
		// Burn scars fade as life covers them again.
		cv.b -= p.dt * 0.004 * e.g * cv.b;

		// Lava burns everything to nothing.
		if (lava.x > 0.005) {
			e = vec4(0.0);
			cv.rgb = vec3(0.0);
		}

		// Marsh spreads a little along saturated ground next to it, and dries out away from water.
		cv.r += p.dt * p.marsh_rate * nb_marsh * smoothstep(0.78, 0.95, e.b) * (1.0 - smoothstep(0.5, 1.2, w)) * land;
		cv.r -= p.dt * 0.003 * smoothstep(0.6, 0.35, e.b) * cv.r;
		// Roots grow slowly under dense life (to half strength; Rootbind gives full), and die without it.
		cv.g += p.dt * 0.0006 * smoothstep(0.6, 0.95, e.g) * max(0.5 - cv.g, 0.0);
		cv.g -= p.dt * 0.0008 * (1.0 - smoothstep(0.0, 0.15, e.g)) * smoothstep(0.25, 0.1, e.b) * cv.g;

		// Ground water flows slowly beneath the land and drains away deep; by the coast it sits at sea level.
		cv.a += p.dt * (p.gw_flow * (nb_gw - cv.a) - 2e-6 * cv.a);
		cv.a = max(cv.a, 1.0 - smoothstep(0.3, 3.0, h));
		// A marsh is spring-fed: its ground water stays near full (it feeds the pools, pass 2).
		cv.a = max(cv.a, 0.92 * smoothstep(0.2, 0.7, cv.r));
		if (h < 0.0) {
			e = vec4(e.r * 0.5, 0.0, 1.0, 0.0);
			cv = vec4(0.0, 0.0, 0.0, 1.0);
		}
		imageStore(eco_tmp, id, clamp(e, 0.0, 1.0));
		imageStore(cover_tmp, id, clamp(cv, 0.0, 1.0));
		return;
	}

	if (pass_id == 2) {
		vec4 e = imageLoad(eco_tmp, id);
		vec4 cv = imageLoad(cover_tmp, id);
		float w = imageLoad(water_img, id).r;
		vec2 lava = imageLoad(lava_img, id).rg;
		vec4 s2 = imageLoad(surface2_img, id);
		vec3 d = normalize(cube_dir(id.z, (vec2(id.xy) + 0.5) / p.size));
		if (h >= 0.0) {
			float sun = sun_at(d);
			// Infiltration: dry soil drinks fast, saturated soil hardly at all; an ash crust slows it a little.
			float drink = min(w, p.dt * p.infil * (1.0 - e.b) * (1.0 - 0.3 * e.r));
			w -= drink;
			e.b += drink / p.soil;
			// Percolation: wet soil drains on into the ground water; standing water seeps through it slowly.
			float room = 1.0 - cv.a;
			float perc = min(p.dt * p.perc * smoothstep(0.55, 1.0, e.b) * room, max(e.b - 0.55, 0.0) * p.soil);
			e.b -= perc / p.soil;
			float seep = min(w, p.dt * p.perc * room * smoothstep(0.9, 1.0, e.b));
			w -= seep;
			cv.a += (perc + seep) / p.gw;
			// Capillary rise: the ground water keeps the soil above it damp.
			float rise = min(p.dt * p.capil * max(0.8 * cv.a - e.b, 0.0), cv.a * p.gw / p.soil);
			e.b += rise;
			cv.a -= rise * p.soil / p.gw;
			// Marshes sit on full ground water: it wells up into the hollows between the tussocks as shallow
			// pools (up to about 12 cm, where the Wetland brush settled the ground), never above them, so a marsh
			// holds its water instead of feeding a stream.
			float pool = 0.12 * smoothstep(0.3, 0.8, cv.r) * marsh_hollow(d);
			float well = min(min(max(pool - w, 0.0), p.dt * 2e-4 * cv.r * smoothstep(0.5, 0.9, cv.a)), cv.a * p.gw);
			w += well;
			cv.a -= well / p.gw;
			// The sun dries soil and evaporates open water, faster in heat (fresh lava, fire); life shades the
			// soil, roots and marsh hold their water.
			float heat = max(s2.b, e.a);
			float evap = p.dt * p.evap * (0.3 + 0.7 * sun) * (1.0 + 3.0 * heat);
			w = max(w - evap, 0.0);
			float wet = clamp(w / 0.01, 0.0, 1.0);
			e.b -= p.dt * p.dry * (0.25 + 0.75 * sun) * (1.0 + 4.0 * heat) * (1.0 - 0.7 * e.g) * (1.0 - 0.5 * cv.g)
				* (1.0 - 0.8 * cv.r) * (1.0 - wet);
			e = clamp(e, 0.0, 1.0);
			cv = clamp(cv, 0.0, 1.0);
		}
		imageStore(eco_img, id, e);
		imageStore(cover_f, id, cv);
		imageStore(water_img, id, vec4(w));

		// Crystals live only in the published surface: they dissolve in water (dithered, 8-bit steps) and never
		// outlast the ash they grow from.
		float crystal = imageLoad(surface_img, id).a;
		float wet = clamp(w / 0.04, 0.0, 1.0);
		float melt = p.dt * 0.02 * wet * 255.0;
		float r = eco_hash(vec3(vec2(id.xy) + 0.71, float(id.z) * 5.0 + p.step * 0.371));
		crystal = max(crystal - (floor(melt) + step(r, fract(melt))) / 255.0, 0.0);
		imageStore(surface_img, id, vec4(e.rgb, min(crystal, e.r)));
		imageStore(cover_img, id, vec4(cv.rgb, smoothstep(0.45, 0.9, e.b) * step(0.0, h)));

		// Basalt weathers slowly as life takes hold on it; wetness eases toward the standing water; heat lingers
		// after lava and fire.
		s2.r = max(s2.r - p.dt * 0.002 * e.g, 0.0);
		s2.g = mix(s2.g, clamp(w / 0.05, 0.0, 1.0), min(p.dt * 0.8, 1.0));
		float fire_heat = 0.45 * smoothstep(0.0, 0.5, e.a);
		s2.b = lava.x > 0.005 ? lava.y : max(max(s2.b - p.dt * 0.05, 0.0), fire_heat);
		s2.a = clamp(lava.x / 0.6, 0.0, 1.0);
		imageStore(surface2_img, id, s2);

		// World reactions: where it burns (WorldReactions spawns smoke and flames from these).
		if (e.a > 0.3) report_event(id, n, EV_FIRE, e.a);
		// ...and where a stream races down a fall or lands at its foot (spray).
		if (w > 0.008 && h > 0.3) {
			vec4 fv = imageLoad(vel_img, id);
			float fsp = length(fv.xyz);
			if (fsp > 1.15) report_event(id, n, EV_SPRAY, smoothstep(1.15, 3.0, fsp) * smoothstep(0.008, 0.05, w));
		}
		return;
	}
}
