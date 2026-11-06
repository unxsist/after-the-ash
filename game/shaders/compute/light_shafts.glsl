#[compute]
#version 450
// Light shafts: for every pixel, march toward the sun on screen through the sun-visibility mask written
// by the atmosphere pass, and add the gathered light. Mountains, the planet's limb and cloud gaps cast
// long beams (screen-space crepuscular rays).

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba16f, set = 0, binding = 0) uniform image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D shaft_tex;

layout(push_constant, std430) uniform Params {
	vec2 sun_uv;      // the sun's position on screen (may lie off screen)
	vec2 size;
	vec4 color;       // rgb = shaft colour * intensity, a = decay per sample
	float samples;
	float density;    // fraction of the way to the sun covered by the march
	float jitter_seed;
	float pad;
} p;

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= int(p.size.x) || px.y >= int(p.size.y)) return;
	vec2 uv = (vec2(px) + 0.5) / p.size;
	vec2 delta = (p.sun_uv - uv) * p.density / p.samples;
	float j = fract(52.9829189 * fract(0.06711056 * float(px.x) + 0.00583715 * float(px.y)) + p.jitter_seed);
	vec2 q = uv + delta * j;
	float decay = 1.0;
	float acc = 0.0;
	int n = int(p.samples);
	for (int i = 0; i < n; i++) {
		q += delta;
		if (any(lessThan(q, vec2(0.0))) || any(greaterThan(q, vec2(1.0)))) break;
		acc += max(textureLod(shaft_tex, q, 0.0).r, 0.0) * decay;
		decay *= p.color.a;
	}
	acc *= 2.6 / p.samples;
	// M8 world: the composite marks ground pixels negative. There the beams are fainter: over a dark hill at sunset an
	// additive beam read as a flat yellow wedge with a hard edge, and it washed the land's contrast out.
	float ground = textureLod(shaft_tex, uv, 0.0).r < -0.5 ? 0.3 : 1.0;
	vec4 c = imageLoad(color_image, px);
	c.rgb += p.color.rgb * acc * ground;
	imageStore(color_image, px, c);
}
