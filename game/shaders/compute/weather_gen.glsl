#[compute]
#version 450
// Starting weather on the sphere: R = cloud coverage, G = cloud height (how towering), B = rain.
// Later the weather simulation updates this cubemap in place.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0, rgba8) uniform restrict writeonly imageCube weather_img;

layout(push_constant, std430) uniform Params {
	float size;
	float seed;
	float pad0;
	float pad1;
} p;

#include "common.glslinc"

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	int n = int(p.size);
	if (id.x >= n || id.y >= n) return;
	vec3 d = normalize(cube_dir(id.z, (vec2(id.xy) + 0.5) / p.size));
	vec3 o = vec3(p.seed * 3.3, p.seed * 1.7, p.seed * 5.9);
	vec3 w = vec3(fbm(d * 2.0 + o, 3), fbm(d * 2.0 + o + 7.7, 3), fbm(d * 2.0 + o + 3.1, 3));
	// Weather systems (a handful around the globe) with clusters of cumulus inside them.
	float systems = fbm(d * 1.4 + w * 1.1 + o, 5) * 0.5 + 0.5;
	// Streaky clusters: stretched along latitude like real weather bands.
	vec3 ds = vec3(d.x * 1.0, d.y * 2.2, d.z * 1.0);
	float clusters = fbm(ds * 4.5 + w * 0.9 + o * 2.0, 5) * 0.5 + 0.5;
	// Clear skies between a few large systems; inside them, cumulus clusters.
	float region = smoothstep(0.42, 0.68, systems);
	float cov = clamp(region * (0.45 + 0.75 * clusters) + clusters * 0.12 - 0.08, 0.0, 1.0);
	float height = clamp(fbm(d * 3.0 + o + 11.0, 3) * 0.6 + 0.5, 0.0, 1.0) * cov;
	imageStore(weather_img, id, vec4(cov, height, 0.0, 1.0));
}
