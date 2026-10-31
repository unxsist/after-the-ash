// Lit volumetric puffs (smoke, volcanic ash, steam, dust, mist). The texture is a white-on-black
// density sheet; lighting is done here with a normal from the density gradient, so puffs follow the
// sun: sunlit by day, warm at dusk, dim blue at night, and glowing from below over lava.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

#include "res://shaders/fx/fx_common.gdshaderinc"

uniform sampler2D puff_tex : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform vec2 frames = vec2(2.0, 2.0);
uniform float density_gamma = 1.0;
uniform float opacity = 1.0;
// How much a puff thins from its edges as it ages (0 = it only fades as a whole).
uniform float erode = 0.5;
uniform float bump = 3.0;

// Colour high up, and near the source (`origin`, rising along `axis`) over the first `base_height` m.
uniform vec3 albedo : source_color = vec3(0.8);
uniform vec3 albedo_base : source_color = vec3(0.8);
uniform float base_height = 20.0;
uniform vec3 origin = vec3(0.0, 400.0, 0.0);
uniform vec3 axis = vec3(0.0, 1.0, 0.0);
// A column-scale normal (outward from the axis) mixed into the puff normal, so a whole plume reads
// as one lit volume with a sunny and a shadow side.
uniform float column = 0.0;

uniform float sun_strength = 1.4;
uniform float sun_wrap = 0.5;
// Silver lining when the sun is behind thin vapour.
uniform float forward_scatter = 0.4;
uniform float ambient = 1.1;
// Light from below (lava): colour times energy, falling off over `glow_height` m above the origin.
uniform vec3 glow_color : source_color = vec3(1.0, 0.4, 0.1);
uniform float glow_energy = 0.0;
uniform float glow_height = 20.0;

uniform float soft_distance = 3.0;
// Particles also fade when the camera gets inside them.
uniform float near_fade = 1.0;
uniform float intensity = 1.0;

varying vec3 v_world;
varying vec3 v_right;
varying vec3 v_up;
varying vec3 v_fwd;
varying vec2 v_cell;
varying float v_age;
varying float v_rand;
varying float v_fade;
varying vec3 v_sun;

void vertex() {
	float a = INSTANCE_CUSTOM.x;
	vec3 r = INV_VIEW_MATRIX[0].xyz;
	vec3 u = INV_VIEW_MATRIX[1].xyz;
	v_right = r * cos(a) + u * sin(a);
	v_up = -r * sin(a) + u * cos(a);
	v_fwd = INV_VIEW_MATRIX[2].xyz;
	float s = length(MODEL_MATRIX[0].xyz);
	vec3 c = MODEL_MATRIX[3].xyz;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(vec4(v_right * s, 0.0), vec4(v_up * s, 0.0), vec4(v_fwd * s, 0.0), vec4(c, 1.0));
	v_world = c;
	v_cell = fx_cell(INSTANCE_CUSTOM.z, frames);
	v_rand = fx_rand(INSTANCE_CUSTOM.z, frames);
	v_age = INSTANCE_CUSTOM.y;
	float d = length(CAMERA_POSITION_WORLD - c);
	v_fade = smoothstep(s * 0.25 * near_fade, s * 0.9 * near_fade + 0.5, d);
	v_sun = fx_sun(c) * sun_strength;
}

float dens_at(vec2 uv) {
	vec2 st = v_cell + clamp(uv, vec2(0.002), vec2(0.998)) / frames;
	return pow(texture(puff_tex, st).r, density_gamma);
}

void fragment() {
	float d = dens_at(UV);
	// Thin from the edges as the puff ages, rather than fading uniformly.
	float th = erode * v_age * v_age;
	float dens = clamp((d - th) / max(1.0 - th, 0.05), 0.0, 1.0);

	// Normal: a sphere bulging toward the camera, roughened by the density gradient.
	float e = 0.012;
	float dx = dens_at(UV + vec2(e, 0.0)) - dens_at(UV - vec2(e, 0.0));
	float dy = dens_at(UV + vec2(0.0, e)) - dens_at(UV - vec2(0.0, e));
	vec2 q = UV * 2.0 - 1.0;
	vec3 nl = normalize(vec3(q.x * 0.9 - dx * bump, -q.y * 0.9 + dy * bump, 0.55 + d));
	vec3 n = normalize(v_right * nl.x + v_up * nl.y + v_fwd * nl.z);
	vec3 rel = v_world - origin;
	vec3 radial = rel - axis * dot(rel, axis);
	if (column > 0.0 && dot(radial, radial) > 0.01) {
		// Outward from the plume's axis, with the puff's own bulge on top.
		vec3 col_n = normalize(normalize(radial) * 0.85 + v_fwd * 0.35 + axis * 0.25);
		n = normalize(mix(n, normalize(col_n + (n - v_fwd) * 0.6), column));
	}

	vec3 L = sun_direction;
	float ndl = clamp((dot(n, L) + sun_wrap) / (1.0 + sun_wrap), 0.0, 1.0);
	vec3 V = normalize(CAMERA_POSITION_WORLD - v_world);
	float fs = pow(clamp(dot(-V, L), 0.0, 1.0), 5.0) * (1.0 - dens * 0.8);
	vec3 sun = v_sun * (ndl * (0.55 + 0.45 * d) + forward_scatter * fs * 2.0);
	vec3 amb = sky_ambient(v_world, n) * ambient * (0.75 + 0.25 * d);

	float h = dot(rel, axis);
	vec3 alb = mix(albedo_base, albedo, smoothstep(0.0, base_height, h)) * COLOR.rgb;
	vec3 col = alb * (sun + amb);
	// Lava light from below; daylight mostly drowns it out.
	float glow = glow_energy * exp(-length(rel) / glow_height) * (1.0 - 0.7 * daylight(v_world));
	col = mix(col, col * 0.4, clamp(glow, 0.0, 1.0)) + glow_color * glow * (0.35 + 0.65 * (1.0 - nl.z * 0.5));

	float soft = fx_soft(texture(depth_texture, SCREEN_UV).r, SCREEN_UV, -VERTEX.z, INV_PROJECTION_MATRIX, soft_distance);
	ALBEDO = col;
	ALPHA = clamp(dens * COLOR.a * opacity * intensity * soft * v_fade, 0.0, 1.0);
}
