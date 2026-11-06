// The echo's hair: ribbons of light streaming back from its head (additive, two-sided).
// UV.y runs along a strand (0 at the root); vertex colour R = along, G = strand phase.
// Light flows outward along each strand (site_echo_wisps.png), the strands sway, fade toward their
// tips and burn away tip-first with the echo's `dissolve`.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D wisps : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform float intensity = 1.0;
uniform float dissolve : hint_range(0.0, 1.0) = 0.0;
uniform vec4 color : source_color = vec4(1.0, 0.9, 0.72, 1.0);
uniform vec4 tip_color : source_color = vec4(1.0, 0.74, 0.46, 1.0);
uniform float energy = 0.8;
uniform float flow_speed = 0.35;
uniform float sway = 1.6;

varying float v_t;
varying float v_phase;
varying vec3 v_world;

void vertex() {
	v_t = COLOR.r;
	v_phase = COLOR.g;
	float t = v_t;
	VERTEX += vec3(sin(TIME * 0.7 + t * 4.0 + v_phase * 6.28), 0.4 * sin(TIME * 0.5 + t * 3.0 + v_phase * 3.0),
			cos(TIME * 0.6 + t * 3.5 + v_phase * 5.0)) * sway * t * t;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float t = v_t;
	float across = 1.0 - abs(UV.x * 2.0 - 1.0);
	float flow = texture(wisps, vec2(UV.x * 0.35 + v_phase, t * 1.6 - TIME * flow_speed)).r;
	float flow2 = texture(wisps, vec2(UV.x * 0.2 + v_phase * 3.0, t * 0.7 - TIME * flow_speed * 0.6)).r;
	float body = smoothstep(0.0, 0.08, t) * (1.0 - smoothstep(0.55, 1.0, t)) * across * across;
	float burn = 1.0 - smoothstep(1.0 - dissolve * 1.3, 1.15 - dissolve * 1.3, t + flow * 0.15);
	vec3 col = mix(color.rgb, tip_color.rgb, t) * (0.25 + flow * 0.9 + flow2 * 0.4);
	// (the sky's veil dims what has no depth by day, so the strands need more light then)
	ALBEDO = col * body * burn * energy * intensity * mix(1.0, 3.2, daylight(v_world));
}
