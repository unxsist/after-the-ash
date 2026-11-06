// Space behind the planet: stars, a faint galactic band, the sun and the moon. The atmosphere pass
// (AtmosphereEffect) later dims this by the air's transmittance and adds the scattered sky light.
shader_type sky;

global uniform vec3 sun_direction;
global uniform vec3 moon_direction;
global uniform float planet_radius;
global uniform float atmosphere_height;
// M8 integration: how far a lens zooms in (1 = a game view). Stars stay points through a telephoto lens.
global uniform float sky_zoom;

uniform float star_brightness = 0.85;
uniform vec3 galaxy_normal = vec3(0.35, 0.82, 0.45);
// Painted backdrops (GPT image, see art/tools/space_tools.py).
uniform sampler2D galaxy_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D nebula_a : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D nebula_b : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D nebula_c : source_color, filter_linear_mipmap, repeat_disable;
uniform float galaxy_brightness = 0.32;
uniform float nebula_brightness = 0.2;
// Latitude (radians) covered by the band image from its top to its bottom edge.
uniform float galaxy_width = 1.1;
// M8 integration: the moon's face (GPT image: an even, flat-lit albedo disc filling the square).
uniform sampler2D moon_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float moon_exposure = 1.75;
uniform float moon_relief = 2.2;

// A painted image placed on the sky: centred on `c`, `size` = angular half-width (radians).
vec3 sky_decal(sampler2D tex, vec3 dir, vec3 c, float size, float spin) {
	float cosang = dot(dir, c);
	if (cosang <= cos(size * 1.5)) return vec3(0.0);
	vec3 t = normalize(cross(c, abs(c.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 b = cross(c, t);
	vec2 q = vec2(dot(dir, t), dot(dir, b)) / cosang / tan(size);
	q = mat2(vec2(cos(spin), sin(spin)), vec2(-sin(spin), cos(spin))) * q;
	vec2 uv = q * 0.5 + 0.5;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) return vec3(0.0);
	return texture(tex, uv).rgb;
}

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

	// Galactic band: the painted band wrapped around a great circle, three tiles around the sky.
	vec3 gn = normalize(galaxy_normal);
	vec3 gx = normalize(cross(gn, vec3(0.0, 0.0, 1.0)));
	vec3 gy = cross(gn, gx);
	float lat = asin(clamp(dot(dir, gn), -1.0, 1.0));
	float lon = atan(dot(dir, gy), dot(dir, gx));
	vec2 guv = vec2(lon / TAU * 3.0, 0.5 - lat / galaxy_width);
	float band = exp(-pow(lat / 0.22, 2.0));
	if (abs(lat) < galaxy_width * 0.5) {
		col += texture(galaxy_tex, guv).rgb * galaxy_brightness;
	}
	col += sky_decal(nebula_a, dir, normalize(vec3(-0.6, 0.35, 0.72)), 0.42, 0.4) * nebula_brightness;
	col += sky_decal(nebula_b, dir, normalize(vec3(0.75, -0.2, -0.62)), 0.36, 1.9) * nebula_brightness;
	col += sky_decal(nebula_c, dir, normalize(vec3(-0.2, -0.85, -0.45)), 0.3, 3.1) * nebula_brightness * 0.8;

	float star_k = 1.0 / max(sky_zoom, 1.0);
	vec3 stars = star_layer(dir, 70.0, 0.035, 0.09 * star_k) + star_layer(dir, 160.0, 0.025 + band * 0.07, 0.11 * star_k) * 0.5;
	col += stars * star_brightness * (0.7 + band * 0.6);
	// Inside a sunlit atmosphere the sky outshines the stars and the galaxy.
	float alt = length(POSITION) - planet_radius;
	float inside = 1.0 - smoothstep(atmosphere_height * 0.6, atmosphere_height * 1.4, alt);
	// (The first stars come out once the sun is well below the horizon.)
	float day = smoothstep(-0.3, -0.03, dot(normalize(POSITION), sun_direction));
	col *= 1.0 - inside * day;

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
		vec2 muv = q * 0.497 + 0.5;
		vec3 albedo = texture(moon_tex, muv).rgb;
		// Relief from its own markings, and a gibbous light (the true phase, about 150 degrees from the sun, is nearly
		// full and flat): the craters stand out toward the terminator.
		const float MOON_STEP = 1.5 / 1024.0;
		const vec3 LUM = vec3(0.3, 0.59, 0.11);
		float hx = dot(texture(moon_tex, muv + vec2(MOON_STEP, 0.0)).rgb - texture(moon_tex, muv - vec2(MOON_STEP, 0.0)).rgb, LUM);
		float hy = dot(texture(moon_tex, muv + vec2(0.0, MOON_STEP)).rgb - texture(moon_tex, muv - vec2(0.0, MOON_STEP)).rgb, LUM);
		nrm = normalize(nrm - (t * hx + b * hy) * moon_relief);
		float lit = max(dot(nrm, normalize(sun_direction + m * 0.6)), 0.0);
		float edge = smoothstep(1.0, 0.985, length(q));
		col = mix(col, albedo * (pow(lit, 0.85) * moon_exposure + 0.012), edge);
	}

	COLOR = col;
}
