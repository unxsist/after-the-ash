// Rain veils: tall soft curtains hanging under a storm cloud, standing upright on the planet and
// turned toward the camera. Inside, a tiled rain-streak texture scrolls down, so from afar the rain
// reads as grey shafts with falling texture, and up close the real streaks take over.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

#include "res://shaders/fx/fx_common.gdshaderinc"

// Soft shape mask (a density sheet, one random cell per veil) and the rain streak strip.
uniform sampler2D mask_tex : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform vec2 mask_frames = vec2(2.0, 2.0);
uniform sampler2D streak_tex : hint_default_black, filter_linear_mipmap, repeat_enable;
// Streak tiles across and along the veil, and fall speed in tiles per second.
uniform vec2 streak_tiles = vec2(3.0, 2.0);
uniform float fall_speed = 0.9;
uniform float width_scale = 1.0;
// Height in metres, from the particle (on the ground) up.
uniform float height = 60.0;
uniform vec3 albedo : source_color = vec3(0.72, 0.76, 0.82);
uniform float opacity = 0.25;
uniform float streak_amount = 0.6;
uniform float soft_distance = 6.0;
uniform float intensity = 1.0;

varying vec3 v_world;
varying vec2 v_cell;
varying float v_rand;
varying float v_fade;

void vertex() {
	vec3 c = MODEL_MATRIX[3].xyz;
	float s = length(MODEL_MATRIX[0].xyz);
	vec3 r, u, f;
	fx_orient(3, c, vec3(0.0), INV_VIEW_MATRIX, CAMERA_POSITION_WORLD, 0.0, r, u, f);
	vec2 sz = vec2(s * width_scale, height);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(vec4(r * sz.x, 0.0), vec4(u * sz.y, 0.0), vec4(f, 0.0), vec4(c + u * sz.y * 0.5, 1.0));
	v_world = c;
	v_cell = fx_cell(INSTANCE_CUSTOM.z, mask_frames);
	v_rand = fx_rand(INSTANCE_CUSTOM.z, mask_frames);
	float d = length(CAMERA_POSITION_WORLD - c);
	v_fade = smoothstep(sz.x * 0.2, sz.x * 0.8, d);
}

void fragment() {
	// A soft-edged curtain, broken up by a stretched puff from the mask sheet; it thins toward the
	// cloud base at the top and reaches the ground at the bottom.
	float m = texture(mask_tex, v_cell + clamp(UV, vec2(0.002), vec2(0.998)) / mask_frames).r;
	float edge = smoothstep(0.0, 0.35, UV.x) * smoothstep(1.0, 0.65, UV.x);
	float vert = smoothstep(0.0, 0.3, UV.y) * smoothstep(1.0, 0.97, UV.y);
	m = edge * vert * mix(1.0, smoothstep(0.0, 0.6, m), 0.6);
	// The streak sheet has its drops at the top (it points along the motion), so flip it to fall.
	vec2 st = vec2(UV.x, 1.0 - UV.y) * streak_tiles + vec2(v_rand * 7.0, TIME * fall_speed + v_rand * 3.0);
	float streak = texture(streak_tex, st).r;
	streak += texture(streak_tex, st * vec2(1.7, 1.3) + vec2(0.37, TIME * fall_speed * 0.4)).r * 0.6;
	float dens = m * mix(1.0, 0.4 + streak * 1.4, streak_amount);
	vec3 up = normalize(v_world);
	vec3 light = fx_sun(v_world) * 0.9 + sky_ambient(v_world, up) * 1.25;
	float soft = fx_soft(texture(depth_texture, SCREEN_UV).r, SCREEN_UV, -VERTEX.z, INV_PROJECTION_MATRIX, soft_distance);
	ALBEDO = albedo * light;
	ALPHA = clamp(dens * opacity * COLOR.a * intensity * soft * v_fade, 0.0, 1.0);
}
