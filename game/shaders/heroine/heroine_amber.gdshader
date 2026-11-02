// Amber beads (in her braids, on the staff's charm and the hood's cord): polished, translucent amber.
// Light seems to pool inside them (strongest on the side away from the light, like real amber), a hard
// glossy highlight, and a faint ember glimmer of their own at night. Vertex blue varies the shade.
shader_type spatial;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform vec4 amber : source_color = vec4(0.85, 0.42, 0.08, 1.0);
uniform vec4 deep : source_color = vec4(0.45, 0.14, 0.03, 1.0);
uniform float glimmer : hint_range(0.0, 4.0) = 0.6;

varying float v_shade;

void vertex() {
	VERTEX += hero_flutter(VERTEX, COLOR, MODEL_MATRIX, TIME);
	HERO_VERTEX_COMMON
}

void fragment() {
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	v_shade = COLOR.b;
	vec3 base = mix(deep.rgb, amber.rgb, 0.45 + 0.55 * COLOR.b);
	// Seen straight on, the light pooled inside; at the rim, the deeper colour.
	vec3 col = mix(base * 0.55, base, pow(ndv, 0.8));
	ALBEDO = col * 0.6;
	ROUGHNESS = 0.14;
	SPECULAR = 0.6;
	float night = 1.0 - daylight(v_world);
	float flick = 0.85 + 0.15 * sin(TIME * 2.3 + v_world.x * 31.0 + v_world.z * 17.0);
	EMISSION = hero_ambient(ALBEDO, NORMAL, VIEW, INV_VIEW_MATRIX, 1.0)
			+ base * pow(ndv, 2.0) * glimmer * (0.08 + 0.6 * night) * flick;
	HERO_DISSOLVE
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	float ndl = dot(NORMAL, LIGHT);
	DIFFUSE_LIGHT += LIGHT_COLOR * clamp(ndl, 0.0, 1.0) * shade / PI;
	// Light entering the bead glows on its far side.
	float through = clamp(-ndl * 0.6 + 0.4, 0.0, 1.0) * pow(clamp(dot(NORMAL, VIEW), 0.0, 1.0), 1.5);
	DIFFUSE_LIGHT += LIGHT_COLOR * vec3(1.0, 0.55, 0.18) * through * shade * 0.9 / PI;
	SPECULAR_LIGHT += LIGHT_COLOR * hero_ggx(NORMAL, LIGHT, VIEW, 0.12, 0.06) * shade * 2.0;
}
