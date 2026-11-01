// Eyes: the painted iris and pupil come from the face projection (UV2); a wet, glossy cornea with a
// small bright catchlight from the sky.
shader_type spatial;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform sampler2D face_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float catchlight : hint_range(0.0, 4.0) = 1.2;

void vertex() {
	hero_vertex_common(VERTEX, NORMAL, MODEL_MATRIX);
}

void fragment() {
	vec3 c = texture(face_tex, UV2).rgb;
	ALBEDO = c;
	ROUGHNESS = 0.05;
	SPECULAR = 0.7;
	EMISSION = hero_ambient(c, NORMAL, VIEW, INV_VIEW_MATRIX, 0.85) * 0.9;
	// A soft catchlight: the sky reflected near the top of the eye.
	vec3 r = reflect(-VIEW, NORMAL);
	vec3 rw = normalize((INV_VIEW_MATRIX * vec4(r, 0.0)).xyz);
	float sky = smoothstep(0.55, 0.95, dot(rw, normalize(v_world)));
	EMISSION += vec3(1.0, 0.97, 0.92) * sky * catchlight * (0.25 + 0.75 * daylight(v_world)) * 0.4;
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX);
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * ndl * shade / PI * 0.8;
	SPECULAR_LIGHT += LIGHT_COLOR * hero_ggx(NORMAL, LIGHT, VIEW, 0.06) * shade;
}
