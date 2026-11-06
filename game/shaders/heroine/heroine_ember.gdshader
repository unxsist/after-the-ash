// The ember: the faceted crystal between the staff's leaves and the circlet's spark. Each facet (flat
// shaded) catches the inner fire differently; the core shows through the facets that face you; it
// breathes and flickers. By day it burns lower so it stays orange instead of washing out to white; at
// night it lights her (with the heroine's omni light and ember_pos). Vertex blue = glow (1 = crystal).
// `pulse` is raised by the heroine while casting, `spell_color` tints the flare.
shader_type spatial;
render_mode cull_back;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform vec4 core_color : source_color = vec4(1.0, 0.66, 0.24, 1.0);
uniform vec4 glow_color : source_color = vec4(0.95, 0.26, 0.03, 1.0);
uniform float energy : hint_range(0.0, 40.0) = 7.0;
uniform float day_energy : hint_range(0.0, 1.0) = 0.24;
uniform float pulse : hint_range(0.0, 4.0) = 0.0;
uniform vec4 spell_color : source_color = vec4(1.0, 0.55, 0.2, 1.0);

void vertex() {
	HERO_VERTEX_COMMON
}

float hash3(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}

void fragment() {
	float glow = COLOR.b * COLOR.b * COLOR.b;
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	// One random value per facet (the normal is constant across a flat facet).
	float facet = hash3(floor(normalize(v_world_normal) * 3.0 + 0.5));
	float core = pow(ndv, 2.2);
	// M8: a flame inside the stone: a hot heart low in the crystal (UV.y = height), deep red toward the tips, each
	// facet looking in at a different depth, so the stone never reads as a flat peach shape.
	float flame = 1.0 - smoothstep(0.08, 0.95, abs(UV.y - 0.38 + 0.04 * sin(TIME * 3.1 + facet * 6.0)) * 2.0);
	float heart = clamp(core * (0.4 + 0.75 * facet) * (0.25 + 0.95 * flame), 0.0, 1.0);
	vec3 c = mix(glow_color.rgb * mix(0.55, 1.0, facet), core_color.rgb, heart);
	c = mix(c, vec3(1.0, 0.8, 0.42), pow(heart, 3.0) * 0.55);
	float t = TIME;
	float breath = 0.80 + 0.12 * sin(t * 1.7 + v_world.x * 3.0) + 0.08 * sin(t * 7.3 + v_world.y * 11.0);
	vec3 spell = mix(c, spell_color.rgb * 1.2 + vec3(0.2), clamp(pulse * 0.6, 0.0, 0.85));
	float day = daylight(v_world);
	float e = energy * mix(1.0, day_energy, day) * (0.42 + 0.5 * facet + 0.45 * heart + 0.45 * flame);
	ALBEDO = c * 0.3;
	ROUGHNESS = 0.08;
	SPECULAR = 0.9;
	EMISSION = spell * e * glow * breath * (1.0 + pulse) + hero_ambient(ALBEDO, NORMAL, VIEW, INV_VIEW_MATRIX, 1.0) * 0.4;
	HERO_DISSOLVE
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	DIFFUSE_LIGHT += LIGHT_COLOR * clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * shade / PI * 0.4;
	SPECULAR_LIGHT += LIGHT_COLOR * hero_ggx(NORMAL, LIGHT, VIEW, 0.08, 0.1) * shade * 1.5;
}
