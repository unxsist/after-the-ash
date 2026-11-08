// M7 nature: the near grass field (src/planet/grass_field.gd). Real blade geometry, opaque (no alpha
// test, so no alpha shimmer), placed entirely on the GPU: each MultiMesh instance is one point of a
// world-locked lattice on a cube face (equal-angle, so spacing is even on the sphere), wrapped
// toroidally into a window around the camera's focus. Rings of doubling spacing (`lattice.w` = ring)
// cover more ground with fewer, bigger clumps; each ring fades its clumps in and out by size.
//
// Mesh (art/blender/bloom_small.py grass_blades): COLOR.r = bend weight, .g = blade phase, .b = AO,
// .a = half width (m x 10); NORMAL = the vertex's sideways direction from its blade's axis (the blades
// are lit with the ground's normal instead), UV = the blade's column in grass_blades7.png.
shader_type spatial;
render_mode cull_disabled, specular_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform samplerCube height_map : filter_linear, repeat_disable;
uniform samplerCube surface_map : filter_linear, repeat_disable;
uniform samplerCube water_map : filter_linear, repeat_disable;
uniform bool has_water = false;
uniform samplerCube exclusion_map : filter_nearest, repeat_disable;
uniform bool has_exclusion = false;
uniform sampler2D blade_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// Season (0 = early spring, 0.25 summer, 0.5 autumn, 0.75 winter), set by TimeOfDay.
global uniform float season;
uniform vec4 lush_tint : source_color = vec4(0.79, 0.79, 0.66, 1.0);
uniform vec4 dry_tint : source_color = vec4(0.84, 0.73, 0.54, 1.0);  // rollout: (1.02, 0.9, 0.55): dry ground under full sun went lime
uniform float translucency : hint_range(0.0, 2.0) = 0.7;
uniform int grid = 112;
uniform int face = 0;
uniform vec3 focus_dir = vec3(0.0, 1.0, 0.0);
uniform float texel_angle = 0.003068;
uniform float wind_bend = 0.16;
// x, y = the window's lowest lattice index (I, J); z = spacing (radians); w = ring (0, 1, 2)
instance uniform vec4 lattice;
// fade in over [x, y] and out over [z, w] (metres from the focus); x < 0 = no inner fade
instance uniform vec4 rings;
// x = clump scale across, y = clump height scale
instance uniform vec4 clump;

varying vec3 v_ground_n;
varying vec3 v_up;
varying float v_cloud;
varying float v_dry;
varying float v_shade;
varying float v_var;

