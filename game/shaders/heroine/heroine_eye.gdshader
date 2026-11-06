// Eyes: an amber iris (heroine_iris.png, planar along the eye's axis) seen through the corneal bulge
// with a little parallax, a warm sclera darkening into the corners, the lids' occlusion (vertex green),
// a wet cornea with a sharp sun highlight and a catchlight from the sky. `blink` (0..1, set by the
// heroine) draws the upper lid down over the eyeball.
shader_type spatial;

#include "res://shaders/heroine/heroine_common.gdshaderinc"

uniform sampler2D iris_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float catchlight : hint_range(0.0, 4.0) = 1.6;
uniform float iris_depth : hint_range(0.0, 0.2) = 0.06;
uniform float iris_bright : hint_range(0.5, 2.0) = 1.25;
uniform float blink : hint_range(0.0, 1.0) = 0.0;
uniform float iris_saturation : hint_range(0.0, 1.5) = 0.82;
uniform vec4 lid_color : source_color = vec4(0.47, 0.30, 0.22, 1.0);
// Where the iris has turned to, in UV units (the heroine aims it at a nearby camera): +x = her right,
// -y = up.
uniform vec2 gaze = vec2(0.0);

varying float v_ao;
varying float v_lid;

void vertex() {
	HERO_VERTEX_COMMON
}

void fragment() {
	// Godot's UV.y grows downward: the top of the eye is at small y.
	vec2 c = UV - 0.5;
	vec2 ci = c - gaze;
	float r = length(ci);
	float iris = 1.0 - smoothstep(0.285, 0.31, r);
	vec2 vt = vec2(dot(VIEW, TANGENT), dot(VIEW, BINORMAL));
	vec2 uv = UV - gaze - vt * iris_depth * iris;
	vec3 col = texture(iris_tex, uv).rgb;
	col *= mix(0.8, iris_bright, iris);
	col = mix(mix(vec3(dot(col, vec3(0.3, 0.59, 0.11))), col, iris_saturation), col, 1.0 - iris);
	// The sclera: a soft warm off-white (never paper white), darker toward the corners.
	float corner = smoothstep(0.30, 0.70, abs(c.x));
	col = mix(col, col * vec3(0.74, 0.66, 0.62) * mix(0.9, 0.75, corner), 1.0 - iris);
	// The upper lid's shadow across the top of the eyeball.
	col *= mix(0.42, 1.0, smoothstep(0.15, 0.40, UV.y));
	float ao = COLOR.g;
	// The lid sweeping down: a gently curved edge with a dark lash line.
	float lid_y = mix(0.10, 0.80, blink) - 0.18 * c.x * c.x * (1.0 - blink);
	float lid = 1.0 - smoothstep(lid_y - 0.012, lid_y + 0.012, UV.y);
	lid *= step(0.001, blink);
	float lash = (1.0 - smoothstep(0.0, 0.05, abs(UV.y - lid_y))) * step(0.001, blink);
	// M8: the lid is skin: darker in its crease at the top, with soft shading across its curve.
	vec3 lid_col = lid_color.rgb * mix(0.62, 1.0, smoothstep(0.12, 0.42, UV.y)) * mix(1.0, 0.82, smoothstep(0.2, 0.55, abs(c.x)));
	col = mix(col, lid_col, lid);
	col *= 1.0 - lash * 0.85;
	v_lid = lid;
	v_ao = mix(ao, 1.0, lid * 0.6);
	ALBEDO = col;
	ROUGHNESS = mix(0.04, 0.6, lid);
	SPECULAR = mix(0.75, 0.3, lid);
	EMISSION = hero_ambient(col, NORMAL, VIEW, INV_VIEW_MATRIX, v_ao) * 0.95;
	// M8: the eyes' life: a soft catchlight high on the wet cornea, the bright sky above and behind the viewer, in view
	// space so it stays in the same place in both eyes; a broad dim sky sheen under it, and the ember's warm point at
	// night, so she never has dead eyes.
	vec3 rv = reflect(-VIEW, NORMAL);
	float day = daylight(v_world);
	float catch_main = smoothstep(0.972, 0.992, dot(rv, normalize(vec3(-0.28, 0.42, 0.86))));
	float catch_soft = smoothstep(0.86, 1.0, dot(rv, normalize(vec3(0.05, 0.62, 0.78))));
	vec3 catch_col = mix(vec3(0.34, 0.42, 0.62), vec3(1.0, 0.97, 0.92), day) * mix(0.35, 1.0, day);
	EMISSION += catch_col * (catch_main * catchlight + catch_soft * 0.06) * (1.0 - lid) * mix(0.25, 1.0, ao);
	HERO_DISSOLVE
}

void light() {
	float shade = hero_shade(ATTENUATION, LIGHT_IS_DIRECTIONAL, LIGHT, INV_VIEW_MATRIX) * mix(0.35, 1.0, v_ao);
	float ndl = clamp(dot(NORMAL, LIGHT) * 0.8 + 0.2, 0.0, 1.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * ndl * shade / PI * 0.85;
	SPECULAR_LIGHT += LIGHT_COLOR * hero_ggx(NORMAL, LIGHT, VIEW, mix(0.04, 0.55, v_lid), mix(0.3, 0.04, v_lid)) * shade * mix(1.6, 0.2, v_lid);
}
