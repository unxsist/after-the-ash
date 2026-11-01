// The ember: the faceted crystal between the staff's leaves, the circlet's spark and the glass beads
// in her braids. A hot core seen through the facets, a slow breathing glow and a faint flicker.
// Vertex blue = glow (1 = the crystal; beads are dimmer). `pulse` is raised by the heroine while
// casting.
shader_type spatial;
render_mode cull_back;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform vec4 core_color : source_color = vec4(1.0, 0.78, 0.38, 1.0);
uniform vec4 glow_color : source_color = vec4(1.0, 0.42, 0.1, 1.0);
uniform float energy : hint_range(0.0, 40.0) = 7.0;
uniform float pulse : hint_range(0.0, 4.0) = 0.0;
uniform vec4 spell_color : source_color = vec4(1.0, 0.55, 0.2, 1.0);

void vertex() {
	hero_vertex_common(VERTEX, NORMAL, MODEL_MATRIX);
}

void fragment() {
	float glow = COLOR.b * COLOR.b * COLOR.b;
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	// Facing facets show the hot core, grazing facets the deeper orange.
	vec3 c = mix(glow_color.rgb, core_color.rgb, pow(ndv, 1.5));
	float t = TIME;
	float breath = 0.82 + 0.12 * sin(t * 1.7 + v_world.x * 3.0) + 0.06 * sin(t * 7.3 + v_world.y * 11.0);
	vec3 spell = mix(c, spell_color.rgb * 1.2 + vec3(0.2), clamp(pulse * 0.6, 0.0, 0.85));
	ALBEDO = c * 0.35;
	ROUGHNESS = 0.12;
	SPECULAR = 0.8;
	EMISSION = spell * energy * glow * breath * (1.0 + pulse) + hero_ambient(ALBEDO, NORMAL, VIEW, INV_VIEW_MATRIX, 1.0) * 0.4;
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	DIFFUSE_LIGHT += LIGHT_COLOR * clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * shade / PI * 0.4;
	SPECULAR_LIGHT += LIGHT_COLOR * hero_ggx(NORMAL, LIGHT, VIEW, 0.1) * shade;
}
