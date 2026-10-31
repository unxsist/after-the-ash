// Solid sprites with real alpha (lava spatter, pebbles, leaves and petals), lit by the planet's sun
// and sky with a rounded normal. Lava glows: the bright parts of the texture emit, cooling with age.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

#include "res://shaders/fx/fx_common.gdshaderinc"

uniform sampler2D tex : source_color, hint_default_transparent, filter_linear_mipmap, repeat_disable;
uniform vec2 frames = vec2(2.0, 2.0);
uniform int orient = 0;
uniform vec2 size_scale = vec2(1.0, 1.0);
uniform float lit_sun = 1.3;
uniform float lit_sky = 1.1;
// Emission of the hot (bright, warm) parts of the texture, times (1 - age)^cooling.
uniform vec3 hot_color : source_color = vec3(1.0, 0.45, 0.12);
uniform float hot_energy = 0.0;
uniform float cooling = 1.5;
// Crust darkening as lava cools (0 = none).
uniform float char_amount = 0.0;
uniform float min_pixels = 1.2;
uniform float soft_distance = 0.3;
uniform float intensity = 1.0;

varying vec3 v_world;
varying vec3 v_right;
varying vec3 v_up;
varying vec3 v_fwd;
varying vec2 v_cell;
varying float v_age;
varying float v_dim;
varying vec3 v_sun;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	float s = length(MODEL_MATRIX[0].xyz);
	vec3 r, u, f;
	fx_orient(orient, c, MODEL_MATRIX[1].xyz, INV_VIEW_MATRIX, CAMERA_POSITION_WORLD, INSTANCE_CUSTOM.x, r, u, f);
	v_right = r;
	v_up = u;
	v_fwd = f;
	float dist = length(CAMERA_POSITION_WORLD - c);
	float px = fx_pixel_size(dist, PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y) * min_pixels;
	vec2 sz = s * size_scale;
	vec2 grown = max(sz, vec2(px));
	v_dim = min(1.0, (sz.x * sz.y) / (grown.x * grown.y) * 1.5);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(vec4(v_right * grown.x, 0.0), vec4(v_up * grown.y, 0.0), vec4(v_fwd, 0.0), vec4(c, 1.0));
	v_world = c;
	v_cell = fx_cell(INSTANCE_CUSTOM.z, frames);
	v_age = INSTANCE_CUSTOM.y;
	v_sun = fx_sun(c) * lit_sun;
}

void fragment() {
	vec4 t = texture(tex, v_cell + clamp(UV, vec2(0.002), vec2(0.998)) / frames);
	vec2 q = UV * 2.0 - 1.0;
	vec3 nl = normalize(vec3(q.x, -q.y, 0.9));
	vec3 n = normalize(v_right * nl.x + v_up * nl.y + v_fwd * nl.z);
	float ndl = clamp((dot(n, sun_direction) + 0.3) / 1.3, 0.0, 1.0);
	vec3 light = v_sun * ndl + sky_ambient(v_world, n) * lit_sky;
	vec3 alb = t.rgb * COLOR.rgb;
	float heat = 0.0;
	if (hot_energy > 0.0) {
		// Hot = bright and warm in the painting (the glowing core, not the dark crust).
		float warm = clamp((t.r - t.b) * 1.6, 0.0, 1.0) * smoothstep(0.25, 0.85, t.r);
		heat = warm * pow(clamp(1.0 - v_age, 0.0, 1.0), cooling);
		alb = mix(alb, alb * vec3(0.18, 0.16, 0.15), char_amount * (1.0 - heat) * smoothstep(0.45, 0.85, v_age));
	}
	vec3 col = alb * light + hot_color * t.rgb * heat * hot_energy;
	float soft = fx_soft(texture(depth_texture, SCREEN_UV).r, SCREEN_UV, -VERTEX.z, INV_PROJECTION_MATRIX, soft_distance);
	ALBEDO = col;
	ALPHA = clamp(t.a * COLOR.a * v_dim * soft * intensity, 0.0, 1.0);
}
