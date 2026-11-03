#[compute]
#version 450
// World generation (M7): fills the small closed pits the pre-erosion leaves behind (holes a few meters
// across and up to several meters deep, which swallowed every trickle of runoff). A land texel lower than
// every sample on a ring of `ring` texels around it rises to the lowest of them, at most `max_fill` meters.
// Run from small rings to larger ones; slopes, channels and basins wider than the largest ring stay as they
// are (those become ponds and lakes). Then, with ring 0, sink passes fill what is left of the small pits as
// the water sees them (4 neighbours). Ping-pongs between two height cubemaps; samples stay on the face.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, r32f) uniform restrict readonly imageCube src_img;
layout(set = 0, binding = 1, r32f) uniform restrict writeonly imageCube dst_img;

layout(push_constant, std430) uniform Params {
	float size;
	float ring;
	float max_fill;
	float pad;
} p;

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	int n = int(p.size);
	if (id.x >= n || id.y >= n) return;
	float h = imageLoad(src_img, id).r;
	if (p.ring < 0.5) {
		// Sink mode (repeated): a land texel lower than its 4 neighbours (the water's pipes) rises just above the
		// lowest of them, so small multi-texel pits fill up to their spill point one texel per pass.
		if (h > 0.3) {
			float m = 1e9;
			for (int k = 0; k < 4; k++) {
				ivec2 o = k == 0 ? ivec2(1, 0) : (k == 1 ? ivec2(-1, 0) : (k == 2 ? ivec2(0, 1) : ivec2(0, -1)));
				m = min(m, imageLoad(src_img, ivec3(clamp(id.xy + o, ivec2(0), ivec2(n - 1)), id.z)).r);
			}
			if (m > h) h = min(m + 0.003, h + p.max_fill);
		}
	} else if (h > 0.3) {
		float m = 1e9;
		for (int k = 0; k < 16; k++) {
			float a = float(k) * 0.3926991;
			ivec2 q = clamp(id.xy + ivec2(round(vec2(cos(a), sin(a)) * p.ring)), ivec2(0), ivec2(n - 1));
			m = min(m, imageLoad(src_img, ivec3(q, id.z)).r);
		}
		if (m > h) h = min(m, h + p.max_fill);
	}
	imageStore(dst_img, id, vec4(h));
}
