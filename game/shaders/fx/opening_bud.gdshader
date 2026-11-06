// The opening's bud (src/intro/opening_fx.gd, model art/blender/intro_bud.py): its vertex colours lit by the sun, a
// soft backlight through the thin leaves, and a green-gold glow (`glow`) as it opens.
shader_type spatial;
render_mode cull_disabled;

uniform float glow = 0.0;

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.55;
	BACKLIGHT = COLOR.rgb * 0.6;
	// Never black in shade (the planet's sky light is emission, which this material doesn't get), and the glow.
	EMISSION = COLOR.rgb * (0.12 + glow * 0.16) + vec3(1.0, 0.86, 0.5) * glow * 0.035;
}
