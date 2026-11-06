// Milestone 7 contract (the plan of milestone 7), owned by the dynamics part: the cover state on the
// terrain, sampled from WorldSim.cover_texture (r = marsh, g = roots, b = fertile burn scars, a = damp soil).
// terrain.gdshader includes this and calls apply_cover() once before writing ALBEDO (marked "M7 cover").
// Needs planet_light.gdshaderinc (planet_radius) included first. Everything here is named cover_*.
//   damp:  soaked soil darkens and loses its dusty matte (rain soaking in)
//   marsh: dark, wet moss and mud with a sheen of standing water between tussocks
//   roots: a fine web of pale-brown roots over the ground, a little rougher
//   scars: charred ground after a fire, fading as life returns
uniform samplerCube cover_map : filter_linear, repeat_disable;
uniform bool has_cover = false;

float cover_hash(vec3 q) {
	q = fract(q * 0.3183099 + 0.1);
	q *= 17.0;
	return fract(q.x * q.y * q.z * (q.x + q.y + q.z));
}

float cover_noise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(cover_hash(i), cover_hash(i + vec3(1, 0, 0)), f.x),
			mix(cover_hash(i + vec3(0, 1, 0)), cover_hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(cover_hash(i + vec3(0, 0, 1)), cover_hash(i + vec3(1, 0, 1)), f.x),
			mix(cover_hash(i + vec3(0, 1, 1)), cover_hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float cover_fbm(vec3 x) {
	return cover_noise(x) * 0.55 + cover_noise(x * 2.03 + 11.7) * 0.3 + cover_noise(x * 4.1 + 3.1) * 0.15;
}

void apply_cover(vec3 dir, float damp_scale, inout vec3 albedo, inout float rough, inout vec3 normal) {
	if (!has_cover) return;
	vec4 c = texture(cover_map, dir);
	if (c.r + c.g + c.b + c.a < 0.01) return;
	vec3 p = dir * planet_radius;   // meters on the ground (sea level is close enough for patterns)

	// Damp soil: darker and less matte, the soaked look after rain.
	// (M8 world: damp_scale from terrain.gdshader; damp isn't a film of water, so no satin shine: rougher than 0.55.)
	float damp = c.a * damp_scale * (0.85 + 0.3 * cover_noise(p * 0.35));
	albedo *= 1.0 - 0.32 * damp;
	rough = mix(rough, 0.72, damp * 0.6);

	// Marsh: olive moss tussocks and dark peaty mud, with a sheen of water in the low spots between them.
	float marsh = smoothstep(0.08, 0.6, c.r + (cover_fbm(p * 0.22) - 0.5) * 0.3);
	if (marsh > 0.001) {
		float tuft = cover_fbm(p * 0.9);
		float mossy = smoothstep(0.42, 0.62, tuft);
		vec3 moss = mix(vec3(0.085, 0.10, 0.045), vec3(0.15, 0.17, 0.07), cover_noise(p * 2.7));
		vec3 mud = vec3(0.06, 0.055, 0.045);
		vec3 marsh_col = mix(mud, moss, mossy);
		float sheen = (1.0 - mossy) * smoothstep(0.35, 0.8, c.r) * smoothstep(0.3, 0.55, cover_fbm(p * 0.4 + 5.0));
		albedo = mix(albedo, marsh_col, marsh * 0.9);
		albedo *= 1.0 - 0.35 * sheen * marsh;
		rough = mix(rough, mix(0.6, 0.06, sheen), marsh);
		normal = normalize(mix(normal, dir, marsh * mix(0.3, 0.9, sheen)));
	}

	// Roots: a branching web over the soil (thick roots every few meters, two finer crossed layers), pale bark
	// against dark earth. Full roots (Rootbind, root bridges) read as a woven mat from the player's height.
	float roots = smoothstep(0.1, 0.7, c.g);
	if (roots > 0.001) {
		float thick = 1.0 - abs(cover_fbm(p * 0.26 + 3.0) * 2.0 - 1.0);
		float a = 1.0 - abs(cover_fbm(p * 0.55) * 2.0 - 1.0);
		float b = 1.0 - abs(cover_fbm(p * 1.3 + 17.0) * 2.0 - 1.0);
		float mat = smoothstep(0.75, 1.0, c.g);
		float web = max(max(smoothstep(0.8 - 0.06 * mat, 0.95, thick), smoothstep(0.86 - 0.08 * mat, 0.97, a) * 0.85),
			smoothstep(0.9 - 0.1 * mat, 0.98, b) * 0.65);
		vec3 bark = mix(vec3(0.22, 0.16, 0.1), vec3(0.34, 0.26, 0.16), cover_noise(p * 3.0));
		albedo = mix(albedo, albedo * vec3(0.74, 0.66, 0.56), roots * (0.35 + 0.25 * mat));   // a darker, earthier ground
		albedo = mix(albedo, bark, web * roots * 0.9);
		rough = mix(rough, 0.8, web * roots);
	}

	// Burn scars: charcoal and ash, patchy, until life covers them again.
	float scar = c.b * smoothstep(0.25, 0.65, cover_fbm(p * 0.3 + 9.0) + c.b * 0.4);
	albedo = mix(albedo, vec3(0.045, 0.04, 0.036), scar * 0.8);
	rough = mix(rough, 0.92, scar);
}
