// Petals and motes of light rising from a villager who passes away (src/fx/fade_fx.gd), and the shimmer of
// an arrival. Particle billboards drawn from assets/textures/fx/petals.png, a 4x2 PREMULTIPLIED atlas: the
// top row holds petals (they cover what's behind them), the bottom row motes of pure light (alpha 0, so
// they add light). One material for both, so a burst is one draw call.
// Per particle: INSTANCE_CUSTOM.x = rotation, .z = atlas frame 0..1 (ParticleProcessMaterial); COLOR = the
// colour ramp (rgb tint, a = fade in and out).
shader_type spatial;
render_mode blend_premul_alpha, unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 mote_color : source_color = vec3(1.0, 0.8, 0.5);
uniform float mote_energy = 4.5;
uniform float petal_glow = 0.45;

varying flat float v_mote;

void vertex() {
	// face the camera, turned by the particle's rotation (the StandardMaterial3D particle billboard)
	mat4 mat_world = mat4(normalize(INV_VIEW_MATRIX[0]), normalize(INV_VIEW_MATRIX[1]), normalize(INV_VIEW_MATRIX[2]), MODEL_MATRIX[3]);
	float r = INSTANCE_CUSTOM.x;
	mat_world = mat_world * mat4(vec4(cos(r), -sin(r), 0.0, 0.0), vec4(sin(r), cos(r), 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * mat_world;
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
	float frame = clamp(floor(INSTANCE_CUSTOM.z * 8.0), 0.0, 7.0);
	UV = UV / vec2(4.0, 2.0) + vec2(mod(frame, 4.0) / 4.0, floor(frame / 4.0) / 2.0);
	v_mote = step(4.0, frame);
}

void fragment() {
	vec4 t = texture(atlas, UV);
	float a = COLOR.a;
	if (v_mote > 0.5) {
		ALBEDO = t.rgb * mote_color * COLOR.rgb * mote_energy * a;
		ALPHA = 0.0;
	} else {
		ALBEDO = t.rgb * mix(vec3(1.0), COLOR.rgb, 0.35) * (1.0 + petal_glow) * a;
		ALPHA = t.a * a;
	}
}
