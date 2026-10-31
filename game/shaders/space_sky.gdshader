// Space behind the planet: stars, a faint galactic band, the sun and the moon. The atmosphere pass
// (AtmosphereEffect) later dims this by the air's transmittance and adds the scattered sky light.
shader_type sky;

global uniform vec3 sun_direction;
global uniform vec3 moon_direction;
global uniform float planet_radius;
global uniform float atmosphere_height;

uniform float star_brightness = 0.85;
uniform vec3 galaxy_normal = vec3(0.35, 0.82, 0.45);

float hash13(vec3 p3) {
	p3 = fract(p3 * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}
vec3 hash33(vec3 p3) {
	p3 = fract(p3 * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yxz + 33.33);
	return fract((p3.xxy + p3.yxx) * p3.zyx);
}
float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash13(i), hash13(i + vec3(1, 0, 0)), f.x), mix(hash13(i + vec3(0, 1, 0)), hash13(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash13(i + vec3(0, 0, 1)), hash13(i + vec3(1, 0, 1)), f.x), mix(hash13(i + vec3(0, 1, 1)), hash13(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
float fbm(vec3 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		s += vnoise(p) * a;
		p *= 2.1;
		a *= 0.5;
	}
	return s;
}

// One layer of stars: a jittered point per grid cell on the direction sphere.
vec3 star_layer(vec3 dir, float scale, float density, float size) {
	vec3 p = dir * scale;
	vec3 cell = floor(p);
	vec3 col = vec3(0.0);
	for (int z = -1; z <= 1; z++)
	for (int y = -1; y <= 1; y++)
	for (int x = -1; x <= 1; x++) {
		vec3 c = cell + vec3(float(x), float(y), float(z));
		float present = step(1.0 - density, hash13(c + 11.3));
		if (present < 0.5) continue;
		vec3 pos = c + hash33(c);
		vec3 sdir = normalize(pos);
		float d = length(dir - sdir) * scale;
		float b = hash13(c + 3.7);
		float intensity = exp(-d * d / (size * size)) * (0.2 + pow(b, 6.0) * 4.0);
		float temp = hash13(c + 7.1);
		vec3 tint = mix(vec3(1.0, 0.75, 0.55), vec3(0.65, 0.78, 1.0), temp);
		tint = mix(tint, vec3(1.0), 0.5);
		col += tint * intensity;
	}
	return col;
}

void sky() {
	vec3 dir = EYEDIR;
	vec3 col = vec3(0.0);

	// Galactic band: a soft, dusty glow along a great circle with dark lanes.
	float band = exp(-pow(dot(dir, normalize(galaxy_normal)) / 0.22, 2.0));
	float dust = fbm(dir * 6.0);
	float lanes = smoothstep(0.35, 0.65, fbm(dir * 11.0 + 4.0));
	vec3 galaxy = mix(vec3(0.32, 0.30, 0.42), vec3(0.55, 0.42, 0.36), fbm(dir * 3.0 + 9.0));
	col += galaxy * band * dust * (1.0 - lanes * 0.7) * 0.05;
	// A faint, colored nebula haze elsewhere.
	col += vec3(0.20, 0.08, 0.22) * pow(fbm(dir * 2.2 + 20.0), 3.0) * 0.06;
	col += vec3(0.05, 0.12, 0.22) * pow(fbm(dir * 2.7 - 13.0), 3.0) * 0.05;

	vec3 stars = star_layer(dir, 70.0, 0.035, 0.09) + star_layer(dir, 160.0, 0.025 + band * 0.07, 0.11) * 0.5;
	col += stars * star_brightness * (0.7 + band * 0.6);
	// Inside a sunlit atmosphere the sky outshines the stars and the galaxy.
	float alt = length(POSITION) - planet_radius;
	float inside = 1.0 - smoothstep(atmosphere_height * 0.6, atmosphere_height * 1.4, alt);
	float day = smoothstep(-0.18, 0.12, dot(normalize(POSITION), sun_direction));
	col *= 1.0 - inside * day * 0.97;

	// The sun: a blinding disc with a soft corona (bloom does the rest).
	float sd = dot(dir, sun_direction);
	col += vec3(1.0, 0.95, 0.88) * smoothstep(0.99985, 0.99992, sd) * 400.0;
	col += vec3(1.0, 0.85, 0.65) * pow(max(sd, 0.0), 900.0) * 6.0;
	col += vec3(1.0, 0.8, 0.6) * pow(max(sd, 0.0), 60.0) * 0.12;

	// The moon: a cratered, sun-lit disc.
	vec3 m = normalize(moon_direction);
	float md = dot(dir, m);
	float moon_r = 0.0175;
	if (md > cos(moon_r)) {
		vec3 t = normalize(cross(m, vec3(0.0, 1.0, 0.0)));
		vec3 b = cross(m, t);
		vec2 q = vec2(dot(dir, t), dot(dir, b)) / sin(moon_r);
		float z = sqrt(max(1.0 - dot(q, q), 0.0));
		// The disc's visible side faces back toward the planet.
		vec3 nrm = normalize(t * q.x + b * q.y - m * z);
		float lit = max(dot(nrm, sun_direction), 0.0);
		float craters = 0.75 + 0.25 * fbm(vec3(q * 5.0, 1.0));
		float edge = smoothstep(1.0, 0.96, length(q));
		col = mix(col, vec3(0.95, 0.93, 0.9) * craters * (lit * 2.2 + 0.015), edge);
	}

	COLOR = col;
}
