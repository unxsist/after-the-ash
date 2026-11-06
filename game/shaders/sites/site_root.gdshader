// Roots over the fallen god's head (site_head_roots.glb): pale, dead wood dusted with ash while it sleeps; dark living
// bark with moss once it wakes. Vertex colour R = how far along the root (0..1), G = phase.
// `life` (0..1) travels up each root from its base.
shader_type spatial;
render_mode cull_back, specular_schlick_ggx;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D bark_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D bark_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float life : hint_range(0.0, 1.0) = 0.0;
uniform vec4 dead_tint : source_color = vec4(0.70, 0.67, 0.62, 1.0);
uniform vec4 alive_tint : source_color = vec4(0.62, 0.50, 0.38, 1.0);

varying vec3 v_world;
varying float v_t;
varying float v_phase;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_t = COLOR.r;
	v_phase = COLOR.g;
}

void fragment() {
	vec2 uv = UV * vec2(1.0, 1.0);
	vec3 bark = texture(bark_tex, uv).rgb;
	float l = dot(bark, vec3(0.333));
	float k = smoothstep(v_t - 0.05, v_t + 0.05, life * 1.15);
	vec3 dead = (0.42 + l * 1.1) * dead_tint.rgb;
	vec3 alive = bark * alive_tint.rgb;
	vec3 col = mix(dead, alive, k);
	// moss in patches on the thick parts
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 up = normalize(v_world);
	vec3 mc = texture(moss_tex, UV * 0.8 + v_phase).rgb;
	float mm = smoothstep(0.32, 0.5, dot(mc, vec3(0.333)) + 0.3 * dot(wn, up) - v_t * 0.25) * k;
	col = mix(col, mc, mm);
	ALBEDO = col;
	NORMAL_MAP = texture(bark_normal, uv).rgb;
	ROUGHNESS = 0.92;
	EMISSION = ALBEDO * sky_ambient(v_world, wn) * 0.9;
}
