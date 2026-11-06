// Rivers, lakes and puddles from the live simulation, drawn on the terrain chunks (Terrain.gd gives
// each chunk a second instance with this material). Where there is no water the surface hides just
// below the ground, so shorelines form where it meets the terrain. Ripples are flow-mapped along the
// simulated velocity; fast water foams and carries silt.
// Milestone 7 (ground): waterfalls (white water streaked down steep runs), rain rings, clear still puddles,
// sky and screen-space reflections (high and ultra), and a cost tier per quality preset. Since the dynamics
// part's Manning friction, thin rain films creep (0.1-0.3 m/s) and a sheet over a cliff races
// (3-6 m/s): falls key on the sim's slope and speed, rapids and edge foam on the discharge (flow_map), so
// runoff films after a soaking rain stay clear.
shader_type spatial;
render_mode cull_back, depth_draw_always, specular_schlick_ggx;

#include "res://shaders/include/planet_light.gdshaderinc"
#include "res://shaders/terrain/terrain_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform samplerCube height_map : filter_linear, repeat_disable;
uniform samplerCube water_map : filter_linear, repeat_disable;
uniform samplerCube velocity_map : filter_linear, repeat_disable;   // xyz velocity (m/s), w = sin(ground slope)
// M7: WorldSim.flow_texture, the discharge |v| x depth (m^2/s) averaged over ~3 s: above ~0.05 a real stream.
uniform samplerCube flow_map : filter_linear, repeat_disable;
uniform bool has_flow = false;
uniform samplerCube lava_map : filter_linear, repeat_disable;
uniform sampler2D ripple_a : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D ripple_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D foam_noise : filter_linear_mipmap, repeat_enable;
uniform float texel_angle = 0.003068;
uniform bool debug_view = false;
// M7: GameSettings.quality (Terrain.gd sets it). Low: one ripple layer, no lace or streaks. Medium: flow
// ripples, lace foam. High: + waterfall streaks, 10-step screen-space reflections. Ultra: 16 steps.
// Texture lookups per wet pixel (dry triangles discard before any): water 1 + visible water 5 + velocity 1
// + flow 1 + surface normal 8 + depth 1 + scene 1 + foam 3, plus ripples (low 2, medium and up 3), falls
// (low 0, medium and up 6 on falls) and rain rings (noise, none): low 23, medium 24 (30 on falls), high the
// same + SSR within 220 m (10 steps: up to 10 depth + 4 refine + 1 colour), ultra + SSR (16 steps: up to 21).
uniform int quality = 2;

uniform vec3 clear_color : source_color = vec3(0.1, 0.36, 0.42);
uniform vec3 stream_color : source_color = vec3(0.32, 0.58, 0.68);
uniform vec3 silt_color : source_color = vec3(0.34, 0.31, 0.26);
uniform vec3 absorption = vec3(0.5, 0.16, 0.12);

instance uniform float face_index;
instance uniform vec4 face_rect;
instance uniform vec4 lod_info;

varying vec3 v_dir;
varying vec3 v_world;
varying float v_depth;
varying float v_cloud;

vec3 cube_dir(int face, vec2 st) {
	float a = st.x * 2.0 - 1.0;
	float b = st.y * 2.0 - 1.0;
	if (face == 0) return vec3(1.0, -b, -a);
	if (face == 1) return vec3(-1.0, -b, a);
	if (face == 2) return vec3(a, 1.0, b);
	if (face == 3) return vec3(a, -1.0, -b);
	if (face == 4) return vec3(a, -b, 1.0);
	return vec3(-a, -b, -1.0);
}

float ground(vec3 d) {
	return textureLod(height_map, d, 0.0).r + textureLod(lava_map, d, 0.0).r;
}

