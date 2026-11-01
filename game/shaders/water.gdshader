// Rivers, lakes and puddles from the live simulation, drawn on the terrain chunks (Terrain.gd gives
// each chunk a second instance with this material). Where there is no water the surface hides just
// below the ground, so shorelines form where it meets the terrain. Ripples are flow-mapped along the
// simulated velocity; fast water foams and carries silt.
shader_type spatial;
render_mode cull_back, depth_draw_always, specular_schlick_ggx;

#include "res://shaders/include/planet_light.gdshaderinc"
#include "res://shaders/terrain/terrain_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform samplerCube height_map : filter_linear, repeat_disable;
uniform samplerCube water_map : filter_linear, repeat_disable;
uniform samplerCube velocity_map : filter_linear, repeat_disable;
uniform samplerCube lava_map : filter_linear, repeat_disable;
uniform sampler2D ripple_a : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D ripple_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D foam_noise : filter_linear_mipmap, repeat_enable;
uniform float texel_angle = 0.003068;
uniform bool debug_view = false;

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
}

vec3 surface_normal(vec3 d) {
	vec3 t = normalize(cross(d, abs(d.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 b = cross(d, t);
	float e = texel_angle * 1.5;
	vec3 dl = normalize(d - t * e);
	vec3 dr = normalize(d + t * e);
	vec3 dd = normalize(d - b * e);
	vec3 du = normalize(d + b * e);
	float hl = ground(dl) + textureLod(water_map, dl, 0.0).r;
	float hr = ground(dr) + textureLod(water_map, dr, 0.0).r;
	float hd = ground(dd) + textureLod(water_map, dd, 0.0).r;
	float hu = ground(du) + textureLod(water_map, du, 0.0).r;
	vec3 n = normalize(cross(dr * (planet_radius + hr) - dl * (planet_radius + hl), du * (planet_radius + hu) - dd * (planet_radius + hd)));
	return dot(n, d) < 0.0 ? -n : n;
}

void fragment() {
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
	vec3 vel = texture(velocity_map, d).xyz;
	vec3 t = normalize(cross(up, abs(up.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 b = cross(up, t);
	vec2 flow = vec2(dot(vel, t), dot(vel, b));
	float speed = length(flow);

	// Flow-mapped ripples: two phases of a scrolling normal map, crossfaded so the stretch never shows.
	vec2 uv = vec2(dot(p, t), dot(p, b)) / 6.0;
	float ph = fract(TIME * 0.35);
	float ph2 = fract(TIME * 0.35 + 0.5);
	vec2 fo = clamp(flow, vec2(-4.0), vec2(4.0)) * 0.12;
	vec3 n1 = texture(ripple_a, uv - fo * ph).xyz * 2.0 - 1.0;
	vec3 n2 = texture(ripple_a, uv + vec2(0.37, 0.71) - fo * ph2).xyz * 2.0 - 1.0;
	float blend = abs(ph - 0.5) * 2.0;
	vec3 nm = mix(n1, n2, blend);
	vec3 calm = texture(ripple_b, uv * 0.6 + vec2(TIME * 0.01, TIME * 0.007)).xyz * 2.0 - 1.0;
	nm = mix(calm * 0.5, nm, smoothstep(0.05, 0.6, speed));
	vec3 n = surface_normal(d);
	float rip = mix(0.25, 0.7, smoothstep(0.2, 2.5, speed));
	n = normalize(n + (t * nm.x + b * nm.y) * rip);

	vec3 V = normalize(CAMERA_POSITION_WORLD - p);
	float dist = length(CAMERA_POSITION_WORLD - p);

	// Path through the water to what lies behind it.
	float raw_depth = texture(depth_tex, SCREEN_UV).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	behind.xyz /= behind.w;
	float path = max(length(behind.xyz) - length(VERTEX), 0.0);
	vec3 vn = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	vec2 refr_uv = SCREEN_UV + vn.xy * 0.02 * smoothstep(0.0, 2.0, path) / max(dist * 0.02, 1.0);
	vec3 scene = textureLod(screen_tex, refr_uv, 0.0).rgb;

	v_cloud = cloud_shadow(p);
	// Fast water stirs up silt (and the ash it is carrying away).
	float silt = smoothstep(0.6, 3.0, speed) * 0.75 + 0.15;
	vec3 body = mix(clear_color, silt_color, silt);
	vec3 lit = body * (sky_ambient(p, up) * 1.4 + sun_color.rgb * max(dot(up, sun_direction), 0.0) * 0.6 * v_cloud);
	vec3 trans = exp(-absorption * (path * (1.0 + silt * 4.0)) * 0.9);
	vec3 water = scene * trans + lit * (1.0 - trans);
	// Even a shallow running stream has body: a film of its colour over the bed, brighter where it runs.
	float film = 0.35 + 0.25 * smoothstep(0.2, 2.0, speed);
	vec3 stream = stream_color * (sky_ambient(p, up) * 1.6 + sun_color.rgb * max(dot(up, sun_direction), 0.0) * 0.7 * v_cloud);
	water = mix(water, stream, film * (1.0 - smoothstep(0.3, 1.5, path)));

	float fres = 0.06 + 0.94 * pow(1.0 - max(dot(n, V), 0.0), 5.0);
	float day = daylight(p);
	vec3 sky = mix(vec3(0.5, 0.62, 0.78), vec3(0.15, 0.3, 0.6), max(dot(reflect(-V, n), up), 0.0)) * day * 1.1;

	// Foam on rapids, falls and the leading edge of a flood.
	float fn = texture(foam_noise, uv * 1.7 - fo * ph * 2.0).r * texture(foam_noise, uv * 0.9 + vec2(0.3) - fo * ph2 * 2.0).r;
	float rapids = smoothstep(1.4, 3.5, speed) + (1.0 - smoothstep(0.004, 0.03, w)) * 0.35;
	float foam = clamp(rapids * smoothstep(0.1, 0.35, fn * 1.7), 0.0, 1.0);
	// A lacy line of foam along the banks, where the current brushes the shore.
	float bank = 1.0 - smoothstep(0.006, 0.05, w);
	if (bank > 0.01 && dist < 160.0) {
		float lace = foam_lace(p * 1.4, TIME);
		foam = max(foam, bank * lace * (0.2 + 0.45 * smoothstep(0.1, 1.5, speed)));
	}

	// Feather the shoreline so puddles don't end in hard edges.
	float edge = smoothstep(0.004, 0.025, w) * smoothstep(0.0, 0.12, path + 0.05);

	ALBEDO = vec3(0.86, 0.88, 0.86) * foam;
	ROUGHNESS = mix(0.03, 0.7, foam);
	SPECULAR = 0.5 * (1.0 - foam);
	NORMAL = vn;
	EMISSION = mix(water + sky * fres, vec3(0.0), foam) + vec3(0.8) * foam * sky_ambient(p, up);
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
