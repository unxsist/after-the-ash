// The opening's leaf (src/intro/opening_fx.gd): one leaf of the painted leaf sheet (assets/fx/leaves.png), drifting
// down into Liora's palm. `ash` drains it to a pale grey from a noise front; `burn` crumbles it from the edges inward
// behind a thin ember line. Unshaded (the painting carries its own light), scaled by `light`.
shader_type spatial;
render_mode cull_disabled, unshaded, depth_draw_opaque;

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
// The leaf's cell in the sheet: offset (xy) and size (zw) in UV.
uniform vec4 region = vec4(0.5, 0.0, 0.5, 0.5);
uniform sampler2D noise : filter_linear, repeat_enable;
uniform float ash : hint_range(0.0, 1.0) = 0.0;
uniform float burn : hint_range(0.0, 1.0) = 0.0;
uniform float light = 0.9;

void fragment() {
	vec4 c = texture(atlas, region.xy + UV * region.zw);
	float n = texture(noise, UV * 1.7).r;
	float lum = dot(c.rgb, vec3(0.3, 0.55, 0.15));
	vec3 grey = vec3(0.64, 0.62, 0.6) * (0.7 + 0.4 * lum);
	vec3 col = mix(c.rgb, grey, smoothstep(n * 0.6, n * 0.6 + 0.4, ash));
	// > 0 where it has crumbled away; the ember line runs just ahead of it.
	float front = burn * 1.2 - n;
	float ember = (1.0 - smoothstep(0.0, 0.07, -front)) * step(0.001, burn);
	ALBEDO = col * light + vec3(1.0, 0.45, 0.12) * ember * 2.5;
	ALPHA = c.a * step(front, 0.0);
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
