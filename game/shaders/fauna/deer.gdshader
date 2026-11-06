// Deer on healed land. Short fur (deer_fur.png, GPT image, object-space triplanar) over colours painted here from the
// model's own shape: a tawny back, paler flanks, a white belly, rump and throat.
// Vertex colour: R = leg weight, G = neck and head weight, B = which diagonal pair of legs, A = ambient occlusion.
// INSTANCE_CUSTOM: x = walk phase (radians), y = walking (0..1), z = grazing (0..1), w = coat (0..1).
shader_type spatial;
render_mode cull_back;

#include "res://shaders/include/planet_light.gdshaderinc"

uniform sampler2D fur : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 coat_a : source_color = vec4(0.50, 0.38, 0.27, 1.0);
uniform vec4 coat_b : source_color = vec4(0.57, 0.43, 0.30, 1.0);
uniform vec4 pale : source_color = vec4(0.86, 0.80, 0.70, 1.0);

varying vec3 v_obj;
varying vec3 v_obj_n;
varying vec3 v_world;
varying float v_ao;
varying flat float v_coat;

void vertex() {
	v_obj = VERTEX;
	v_obj_n = NORMAL;
	v_ao = COLOR.a;
	v_coat = INSTANCE_CUSTOM.w;
	vec3 p = VERTEX;
	float phase = INSTANCE_CUSTOM.x + COLOR.b * 3.14159;
	float walk = INSTANCE_CUSTOM.y;
	// legs swing about the hip, and lift on the way forward (the nose is at -Z)
	float swing = sin(phase) * walk;
	p.z += swing * COLOR.r * 0.26;
	p.y += max(cos(phase), 0.0) * walk * COLOR.r * COLOR.r * 0.07;
	// a little sway of the body while it walks
	p.y += sin(phase * 2.0) * 0.012 * walk * (1.0 - COLOR.r);
	// the neck bows about its root; grazing, the head nearly touches the grass; idle, it breathes
	float graze = INSTANCE_CUSTOM.z;
	float g = COLOR.g;
	if (g > 0.0) {
		float ang = (graze * 1.42 + 0.03 * sin(TIME * 0.8 + v_coat * 9.0)) * smoothstep(0.0, 0.8, g);
		vec2 pivot = vec2(0.92, -0.5);
		vec2 q = vec2(p.y, p.z) - pivot;
		float c = cos(ang);
		float s = sin(ang);
		q = vec2(q.x * c + q.y * s, -q.x * s + q.y * c);
		p.y = q.x + pivot.x;
		p.z = q.y + pivot.y;
		// nibbling
		p.y += sin(TIME * 7.0 + v_coat * 20.0) * 0.006 * graze * g;
	}
	VERTEX = p;
	v_world = (MODEL_MATRIX * vec4(p, 1.0)).xyz;
}

void fragment() {
	vec3 n = normalize(v_obj_n);
	vec3 w = pow(abs(n), vec3(3.0));
	w /= w.x + w.y + w.z;
	vec3 q = v_obj * 4.6 + v_coat * 3.0;
	vec3 t = texture(fur, q.zy).rgb * w.x + texture(fur, q.xz).rgb * w.y + texture(fur, q.xy).rgb * w.z;
	vec3 coat = mix(coat_a.rgb, coat_b.rgb, v_coat);
	// darker along the spine, paler toward the belly
	float h = v_obj.y;
	vec3 col = mix(coat * 1.15, coat * 0.8, smoothstep(0.75, 1.05, h) * (1.0 - smoothstep(1.0, 1.2, h)));
	float belly = smoothstep(-0.05, -0.55, n.y) * smoothstep(0.75, 0.55, h);
	col = mix(col, pale.rgb, belly);
	// a fallow deer's dappled flanks: pale spots in loose rows, along the back and over the haunch
	vec3 sp = vec3(v_obj.x * 7.0, v_obj.y * 9.0, v_obj.z * 7.0);
	vec3 cell = floor(sp);
	vec3 fr = fract(sp) - 0.5;
	float rnd = fract(sin(dot(cell, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
	float spot = smoothstep(0.28, 0.2, length(fr + (rnd - 0.5) * 0.3)) * step(0.38, rnd);
	float dapple = spot * smoothstep(0.72, 0.86, h) * (1.0 - smoothstep(1.02, 1.12, h)) * step(-0.72, -abs(v_obj.z + 0.05));
	col = mix(col, pale.rgb, dapple * 0.72);
	// the white rump and tail, the pale throat and muzzle
	float rump = smoothstep(-0.62, -0.78, v_obj.z * -1.0) * smoothstep(0.6, 0.8, h);
	col = mix(col, pale.rgb, rump * 0.75);
	// (the nose is at -Z: object z is about -1 at the muzzle)
	float muzzle = smoothstep(0.98, 1.06, -v_obj.z);
	col = mix(col, pale.rgb * 0.8, muzzle * 0.7);
	col = mix(col, vec3(0.1), smoothstep(1.09, 1.125, -v_obj.z));
	// darker legs toward the hooves
	col *= mix(1.0, 0.72, smoothstep(0.42, 0.1, h));
	col = mix(col, vec3(0.08), smoothstep(0.075, 0.05, h));
	ALBEDO = col * t;
	ROUGHNESS = 0.82;
	AO = v_ao;
	AO_LIGHT_AFFECT = 0.5;
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	EMISSION = ALBEDO * sky_ambient(v_world, wn) * v_ao + ALBEDO * pow(1.0 - ndv, 3.0) * sky_ambient(v_world, wn) * 0.8;
}