// Visible water: a thin stream is drawn about one texel wider than the simulated one, so it reads.
float water_vis(vec3 d) {
	float w = textureLod(water_map, d, 0.0).r;
	vec3 t = normalize(cross(d, abs(d.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 b = cross(d, t);
	float e = texel_angle;
	float nb = max(max(textureLod(water_map, normalize(d + t * e), 0.0).r, textureLod(water_map, normalize(d - t * e), 0.0).r),
		max(textureLod(water_map, normalize(d + b * e), 0.0).r, textureLod(water_map, normalize(d - b * e), 0.0).r));
	return max(w, nb * 0.6);
}

void vertex() {
	int face = int(face_index + 0.5);
	vec2 uv = UV;
	if (lod_info.z > 0.0) {
		vec3 d0 = normalize(cube_dir(face, face_rect.xy + uv * face_rect.z));
		vec3 p0 = d0 * (planet_radius + ground(d0));
		float k = clamp((distance(p0, CAMERA_POSITION_WORLD) - lod_info.y) / (lod_info.z - lod_info.y), 0.0, 1.0);
		vec2 g = round(uv * lod_info.x);
		uv = (g - fract(g * 0.5) * 2.0 * k) / lod_info.x;
	}
	vec3 d = normalize(cube_dir(face, face_rect.xy + uv * face_rect.z));
	float h = ground(d);
	float w = water_vis(d);
	// Dry: tuck under the ground. Skirts (COLOR.r) drop too, like the terrain's.
	float level = (w > 0.004 || (debug_view && w > 0.0005)) ? h + max(w, 0.06) : h - 0.35;
	level -= COLOR.r * face_rect.w;
	VERTEX = d * (planet_radius + level);
	NORMAL = d;
	v_dir = d;
	v_world = VERTEX;
	v_depth = w;
	v_cloud = cloud_shadow(VERTEX);
}

vec3 surface_normal(vec3 d) {
	vec3 t = normalize(cross(d, abs(d.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 b = cross(d, t);
	float e = texel_angle * 1.5;
	vec3 dl = normalize(d - t * e);
	vec3 dr = normalize(d + t * e);
	vec3 dd = normalize(d - b * e);
	vec3 du = normalize(d + b * e);
	// (no lava taps: water on lava quenches it within seconds; M7 saves four lookups per pixel)
	float hl = textureLod(height_map, dl, 0.0).r + textureLod(water_map, dl, 0.0).r;
	float hr = textureLod(height_map, dr, 0.0).r + textureLod(water_map, dr, 0.0).r;
	float hd = textureLod(height_map, dd, 0.0).r + textureLod(water_map, dd, 0.0).r;
	float hu = textureLod(height_map, du, 0.0).r + textureLod(water_map, du, 0.0).r;
	vec3 n = normalize(cross(dr * (planet_radius + hr) - dl * (planet_radius + hl), du * (planet_radius + hu) - dd * (planet_radius + hd)));
	return dot(n, d) < 0.0 ? -n : n;
}

void fragment() {
	// M7: where every vertex of the triangle is dry it lies under the ground (see vertex()), hidden; drop it
	// before any lookup (this mesh covers every terrain chunk, so this is most of its pixels).
	if (v_depth < 0.0005 && !debug_view) discard;
	vec3 d = normalize(v_dir);
	float w = texture(water_map, d).r;
	if (debug_view) {
		if (w < 0.0005) discard;
		ALBEDO = vec3(0.0);
		EMISSION = mix(vec3(1.0, 0.0, 0.0), vec3(1.0, 1.0, 0.0), clamp(w, 0.0, 1.0)) * 2.0;
		ALPHA = 1.0;
	} else {
	w = water_vis(d);
	if (w < 0.004) discard;
	vec3 up = d;
	vec3 p = v_world;
	vec4 vel4 = texture(velocity_map, d);
	vec3 vel = vel4.xyz;
	// Discharge: only real streams foam (without the flow map, guess it from speed and depth).
	float flow_q = has_flow ? texture(flow_map, d).r : length(vel) * w;
	// (a spring's brook, 1-2 cm at 1-1.5 m/s, is about 0.02; a rain film creeping over soaked ground ~0.001)
	float stream_k = smoothstep(0.004, 0.025, flow_q);
	// A planar frame on the world axis the surface faces most (a tangent frame built from `up` would give
	// coordinates that hardly change across the planet's surface: p is parallel to up).
	vec3 au = abs(up);
	int ax = au.x > au.y ? (au.x > au.z ? 0 : 2) : (au.y > au.z ? 1 : 2);
	vec3 t = ax == 0 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
	vec3 b = ax == 1 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
	vec2 pm = vec2(dot(p, t), dot(p, b));   // meters in the plane
	t = normalize(t - up * dot(t, up));
	b = normalize(b - up * dot(b, up));
	vec2 flow = vec2(dot(vel, t), dot(vel, b));
	float speed = length(flow);
	float dist = length(CAMERA_POSITION_WORLD - p);

	// Flow-mapped ripples: two phases of a scrolling normal map, crossfaded so the stretch never shows.
	vec2 uv = pm / 6.0;
	float ph = fract(TIME * 0.35);
	float ph2 = fract(TIME * 0.35 + 0.5);
	vec2 fo = clamp(flow, vec2(-4.0), vec2(4.0)) * 0.12;
	vec3 nm;
	if (quality > 0) {
		vec3 n1 = texture(ripple_a, uv - fo * ph).xyz * 2.0 - 1.0;
		vec3 n2 = texture(ripple_a, uv + vec2(0.37, 0.71) - fo * ph2).xyz * 2.0 - 1.0;
		nm = mix(n1, n2, abs(ph - 0.5) * 2.0);
	} else {
		nm = texture(ripple_a, uv - fo * TIME * 0.2).xyz * 2.0 - 1.0;
	}
	vec3 calm = texture(ripple_b, uv * 0.6 + vec2(TIME * 0.01, TIME * 0.007)).xyz * 2.0 - 1.0;
	nm = mix(calm * 0.5, nm, smoothstep(0.05, 0.6, speed));
	vec3 n = surface_normal(d);
	// Waterfalls: water racing down steep ground (steeper than about 30 degrees), from the sim's own slope;
	// the surface's tilt catches falls the sim's slope smooths over at a cliff's lip. The dynamics rule says
	// faster than 2 m/s, but a spring's brook (1-2 cm deep) runs down a 40 degree slope at only 1.2-1.6 m/s
	// (Manning), and that is already white water.
	float steep = max(vel4.w, sqrt(max(1.0 - dot(n, up) * dot(n, up), 0.0)));
	// (M8 world: from 4-10 mm: a trickle 1 cm deep is clear water over the rock. White threads all over the dead land read
	// as marble veins; real falls are deeper.)
	float fall = smoothstep(0.32, 0.62, steep) * smoothstep(0.5, 1.4, speed) * smoothstep(0.012, 0.045, w);
	float rip = mix(0.25, 0.7, smoothstep(0.2, 2.5, speed));
	n = normalize(n + (t * nm.x + b * nm.y) * rip * (1.0 - fall * 0.5));
	// Rain rings on the water while it rains here.
	float rain = rain_at(up);
	if (rain > 0.02 && dist < 110.0) {
		// (M8 world: see ocean.gdshader: the small rings alias beyond about 35 m.)
		vec2 rs = (rain_rings_big(pm, TIME, rain) + (dist < 38.0 ? rain_ripples(pm, TIME, rain) * (1.0 - smoothstep(18.0, 38.0, dist)) : vec2(0.0)))
			* (1.0 - smoothstep(65.0, 110.0, dist)) * (1.0 - fall);
		n = normalize(n - (t * rs.x + b * rs.y) * 0.8);
	}

	vec3 V = normalize(CAMERA_POSITION_WORLD - p);

	// Path through the water to what lies behind it.
	float raw_depth = texture(depth_tex, SCREEN_UV).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	behind.xyz /= behind.w;
	float path = max(length(behind.xyz) - length(VERTEX), 0.0);
	vec3 vn = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	vec2 refr_uv = SCREEN_UV + vn.xy * 0.02 * smoothstep(0.0, 2.0, path) / max(dist * 0.02, 1.0);
	vec3 scene = textureLod(screen_tex, refr_uv, 0.0).rgb;

	// Fast water stirs up silt (and the ash it is carrying away); still shallow water (puddles) stays clear.
	float still = 1.0 - smoothstep(0.1, 0.5, speed);
	float silt = smoothstep(0.6, 3.0, speed) * 0.75 + 0.15 * (1.0 - still * 0.8);
	vec3 body = mix(clear_color, silt_color, silt);
	vec3 lit = body * (sky_ambient(p, up) * 1.4 + sun_color.rgb * max(dot(up, sun_direction), 0.0) * 0.6 * v_cloud);
	vec3 trans = exp(-absorption * (path * (1.0 + silt * 4.0)) * 0.9);
	vec3 water = scene * trans + lit * (1.0 - trans);
	// Even a shallow running stream has body: a film of its colour over the bed, brighter where it runs.
	// (M8 world: thin water shows its bed, it doesn't paint it pale blue: from 1-2 cm the film was a sheet of sky-coloured
	// enamel over the grass.)
	float film = (0.35 + 0.25 * smoothstep(0.2, 2.0, speed)) * mix(1.0, 0.25, still) * mix(0.3, 1.0, smoothstep(0.015, 0.09, w));
	vec3 stream = stream_color * (sky_ambient(p, up) * 1.6 + sun_color.rgb * max(dot(up, sun_direction), 0.0) * 0.7 * v_cloud);
	water = mix(water, stream, film * (1.0 - smoothstep(0.3, 1.5, path)));

	float fres = 0.04 + 0.96 * pow(1.0 - max(dot(n, V), 0.0), 5.0);
	float day = daylight(p);
	vec3 R = reflect(-V, n);
	vec3 sky = sky_estimate(R, up, sun_direction) * mix(0.75, 1.0, v_cloud) * (0.25 + 0.75 * day);
	// Screen-space reflections of the banks, trees and hills (high and ultra), the sky estimate elsewhere.
	if (quality >= 2 && dist < 220.0 && fall < 0.5 && day > 0.02) {  // (M8 world: not at night)
		vec3 rv = normalize((VIEW_MATRIX * vec4(R, 0.0)).xyz);
		float jit = hash3(vec3(FRAGCOORD.xy, TIME * 60.0));
		vec4 ssr = ssr_trace(depth_tex, screen_tex, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, VERTEX, rv,
			quality >= 3 ? 16 : 10, quality >= 3 ? 60.0 : 40.0, jit);
		sky = mix(sky, ssr.rgb, ssr.a * (1.0 - smoothstep(150.0, 220.0, dist)));
	}

	// Foam on rapids, falls and the leading edge of a flood: streams only (a creeping rain film stays clear).
	// (A small flow offset in two cross-faded phases: a large one drags the noise further than its own features, into
	// marbled swirls wherever the flow turns, and without the cross-fade it jumps back every 2.9 s.)
	float fn = mix(texture(foam_noise, uv * 1.7 - fo * ph * 0.7).r, texture(foam_noise, uv * 1.7 + vec2(0.37, 0.71) - fo * ph2 * 0.7).r, abs(ph - 0.5) * 2.0)
		* texture(foam_noise, uv * 0.9 + vec2(0.3)).r;
	// (M8 world: the second term whitened exactly the thinnest water: a whole sheet over a wide slope. Weaker now.)
	float rapids = smoothstep(0.7, 2.0, speed) * stream_k * smoothstep(0.01, 0.04, w) + (1.0 - smoothstep(0.004, 0.03, w)) * 0.1 * (1.0 - still * 0.7) * stream_k;
	// M8 world: white water has no hard edges. A narrow threshold on smooth noise made solid white pebbles a metre or two
	// across (the awakening's brook, below the site); now a wide ramp, broken up by the foam image.
	float lace_w = quality > 0 ? foam_lace(p * 0.75, TIME) : 0.6;  // (low: no lace)
	float foam = clamp(rapids * smoothstep(0.1, 0.6, fn * 1.7) * (0.2 + 0.8 * lace_w) * mix(0.6, 1.0, smoothstep(0.03, 0.14, w)), 0.0, 1.0);
	// Waterfalls: white water in long streaks down the fall. The foam noise is read in a frame along the
	// flow, squeezed across it (fine streaks) and stretched along it (long ones), and scrolls at the water's
	// own speed in two crossfaded phases (so it never smears).
	float aerated = 0.0;
	if (fall > 0.01) {
		vec2 fd = speed > 0.05 ? flow / speed : vec2(0.0, 1.0);
		float streak;
		if (quality >= 1) {
			// (streaks about 0.4 m across and 2 m long: finer ones average to grey from the village camera)
			// Each pixel reads the noise in a frame turned along the local flow. Turned around the world's origin,
			// hundreds of meters away, a small change of direction shears the pattern into swirls and commas, so
			// each cell of a 6 m grid takes one direction, the flow at its centre, and two offset grids cross-fade.
			vec2 ca = pm / 6.0;
			vec2 fa = fract(ca) - 0.5;
			vec2 fb = fract(ca + 0.5) - 0.5;
			vec3 va = textureLod(velocity_map, normalize(p - (t * fa.x + b * fa.y) * 6.0), 0.0).xyz;
			vec3 vb = textureLod(velocity_map, normalize(p - (t * fb.x + b * fb.y) * 6.0), 0.0).xyz;
			vec2 da = vec2(dot(va, t), dot(va, b));
			vec2 db = vec2(dot(vb, t), dot(vb, b));
			da = dot(da, da) > 0.0025 ? normalize(da) : fd;
			db = dot(db, db) > 0.0025 ? normalize(db) : fd;
			vec2 ga = abs(fa) * 2.0;
			float wa = clamp(1.0 - max(ga.x, ga.y), 0.0, 1.0);
			wa = smoothstep(0.25, 0.75, wa);
			float pf = TIME * 0.6;
			float pa = fract(pf);
			float pb = fract(pf + 0.5);
			float run = min(speed, 8.0) * 0.06 / 0.6;   // noise units travelled per phase cycle
			vec2 ra = floor(ca) * vec2(0.37, 0.59);
			vec2 rb = floor(ca + 0.5) * vec2(0.71, 0.23) + 0.5;
			vec2 qa = vec2(dot(fa, vec2(-da.y, da.x)) * 6.0 * 0.35, dot(fa, da) * 6.0 * 0.06) + ra;
			vec2 qb = vec2(dot(fb, vec2(-db.y, db.x)) * 6.0 * 0.35, dot(fb, db) * 6.0 * 0.06) + rb;
			float sa = mix(texture(foam_noise, qb - vec2(0.0, pa * run)).r, texture(foam_noise, qa - vec2(0.0, pa * run)).r, wa);
			float sb = mix(texture(foam_noise, qb + vec2(0.43, 0.27) - vec2(0.0, pb * run)).r, texture(foam_noise, qa + vec2(0.43, 0.27) - vec2(0.0, pb * run)).r, wa);
			streak = mix(sa, sb, abs(pa - 0.5) * 2.0);
		} else {
			streak = fn * 1.6;
		}
		aerated = fall * smoothstep(0.012, 0.05, w);
		float white = aerated * (0.1 + 0.72 * smoothstep(0.3, 0.74, streak)) * (0.4 + 0.6 * lace_w);
		foam = max(foam, white);
	}
	// The plunge: where a fall lands, the water boils white for a few meters (fast, deep, no longer steep).
	float plunge = smoothstep(1.2, 3.0, speed) * (1.0 - smoothstep(0.25, 0.45, steep)) * stream_k;
	foam = max(foam, plunge * smoothstep(0.08, 0.6, fn * 1.7) * (0.3 + 0.7 * lace_w));
	// A lacy line of foam along the banks, where the current brushes the shore (still puddles stay clean).
	float bank = (1.0 - smoothstep(0.006, 0.05, w)) * (1.0 - still * 0.85) * mix(0.08, 0.7, stream_k);  // (M8 world: from 0.3, 1)
	if (bank > 0.01 && dist < 160.0 && quality > 0) {
		float lace = quality >= 2 ? foam_lace(p * 1.4, TIME) : fbm2o(p * 1.9 + vec3(TIME * 0.1));
		foam = max(foam, bank * lace * (0.2 + 0.45 * smoothstep(0.1, 1.5, speed)));
	}

	// Feather the shoreline so puddles don't end in hard edges.
	float edge = smoothstep(0.004, 0.025, w) * smoothstep(0.0, 0.12, path + 0.05);

	ALBEDO = vec3(0.86, 0.88, 0.86) * foam;
	ROUGHNESS = mix(0.03, 0.7, foam);
	SPECULAR = 0.5 * (1.0 - foam);
	NORMAL = vn;
	// White water in a fall glows a little in its own spray (it scatters light like a cloud).
	EMISSION = mix(water + sky * fres, vec3(0.0), foam) + vec3(0.8) * foam * sky_ambient(p, up)
		+ vec3(0.9, 0.95, 1.0) * aerated * foam * 0.2 * (0.03 + 0.97 * day) * v_cloud;  // (M8 world: from 0.25: glowing threads at night)
	ALPHA = edge;
	}
}

void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
	}
	planet_light(NORMAL, LIGHT, VIEW, LIGHT_COLOR, shade, ROUGHNESS, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