vec3 face_dir(int f, float a, float b) {
	if (f == 0) return vec3(1.0, -b, -a);
	if (f == 1) return vec3(-1.0, -b, a);
	if (f == 2) return vec3(a, 1.0, b);
	if (f == 3) return vec3(a, -1.0, -b);
	if (f == 4) return vec3(a, -b, 1.0);
	return vec3(-a, -b, -1.0);
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float ground_h(vec3 d) {
	return texture(height_map, d).r;
}

void vertex() {
	int id = INSTANCE_ID;
	int g = grid;
	int i = id % g;
	int j = id / g;
	int i0 = int(lattice.x);
	int j0 = int(lattice.y);
	// toroidal: the instance that holds a lattice point keeps it while the window moves
	int I = i0 + ((i - i0) % g + g) % g;
	int J = j0 + ((j - j0) % g + g) % g;
	vec2 cellf = vec2(float(I), float(J));
	float salt = lattice.w * 17.31;
	vec2 jit = vec2(hash12(cellf + salt), hash12(cellf.yx + salt + 5.17));
	float a = (cellf.x + 0.1 + 0.8 * jit.x) * lattice.z;
	float b = (cellf.y + 0.1 + 0.8 * jit.y) * lattice.z;
	vec3 dir = normalize(face_dir(face, tan(a), tan(b)));
	float dist_focus = acos(clamp(dot(dir, focus_dir), -1.0, 1.0)) * planet_radius;
	float fade = (rings.x < 0.0 ? 1.0 : smoothstep(rings.x, rings.y, dist_focus))
			* (1.0 - smoothstep(rings.z, rings.w, dist_focus));
	v_ground_n = dir;
	v_up = dir;
	v_cloud = 1.0;
	v_dry = 0.0;
	v_shade = COLOR.b;
	v_var = 0.5;
	if (fade <= 0.0) {
		// outside its ring (the window's corners): no samples, no triangles
		VERTEX = vec3(0.0);
		NORMAL = dir;
	} else {
	float h = ground_h(dir);
	vec4 srf = texture(surface_map, dir);
	float life = srf.g;
	float ash = srf.r;
	float moist = srf.b;
	// ground normal from neighbouring heights
	vec3 t1 = normalize(cross(dir, abs(dir.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 t2 = cross(dir, t1);
	float e = texel_angle * 1.5;
	float hx = ground_h(normalize(dir + t1 * e)) - ground_h(normalize(dir - t1 * e));
	float hy = ground_h(normalize(dir + t2 * e)) - ground_h(normalize(dir - t2 * e));
	float span = 2.0 * e * planet_radius;
	vec3 gn = normalize(dir - t1 * hx / span - t2 * hy / span);
	float slope = 1.0 - dot(gn, dir);
	// where grass grows: living, ash-free land above the beach, not under water, not cleared, not on cliffs
	float grow = smoothstep(0.18, 0.55, life) * (1.0 - smoothstep(0.35, 0.7, ash)) * step(0.7, h)
			* (1.0 - smoothstep(0.18, 0.3, slope));
	if (has_water) {
		grow *= 1.0 - smoothstep(0.02, 0.06, texture(water_map, dir).r);
	}
	if (has_exclusion && texture(exclusion_map, dir).r > 0.002) {
		grow = 0.0;
	}
	float pick = hash12(cellf * 1.37 + salt + 2.9);
	float alive = step(pick, grow * 1.15);
	float s = fade * alive * (0.75 + 0.5 * hash12(cellf + 9.1)) * mix(0.75, 1.15, life);
	if (s < 0.02) {
		// collapsed: no triangles reach the rasterizer
		VERTEX = vec3(0.0);
	} else {
		float yaw = hash12(cellf + 3.3) * 6.2832;
		vec3 up = normalize(mix(dir, gn, 0.5));
		vec3 x0 = normalize(t1 * cos(yaw) + t2 * sin(yaw));
		x0 = normalize(x0 - up * dot(x0, up));
		vec3 z0 = cross(x0, up);
		vec3 base = dir * (planet_radius + h - 0.02);
		float sx = clump.x * s;
		float sy = clump.y * (0.6 + 0.4 * s) * mix(0.8, 1.0, moist);
		// blades narrower than about a pixel alias into shimmer: widen them with distance
		vec3 cam = INV_VIEW_MATRIX[3].xyz;
		float cd = length(base - cam);
		float px = cd * 2.0 / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
		float hw = COLOR.a * 0.1 * sx;
		float widen = clamp(px * 0.6 - hw, 0.0, hw * 2.5);
		vec3 lat = NORMAL * widen;
		vec3 local = VERTEX * vec3(sx, sy, sx) + lat;
		vec3 p = base + x0 * local.x + up * local.y + z0 * local.z;
		// wind: the tips swing with the world wind, in gusts that roll across the field
		vec3 w = wind - up * dot(wind, up);
		float ph = dot(base, vec3(0.13, 0.11, 0.17)) + COLOR.g * 6.2832;
		float gust = 0.6 + 0.4 * sin(TIME * 1.3 + ph * 0.35) + 0.15 * sin(TIME * 3.1 + ph);
		p += (w * gust + (x0 * sin(TIME * 2.3 + ph) + z0 * cos(TIME * 1.9 + ph)) * 0.12) * COLOR.r * wind_bend * sy;
		VERTEX = p;
	}
	NORMAL = gn;
	v_ground_n = gn;
	v_dry = clamp(1.0 - moist * 1.25 + ash * 0.8, 0.0, 1.0);
	v_var = hash12(cellf + 7.7);
	v_cloud = cloud_shadow(dir * (planet_radius + h));  // M8 world: blades glowed bright in the shade of a cloud
	// M8 world: the "combed scales" on slopes from 45 m. Every clump is dark at its foot and bright at its tips, in a
	// regular lattice, seen a little from above. Up close that's right; far off the feet are below a pixel and only the
	// rows of light and dark remain, so the shade settles toward its mean and the field keeps its own colour drift.
	float cdv = length(dir * (planet_radius + h) - INV_VIEW_MATRIX[3].xyz);
	v_shade = mix(COLOR.b, mix(COLOR.b, 0.78, 0.82), smoothstep(16.0, 46.0, cdv));
	}
}

void fragment() {
	vec3 tex = texture(blade_tex, UV).rgb;
	vec3 col = tex * mix(lush_tint.rgb, dry_tint.rgb, v_dry * 0.6);
	col *= 0.9 + 0.2 * v_var;
	// The same seasons as the ground under it (terrain.gdshader): fresh in spring, turning in autumn, straw in winter.
	float s_win = smoothstep(0.66, 0.8, season) * (1.0 - smoothstep(0.92, 1.0, season));
	float s_aut = smoothstep(0.45, 0.6, season) * (1.0 - smoothstep(0.85, 0.95, season));
	float s_spr = 1.0 - smoothstep(0.04, 0.2, season) + smoothstep(0.96, 1.0, season);
	col = mix(col, col * vec3(1.04, 1.16, 0.82), s_spr * 0.6);
	col = mix(col, col * vec3(1.15, 0.95, 0.6), s_aut * 0.35);
	col = mix(col, vec3(dot(col, vec3(0.3, 0.59, 0.11))) * vec3(1.42, 1.08, 0.54) + vec3(0.045, 0.03, 0.01), s_win * 0.82);
	col = mix(col, vec3(0.8, 0.84, 0.9), s_win * 0.16 * smoothstep(0.35, 0.75, v_var));  // M8 world: hoar frost on some clumps
	ALBEDO = col;
	ROUGHNESS = 0.85;
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	NORMAL = normalize((VIEW_MATRIX * vec4(v_ground_n, 0.0)).xyz);
	AO = v_shade;
	AO_LIGHT_AFFECT = 0.5;
	EMISSION += ALBEDO * sky_ambient(world_pos, v_ground_n) * v_shade;
	BACKLIGHT = vec3(0.34, 0.42, 0.18) * translucency;  // rollout: (0.55, 0.7, 0.2) glowed lime on slopes looking toward the sun
}

// M8 world: the planet's own shadow and the clouds' (the default light had neither: blades lit up by the sun under
// the world, and glowing in the shade of a cloud).
void light() {
	float shade = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		shade *= v_cloud * smoothstep(-0.05, 0.05, dot(v_up, (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz));
	}
	float ndl = dot(NORMAL, LIGHT);
	DIFFUSE_LIGHT += clamp(ndl, 0.0, 1.0) * shade * LIGHT_COLOR / PI;
	// Light through the blades, strongest looking toward the sun.
	float through = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 2.0);
	DIFFUSE_LIGHT += BACKLIGHT * (through * 0.7 + 0.12) * shade * LIGHT_COLOR / PI;
}
