// The sea: a sphere at sea level. Light is absorbed along the real path through the water (from the
// depth buffer), the seabed shows through with refraction, and the surface reflects a sky estimate.
// Near the coast, swells roll in along the depth contours, steepen, break into a white line and run up
// the beach as swash (drawn by terrain.gdshader on the same surf clock); foam lace drifts behind them.
// Milestone 7 (ground): rain rings while it rains, screen-space reflections of the coast (high and ultra),
// a cheaper wave and foam path on low and medium.
shader_type spatial;
render_mode cull_back, depth_draw_always, specular_schlick_ggx;

#include "res://shaders/include/planet_light.gdshaderinc"
#include "res://shaders/terrain/terrain_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform samplerCube height_map : filter_linear, repeat_disable;
uniform samplerCube surface_map : filter_linear, repeat_disable;
uniform sampler2D wave_a : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D wave_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D foam_noise : filter_linear_mipmap, repeat_enable;

uniform vec3 shallow_color : source_color = vec3(0.05, 0.25, 0.28);
uniform vec3 deep_color : source_color = vec3(0.008, 0.05, 0.11);
uniform vec3 ash_water_color : source_color = vec3(0.30, 0.34, 0.34);
uniform vec3 absorption = vec3(0.45, 0.11, 0.07);
uniform float wave_scale = 18.0;
uniform float wave_strength = 0.35;
// M7: GameSettings.quality (Terrain.gd sets it). Low and medium: waves from one projection, cheaper foam.
// High: lace foam, 8-step screen-space reflections near the coast. Ultra: 14 steps.
uniform int quality = 2;

// Shoals: the turquoise of shallow water over pale sand, strongest between SHOAL_MIN and SHOAL_MAX meters.
const vec3 SHOAL_COLOR = vec3(0.025, 0.24, 0.25);
const float TEXEL = 0.003068;

varying vec3 v_world;
varying float v_cloud;
// M8 world: how much of the sun's mirror image this pixel keeps (see light()).
varying float v_glint;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_cloud = cloud_shadow(v_world);
}

vec3 sample_waves(vec3 p, vec3 up, bool cheap, float dist) {
	// Two scrolling layers, mapped from the most aligned axis planes (on low and medium only the most
	// aligned one away from the cube diagonals).
	vec3 w = pow(abs(up), vec3(cheap ? 12.0 : 4.0));
	w /= w.x + w.y + w.z;
	vec2 drift = vec2(TIME * 0.012, TIME * 0.007);
	// Far away the fine waves read as a woven grain: they calm down, and (high and ultra) long swells take over.
	float near_k = cheap ? 1.0 : mix(1.0, 0.35, smoothstep(30.0, 170.0, dist)) * (1.0 - smoothstep(170.0, 260.0, dist));
	float swell_k = cheap ? 0.0 : smoothstep(40.0, 170.0, dist);
	vec3 n = vec3(0.0);
	vec2 uvs[3] = {p.zy, p.xz, p.xy};
	for (int i = 0; i < 3; i++) {
		if (w[i] < 0.02) continue;
		vec2 uv = uvs[i] / wave_scale;
		vec2 t = vec2(0.0);
		if (near_k > 0.001) {
			vec3 a = texture(wave_a, uv + drift).xyz * 2.0 - 1.0;
			vec3 b = texture(wave_b, uv * 2.3 - drift * 1.7).xyz * 2.0 - 1.0;
			t = (a.xy + b.xy * 0.6) * wave_strength * near_k;
		}
		if (swell_k > 0.01) {
			vec3 c = texture(wave_a, uv * 0.17 + drift * 0.4 + vec2(0.31, 0.77)).xyz * 2.0 - 1.0;
			vec3 e = texture(wave_b, uv * 0.061 - drift * 0.25).xyz * 2.0 - 1.0;
			t += (c.xy + e.xy * 0.7) * wave_strength * 0.75 * swell_k;
		}
		vec3 off = i == 0 ? vec3(0.0, t.y, t.x) : (i == 1 ? vec3(t.x, 0.0, t.y) : vec3(t.x, t.y, 0.0));
		n += off * w[i];
	}
	return normalize(up + n - up * dot(n, up));
}

