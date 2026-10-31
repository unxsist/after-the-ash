#[compute]
#version 450
// Tileable 3D noise for the clouds (after Schneider, "The real-time volumetric cloudscapes of Horizon
// Zero Dawn"). The shape texture holds Perlin-Worley in R and Worley at rising frequencies in GBA;
// the detail texture holds three Worley octaves in RGB.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 8) in;
layout(set = 0, binding = 0, rgba8) uniform restrict writeonly image3D out_img;

layout(push_constant, std430) uniform Params {
	float size;
	float base_freq;
	float is_detail;
	float pad;
} p;

vec3 hash33(vec3 p3) {
	p3 = fract(p3 * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yxz + 33.33);
	return fract((p3.xxy + p3.yxx) * p3.zyx);
}

// Worley (inverted, so cells are bright blobs), tiling with period `freq` over [0, 1).
float worley(vec3 uvw, float freq) {
	vec3 q = uvw * freq;
	vec3 id = floor(q);
	vec3 f = fract(q);
	float d = 1.0;
	for (int z = -1; z <= 1; z++)
	for (int y = -1; y <= 1; y++)
	for (int x = -1; x <= 1; x++) {
		vec3 o = vec3(x, y, z);
		vec3 c = mod(id + o, freq);
		vec3 pt = o + hash33(c * 1.17 + 3.1) - f;
		d = min(d, dot(pt, pt));
	}
	return 1.0 - sqrt(d);
}

// Tileable gradient noise in [-1, 1].
vec3 grad(vec3 c, float freq) {
	return normalize(hash33(mod(c, freq) * 0.73 + 11.0) * 2.0 - 1.0);
}
float perlin(vec3 uvw, float freq) {
	vec3 q = uvw * freq;
	vec3 i = floor(q);
	vec3 f = fract(q);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float n000 = dot(grad(i + vec3(0, 0, 0), freq), f - vec3(0, 0, 0));
	float n100 = dot(grad(i + vec3(1, 0, 0), freq), f - vec3(1, 0, 0));
	float n010 = dot(grad(i + vec3(0, 1, 0), freq), f - vec3(0, 1, 0));
	float n110 = dot(grad(i + vec3(1, 1, 0), freq), f - vec3(1, 1, 0));
	float n001 = dot(grad(i + vec3(0, 0, 1), freq), f - vec3(0, 0, 1));
	float n101 = dot(grad(i + vec3(1, 0, 1), freq), f - vec3(1, 0, 1));
	float n011 = dot(grad(i + vec3(0, 1, 1), freq), f - vec3(0, 1, 1));
	float n111 = dot(grad(i + vec3(1, 1, 1), freq), f - vec3(1, 1, 1));
	return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y), mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z);
}

float worley_fbm(vec3 uvw, float freq) {
	return worley(uvw, freq) * 0.625 + worley(uvw, freq * 2.0) * 0.25 + worley(uvw, freq * 4.0) * 0.125;
}

float remap(float v, float a, float b, float c, float d) {
	return c + (v - a) / (b - a) * (d - c);
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, ivec3(int(p.size))))) return;
	vec3 uvw = (vec3(id) + 0.5) / p.size;
	float f = p.base_freq;
	vec4 o;
	if (p.is_detail > 0.5) {
		o = vec4(worley_fbm(uvw, f), worley_fbm(uvw, f * 2.0), worley_fbm(uvw, f * 4.0), 1.0);
	} else {
		float pn = perlin(uvw, f) * 0.5 + perlin(uvw, f * 2.0) * 0.25 + perlin(uvw, f * 4.0) * 0.125;
		pn = clamp(pn * 0.9 + 0.5, 0.0, 1.0);
		float wf = worley_fbm(uvw, f);
		float pw = clamp(remap(pn, 0.0, 1.0, wf, 1.0), 0.0, 1.0);
		o = vec4(pw, worley_fbm(uvw, f * 2.0), worley_fbm(uvw, f * 4.0), worley_fbm(uvw, f * 8.0));
	}
	imageStore(out_img, id, o);
}
