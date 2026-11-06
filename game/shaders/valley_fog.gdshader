// Valley mist (Milestone 7 light): the density of a world-wide FogVolume (TimeOfDay builds it). Godot's
// volumetric fog lights it with the sun and the moon through their shadow maps, so low sun breaks through
// the trees in shafts. The mist hugs the ground and the water in the low land, fills the valleys around
// dawn, lingers thinly at night, burns off by mid-morning, and drifts and tears with the wind.
shader_type fog;

global uniform vec3 sun_direction;
global uniform vec3 moon_direction;
global uniform float planet_radius;
global uniform vec3 wind;
global uniform sampler3D cloud_shape : filter_linear, repeat_enable;

// Heights above sea level (PlanetData.height_texture).
uniform samplerCube height_map : filter_linear;
// Extinction per meter at the heart of the mist.
uniform float density = 0.036;  // (M8 world: from 0.05: at dawn the near land drowned in lilac milk)
// Set every frame by TimeOfDay: the preset, the camera's altitude and the weather.
uniform float strength = 1.0;
// Land higher than this (meters above sea level) stays clear; the mist thins over `layer_soft` below it.
uniform float layer_top = 14.0;
uniform float layer_soft = 9.0;
// How thick the mist is above the ground (meters, e-folding).
uniform float hug = 4.5;
// Sky light the mist scatters in the shade (sun and moon light come from Godot's lights).
uniform float ambient = 1.4;

void fog() {
	vec3 p = WORLD_POSITION;
	float r = length(p);
	vec3 up = p / r;
	float alt = r - planet_radius;
	float ground = max(texture(height_map, up).r, 0.0);
	float above = alt - ground;
	float e = dot(up, sun_direction);
	// The sun rises where it moves toward the zenith: the morning side of the planet.
	float rising = dot(up, normalize(vec3(-sun_direction.z, 0.0, sun_direction.x) + vec3(1e-5)));
	float dawn = smoothstep(-0.32, -0.04, e) * (1.0 - smoothstep(0.14, 0.42, e)) * smoothstep(-0.15, 0.3, rising);
	float night = (1.0 - smoothstep(-0.25, 0.02, e)) * 0.2;
	float amount = max(dawn, night);
	float layer = 1.0 - smoothstep(layer_top - layer_soft, layer_top, ground + above * 0.5);
	float hugging = exp(-max(above, 0.0) / hug) * step(-0.5, above);
	// Two octaves of the cloud noise, drifting with the wind: banks and tears instead of a flat sheet.
	vec3 drift = wind * TIME * 0.35;
	float n = texture(cloud_shape, p * 0.011 - drift * 0.011).r;
	float n2 = texture(cloud_shape, p * 0.043 - drift * 0.03 + vec3(0.37)).g;
	float banks = smoothstep(0.28, 0.8, n * 0.75 + n2 * 0.4);
	// (Thin over open water: mist belongs in the valleys, and a lit sheet over the sea washes out the whole view.)
	// (M8 world: from 0.3: seen at the grazing angle of a far sea, a 4.5 m layer is hundreds of metres of mist, the flat
	// pale sheet over the water at dawn.)
	float over_land = mix(0.04, 1.0, smoothstep(0.0, 3.0, ground));
	float d = density * strength * amount * layer * hugging * banks * over_land;
	DENSITY = d;
	// Godot lights the fog with the sun wherever the sun's shadow map says so, and the planet itself never reaches
	// that map: the sunlit mist has to end at the day-night line by hand. Past it only the sky's light is left.
	ALBEDO = vec3(0.93, 0.95, 0.98) * smoothstep(-0.05, 0.03, e);
	// The sky's light in the shade: blue by day, rose at dawn, deep blue at night (as sky_ambient()).
	float day = smoothstep(-0.12, 0.35, e);
	float dusk = smoothstep(-0.22, 0.0, e) * (1.0 - smoothstep(0.02, 0.32, e));
	vec3 sky = mix(vec3(0.026, 0.038, 0.076), vec3(0.33, 0.42, 0.58), day) + vec3(0.44, 0.30, 0.38) * dusk * 0.55;
	sky += vec3(0.1, 0.135, 0.27) * smoothstep(-0.42, -0.14, e) * (1.0 - smoothstep(-0.08, 0.1, e));
	sky += vec3(0.044, 0.066, 0.122) * smoothstep(-0.1, 0.4, dot(up, moon_direction)) * (1.0 - day);
	EMISSION = sky * ambient;
}