void fragment() {
	vec3 up = normalize(v_world);
	vec3 V = normalize(CAMERA_POSITION_WORLD - v_world);
	float dist = length(CAMERA_POSITION_WORLD - v_world);
	vec3 n = sample_waves(v_world, up, quality < 2, dist);
	// Waves flatten out with distance (and from orbit) so the sea doesn't sparkle into noise.
	float far_k = smoothstep(60.0, 450.0, dist);
	n = normalize(mix(n, up, far_k * 0.6));

	// Path length through the water behind this pixel.
	float raw_depth = texture(depth_tex, SCREEN_UV).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	behind.xyz /= behind.w;
	float path = max(length(behind.xyz) - length(VERTEX), 0.0);
	if (raw_depth <= 0.0) path = 200.0;

	float seabed = textureLod(height_map, up, 0.0).r;
	float column = max(-seabed, 0.0);
	float fn = texture(foam_noise, v_world.xz * 0.11 + vec2(TIME * 0.01)).r * texture(foam_noise, v_world.zy * 0.07 - vec2(TIME * 0.013)).r;

	// Surf: swells roll in along the depth contours (toward rising seabed), grow as the water shoals and
	// break into foam in the last meter or so, landing on the beach as the terrain's swash.
	float foam = 0.0;
	float surf_far = 1.0 - smoothstep(420.0, 900.0, dist);
	if (column < 7.5 && surf_far > 0.0) {
		vec3 t = normalize(cross(up, abs(up.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
		vec3 b = cross(up, t);
		float e = TEXEL * 1.5;
		float hx = textureLod(height_map, normalize(up + t * e), 0.0).r - textureLod(height_map, normalize(up - t * e), 0.0).r;
		float hy = textureLod(height_map, normalize(up + b * e), 0.0).r - textureLod(height_map, normalize(up - b * e), 0.0).r;
		vec3 grad = (t * hx + b * hy) / (2.0 * e * planet_radius);   // seabed rise per meter, pointing to shore
		float gl = length(grad);
		float cs = sqrt(max(column, 0.25));
		float x = surf_clock(v_world, TIME) - SURF_TRAVEL * cs;
		float u = fract(x);
		// Steep face toward the shore (u -> 1, the crest arriving), long gentle back after it passes.
		float back = exp(-u * 6.0);
		float face = exp(-(1.0 - u) * 26.0);
		float dprof = -6.0 * back + 26.0 * face;
		vec3 du = grad * (SURF_TRAVEL * 0.5 / cs);                  // how fast the wave phase changes per meter
		float grow = smoothstep(7.5, 2.5, column) * (1.0 - smoothstep(0.9, 0.2, column) * 0.6);
		float amp = 0.35 * grow * (0.7 + 0.6 * surf_strength(v_world, floor(x)));
		vec3 slope_v = du * dprof * amp;
		slope_v /= max(1.0, length(slope_v) * 2.5);                  // keep it gentle
		n = normalize(n - slope_v * (1.0 - far_k * 0.4));
		// Breaking: in shallow water the crest spills into a white line, then a foamy bore runs on behind it.
		// M8 world: foam lines belong on beaches. Against a cliff the depth goes from 0 to 2 m within a metre, so these bands
		// collapse into one hard white line that traces the height map's triangles in zig-zags.
		float beach_k = 1.0 - smoothstep(0.55, 1.5, gl);
		float breaking = smoothstep(1.8, 0.8, column + (fn - 0.25) * 0.8) * smoothstep(0.0, 0.02, gl) * mix(0.2, 1.0, beach_k);
		float lace = (dist < 160.0 && quality >= 2) ? foam_lace(v_world, TIME) : fbm2o(v_world * 0.9 + vec3(TIME * 0.05));
		float lip = smoothstep(0.9, 0.995, u) + exp(-u * 30.0);
		float bore = exp(-u * 4.5) * lace;
		foam = breaking * clamp(lip * (0.7 + 0.3 * lace) + bore * 0.8, 0.0, 1.0);
		// Scraps of lace drifting in the shallows, and a ribbon of foam right where the sea meets the sand.
		float shallows = 1.0 - smoothstep(0.1, 1.0, column);
		foam = max(foam, shallows * lace * smoothstep(0.55, 0.95, fn * 1.6) * 0.25);
		foam = max(foam, (1.0 - smoothstep(0.0, 0.22, min(column, path * 0.6))) * (0.15 + 0.45 * lace) * smoothstep(0.2, 0.5, fn * 1.6) * mix(0.1, 1.0, beach_k));
		foam *= surf_far;
	}
	foam = clamp(foam, 0.0, 1.0) * 0.9;
	// Rain rings on the sea while it rains here.
	float rain_ring = 0.0;
	float rain = rain_at(up);
	if (rain > 0.02 && dist < 210.0) {  // (M8 world: from 115 m: the far cameras' sea lies 100-200 m off)
		vec3 au = abs(up);
		int ax = au.x > au.y ? (au.x > au.z ? 0 : 2) : (au.y > au.z ? 1 : 2);
		vec3 ta = ax == 0 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
		vec3 tb = ax == 1 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
		vec2 uv_r = vec2(dot(v_world, ta), dot(v_world, tb));
		vec2 big = rain_rings_big(uv_r, TIME, rain) * (1.0 - smoothstep(120.0, 210.0, dist));
		// (the small rings alias into chop beyond about 35 m: they stop there)
		vec2 rs = big + (dist < 38.0 ? rain_ripples(uv_r, TIME, rain) * (1.0 - smoothstep(18.0, 38.0, dist)) : vec2(0.0));
		// M8 world: rain beats the small waves flat, so the rings stand out against a calmer surface; looking down from the
		// play cameras Fresnel hides a tilted normal, so the rings also lift the water's colour a little (pale circles).
		n = normalize(mix(n, up, rain * 0.72));
		n = normalize(n - (ta * rs.x + tb * rs.y) * 0.9);
		rain_ring = clamp(length(big) * 6.0, 0.0, 1.0);
	}

	vec3 vn = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	vec2 refr_uv = SCREEN_UV + vn.xy * 0.03 * smoothstep(0.0, 4.0, path) / max(dist * 0.02, 1.0);
	// Don't refract things that are in front of the water.
	float refr_depth = texture(depth_tex, refr_uv).r;
	vec4 refr_pos = INV_PROJECTION_MATRIX * vec4(refr_uv * 2.0 - 1.0, refr_depth, 1.0);
	refr_pos.xyz /= refr_pos.w;
	if (length(refr_pos.xyz) < length(VERTEX)) refr_uv = SCREEN_UV;
	vec3 scene = textureLod(screen_tex, refr_uv, 0.0).rgb;

	float day = daylight(v_world);
	float ash = texture(surface_map, up).r;
	// Water colour by depth: clear in the first meter, turquoise over the shoals, deep blue offshore.
	float shoal = smoothstep(0.3, 1.6, column) * (1.0 - smoothstep(3.0, 9.0, column));
	vec3 body = mix(shallow_color, deep_color, 1.0 - exp(-column * 0.09));
	body = mix(body, SHOAL_COLOR, shoal * 0.55);
	body = mix(body, ash_water_color * mix(0.6, 1.0, exp(-column * 0.1)), ash * 0.55);
	vec3 lit = body * (sky_ambient(v_world, up) * 1.4 + sun_color.rgb * max(dot(up, sun_direction), 0.0) * 0.55 * v_cloud);
	vec3 trans = exp(-absorption * path * 0.6);
	vec3 water = scene * trans + lit * (1.0 - trans);

	// A real sea is not a mirror at grazing angles: wave faces turn toward the viewer, so its reflectance tops out
	// well below 1 and it mirrors the sky higher up than the flat surface would. On this tiny planet the horizon is
	// near, so without this every far sea at low sun turned into a milky white sheet.
	float fres = 0.02 + 0.98 * pow(1.0 - max(dot(n, V), 0.0), 5.0);
	// (M8 world: less still at a low sun: the far sea toward it mirrored one pale band of sunset. The water's own colour
	// takes over, and the sun's glitter path stays.)
	fres = min(fres, mix(0.7, mix(0.2, 0.4, smoothstep(0.08, 0.5, dot(up, sun_direction))), far_k));
	vec3 refl_dir = normalize(reflect(-V, n) + up * mix(0.12, 0.42, far_k));
	vec3 refl = sky_estimate(refl_dir, up, sun_direction) * mix(0.75, 1.0, v_cloud) * (0.25 + 0.75 * day);
	// Screen-space reflections of the coast: hills, cliffs and trees mirrored in the calm water near shore.
	// (M8 world: not at night, there's nothing to see in them: about 0.4 ms from the far village camera.)
	if (quality >= 2 && dist < 300.0 && day > 0.02) {
		vec3 rv = normalize((VIEW_MATRIX * vec4(reflect(-V, n), 0.0)).xyz);
		float jit = hash3(vec3(FRAGCOORD.xy, TIME * 60.0));
		vec4 ssr = ssr_trace(depth_tex, screen_tex, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, VERTEX, rv,
			quality >= 3 ? 14 : 8, quality >= 3 ? 120.0 : 70.0, jit);
		refl = mix(refl, ssr.rgb, ssr.a * (1.0 - smoothstep(200.0, 300.0, dist)));
	}

	// Beyond the surf's range the coast keeps a soft pale fringe, fading out toward orbit (foam lines
	// would outline every coast from space).
	float fringe = (1.0 - smoothstep(0.0, 0.35, min(column, path * 0.5))) * smoothstep(0.12, 0.4, fn * 1.6) * 0.22;
	foam = max(foam, fringe * (1.0 - surf_far) * (1.0 - smoothstep(520.0, 800.0, dist)));

	vec3 foam_col = mix(vec3(0.85, 0.88, 0.88), vec3(0.66, 0.65, 0.6), smoothstep(0.3, 0.7, ash));
	ALBEDO = foam_col * foam;
	ROUGHNESS = mix(mix(0.04, 0.16, far_k) + 0.22 * smoothstep(380.0, 1000.0, dist), 0.7, foam);
	METALLIC = 0.0;
	SPECULAR = 0.5 * (1.0 - foam);
	NORMAL = vn;
	EMISSION = mix(water + refl * fres, vec3(0.0), foam) + foam_col * foam * sky_ambient(v_world, up);
	EMISSION += vec3(0.5, 0.58, 0.66) * sky_ambient(v_world, up) * rain_ring * 0.55 * (1.0 - foam);
	// M8 world: far off the waves are sub-pixel, so the rough far water spreads the sun's image over half the sea:
	// at a low sun that wide lobe, Fresnel near 1 at grazing, is the flat pale pink sheet. A real sea far away keeps a
	// glitter path; the waves' shadowing takes most of the rest. Near water keeps its full sparkle.
	v_glint = mix(1.0, 0.16, smoothstep(40.0, 260.0, dist));
}

void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * planet_shadow(v_world, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz);
	}
	vec3 spec = vec3(0.0);
	planet_light(NORMAL, LIGHT, VIEW, LIGHT_COLOR, shade, ROUGHNESS, DIFFUSE_LIGHT, spec);
	SPECULAR_LIGHT += spec * v_glint;
}
