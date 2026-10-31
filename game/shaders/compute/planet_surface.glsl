#[compute]
#version 450
// Paints the starting surface state: R = ash cover, G = life, B = moisture, A = ash crystals.
// Life starts only in a few oases (chosen on the CPU from the heights).

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, r32f) uniform restrict readonly imageCube height_img;
layout(set = 0, binding = 1, rgba8) uniform restrict writeonly imageCube surface_img;
layout(set = 0, binding = 3, r32f) uniform restrict readonly imageCube flow_img; // erosion discharge
layout(set = 0, binding = 2, std430) restrict readonly buffer Oases {
	vec4 oasis[]; // xyz = center direction, w = radius in radians
};

layout(push_constant, std430) uniform Params {
	float size;
	float seed;
	float oasis_count;
	float pad0;
} p;

#include "common.glslinc"

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	int n = int(p.size);
	if (id.x >= n || id.y >= n) return;
	vec2 st = (vec2(id.xy) + 0.5) / p.size;
	vec3 d = normalize(cube_dir(id.z, st));
	vec3 o = vec3(p.seed * 5.1, p.seed * 2.3, p.seed * 9.7);
	float h = imageLoad(height_img, id).r;

	// Local slope from neighbouring texels (clamped at face edges, good enough for painting).
	float hx = imageLoad(height_img, ivec3(min(id.x + 1, n - 1), id.y, id.z)).r - imageLoad(height_img, ivec3(max(id.x - 1, 0), id.y, id.z)).r;
	float hy = imageLoad(height_img, ivec3(id.x, min(id.y + 1, n - 1), id.z)).r - imageLoad(height_img, ivec3(id.x, max(id.y - 1, 0), id.z)).r;
	float texel_m = 3.14159 * 0.5 * 400.0 / p.size;
	float slope = length(vec2(hx, hy)) / (2.0 * texel_m);

	float life = 0.0;
	float wet = 0.0;
	float edge_noise = fbm(d * 9.0 + o, 4);
	for (int i = 0; i < int(p.oasis_count); i++) {
		vec4 c = oasis[i];
		float ang = acos(clamp(dot(d, c.xyz), -1.0, 1.0));
		float r = c.w * (0.8 + 0.45 * edge_noise);
		life = max(life, 1.0 - smoothstep(r * 0.45, r, ang));
		wet = max(wet, 1.0 - smoothstep(r * 0.3, r * 1.7, ang));
	}
	// Life clings to gentle, low, damp ground.
	life *= 1.0 - smoothstep(0.9, 1.9, slope);
	life *= 1.0 - smoothstep(28.0, 45.0, h);
	life *= smoothstep(0.2, 1.2, h);

	// Where the erosion water ran: dry riverbeds and damp valley floors.
	float flow = imageLoad(flow_img, id).r;
	float channel = smoothstep(0.4, 4.0, flow);
	float moisture = clamp(exp(-max(h, 0.0) / 12.0) * 0.35 + wet * 0.65 + channel * 0.6 + fbm(d * 4.0 + o, 3) * 0.12, 0.0, 1.0);
	// Life follows water out of the oases.
	life = max(life, channel * wet * 0.8 * (1.0 - smoothstep(0.9, 1.9, slope)));
	if (h < 0.0) moisture = 1.0;

	float ash = 1.0 - life;
	ash *= 1.0 - channel * 0.35; // old watercourses show through the ash
	ash *= 1.0 - 0.55 * smoothstep(0.7, 1.6, slope); // steep rock sheds its ash
	if (h < 0.0) ash *= 0.55;

	float crystal = smoothstep(0.45, 0.72, fbm(d * 6.0 + o * 1.7, 4)) * smoothstep(0.85, 1.0, ash) * smoothstep(1.0, 4.0, h);

	imageStore(surface_img, id, vec4(ash, life, moisture, crystal));
}
