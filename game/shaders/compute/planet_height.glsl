#[compute]
#version 450
// Generates the starting terrain of a world: elevation in meters relative to sea level.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, r32f) uniform restrict writeonly imageCube height_img;

layout(push_constant, std430) uniform Params {
	float size;
	float seed;
	float land_bias;       // shifts the coastline: higher = more land
	float mountain_height; // meters
	float ocean_depth;     // meters
	float hill_height;     // meters
	float pad0;
	float pad1;
} p;

#include "common.glslinc"

// "Eroded" fBm (after Inigo Quilez): octaves are damped where the accumulated slope is steep, which
// leaves smooth valleys and sharp ridges, like terrain shaped by water.
float eroded(vec3 p, vec3 d, int octaves) {
	float sum = 0.0;
	float amp = 0.5;
	float norm = 0.0;
	vec3 slope = vec3(0.0);
	const float e = 0.01;
	for (int i = 0; i < octaves; i++) {
		float n = snoise(p);
		vec3 g = vec3(snoise(p + vec3(e, 0, 0)) - n, snoise(p + vec3(0, e, 0)) - n, snoise(p + vec3(0, 0, e)) - n) / e;
		g -= d * dot(g, d); // only the slope along the ground counts
		slope += g * amp;
		sum += amp * n / (1.0 + dot(slope, slope) * 0.6);
		norm += amp;
		p = p * 2.02 + vec3(13.1, 7.7, 3.3);
		amp *= 0.5;
	}
	return sum / norm;
}

float terrain_height(vec3 d) {
	vec3 o = vec3(p.seed * 13.17, p.seed * 7.31, p.seed * 3.71);
	vec3 q = d * 1.15 + o;
	// Domain warp makes the continents look carved rather than blobby.
	vec3 w = vec3(fbm(q + vec3(1.7, 9.2, 3.1), 3), fbm(q + vec3(8.3, 2.8, 5.5), 3), fbm(q + vec3(3.3, 7.1, 1.9), 3));
	float cont = fbm(q + 0.65 * w, 6) + p.land_bias;

	float h;
	if (cont >= 0.0) {
		float inland = smoothstep(0.0, 0.35, cont);
		// Rolling lowlands and hills everywhere on land.
		float hills = eroded(d * 4.0 + o + w * 0.3, d, 6) * 0.5 + 0.5;
		// Mountain ranges only in some interiors, following long ridgelines.
		float range = smoothstep(0.1, 0.38, cont) * smoothstep(-0.1, 0.4, fbm(d * 1.9 + o * 1.3, 3));
		float r = ridged(d * 2.6 + o + w * 0.4, 5);
		float er = eroded(d * 5.0 + o * 2.0, d, 7) * 0.5 + 0.5;
		float mountains = pow(r, 1.5) * (0.55 + 0.45 * er);
		h = 0.8 + 9.0 * inland
			+ p.hill_height * hills * smoothstep(0.0, 0.14, cont)
			+ p.mountain_height * mountains * range;
	} else {
		float shelf = 0.8 + cont * 40.0;
		h = mix(shelf, -p.ocean_depth, smoothstep(-0.04, -0.3, cont));
		h += fbm(d * 9.0 + o, 3) * 2.0 * smoothstep(-0.02, -0.15, cont);
	}
	// Fine relief everywhere so nothing is perfectly smooth.
	h += fbm(d * 42.0 + o, 3) * 0.5;
	return h;
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	int n = int(p.size);
	if (id.x >= n || id.y >= n) return;
	vec2 st = (vec2(id.xy) + 0.5) / p.size;
	vec3 d = normalize(cube_dir(id.z, st));
	imageStore(height_img, id, vec4(terrain_height(d)));
}
