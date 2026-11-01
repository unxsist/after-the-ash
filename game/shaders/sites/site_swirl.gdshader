// Motes that spiral up around the sacred site's column of light (a particle process shader, local
// coordinates: Y = the site's up). Each mote starts on a ring, climbs, turns around the axis and
// drifts inward, then fades. Writes what fx_glow.gdshader reads: CUSTOM.x = rotation, .y = age as a
// fraction of the lifetime, .z = a random pick (flipbook cell), COLOR = tint and alpha; the
// transform's scale is the sprite size.
shader_type particles;

uniform float radius_min = 3.0;
uniform float radius_max = 14.0;
uniform float height_min = 0.0;
uniform float height_max = 4.0;
uniform float rise_speed = 2.5;       // m/s, randomized
uniform float turn_speed = 0.35;      // radians per second at radius 1 (slower further out)
uniform float inward = 0.18;          // fraction of the radius lost over a life
uniform float size_min = 0.12;
uniform float size_max = 0.38;
uniform vec4 tint : source_color = vec4(1.0, 0.85, 0.55, 1.0);

float hash(uint n) {
	n = (n << 13u) ^ n;
	n = n * (n * n * 15731u + 789221u) + 1376312589u;
	return float(n & 0x7fffffffu) / float(0x7fffffff);
}

void start() {
	if (RESTART_ROT_SCALE || RESTART_POSITION) {
		uint s = RANDOM_SEED + INDEX * 7919u;
		CUSTOM = vec4(hash(s) * 6.2832, 0.0, hash(s + 1u), hash(s + 2u));
	}
	if (RESTART_COLOR) {
		COLOR = vec4(tint.rgb, 0.0);
	}
}

void process() {
	float age = CUSTOM.y * LIFETIME + DELTA;
	float f = clamp(age / LIFETIME, 0.0, 1.0);
	CUSTOM.y = f;
	float r0 = mix(radius_min, radius_max, sqrt(CUSTOM.w));
	float r = r0 * (1.0 - inward * f);
	float h0 = mix(height_min, height_max, fract(CUSTOM.z * 13.7));
	float speed = rise_speed * (0.6 + 0.8 * fract(CUSTOM.z * 7.3));
	float ang = CUSTOM.x + age * turn_speed * (1.0 + 4.0 / max(r, 0.5));
	vec3 pos = vec3(cos(ang) * r, h0 + speed * age + sin(age * 1.7 + CUSTOM.x) * 0.3, sin(ang) * r);
	float s = mix(size_min, size_max, fract(CUSTOM.z * 3.1));
	float twinkle = 0.7 + 0.3 * sin(age * 6.0 + CUSTOM.x * 4.0);
	COLOR = vec4(tint.rgb, smoothstep(0.0, 0.12, f) * (1.0 - smoothstep(0.65, 1.0, f)) * twinkle * tint.a);
	TRANSFORM = mat4(vec4(s, 0.0, 0.0, 0.0), vec4(0.0, s, 0.0, 0.0), vec4(0.0, 0.0, s, 0.0), vec4(pos, 1.0));
	if (age > LIFETIME) {
		ACTIVE = false;
	}
}
