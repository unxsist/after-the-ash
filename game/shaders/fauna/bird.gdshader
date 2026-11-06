// Flocking birds: a flapping grid cut to a feathered silhouette by birds_top.png (GPT image, a 2x2 atlas of species seen
// from above). Vertex colour A = how far out along the wing (0 body .. 1 tip).
// INSTANCE_CUSTOM: x = flap phase, y = flap speed (flaps per second), z = glide (0 = flapping, 1 = wings held out),
// w = species cell (0..3). Seen from below the plumage turns pale, as a bird's underside does.
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_disable;

varying vec3 v_world;
varying flat float v_cell;
varying float v_dist;

void vertex() {
	float w = COLOR.a;
	v_cell = INSTANCE_CUSTOM.w;
	float t = TIME * INSTANCE_CUSTOM.y * 6.283 + INSTANCE_CUSTOM.x * 6.283;
	float flap = mix(sin(t) * 0.72 + 0.08, 0.12 + 0.03 * sin(t * 0.21), INSTANCE_CUSTOM.z);
	// the tips lag the inner wing
	float lag = mix(sin(t - 0.9) * 0.55, 0.06, INSTANCE_CUSTOM.z);
	float x = VERTEX.x;
	float ax = abs(x);
	VERTEX.y += ax * sin(flap) + max(ax - 0.2, 0.0) * sin(lag) * 0.8;
	VERTEX.x = x * (1.0 - (1.0 - cos(flap)) * 0.5);
	// a little body bob against the wing stroke
	VERTEX.y -= sin(t) * 0.02 * (1.0 - INSTANCE_CUSTOM.z);
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_dist = length(v_world - CAMERA_POSITION_WORLD);
}

void fragment() {
	float c = floor(v_cell + 0.5);
	vec2 uv = (UV + vec2(mod(c, 2.0), floor(c * 0.5))) * 0.5;
	vec4 t = texture(atlas, uv);
	// far away the silhouette must not thin to nothing
	if (t.a < mix(0.45, 0.2, smoothstep(30.0, 120.0, v_dist))) {
		discard;
	}
	vec3 col = t.rgb;
	if (!FRONT_FACING) {
		float l = dot(col, vec3(0.3, 0.59, 0.11));
		col = mix(col, vec3(0.92, 0.9, 0.84) * (0.6 + 0.5 * l), 0.62);
	}
	ALBEDO = col;
	ROUGHNESS = 0.75;
	vec3 up = normalize(v_world);
	EMISSION = ALBEDO * sky_ambient(v_world, up) * 1.05;
	BACKLIGHT = ALBEDO * 0.35;
}
