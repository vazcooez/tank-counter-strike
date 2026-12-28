shader_type spatial;
uniform sampler2DArray layers : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ground_map : filter_nearest, repeat_disable;
uniform sampler2D noise : filter_linear_mipmap, repeat_enable;
uniform float map_size = 1000.0;
uniform vec3 viewer = vec3(0.0);
uniform float sight = 0.0;
varying vec3 world;

// ground type -> texture layer and tint: road grass mud shallow deep sand snow ice rock
const int LAYER[9] = {0, 1, 2, 2, 2, 3, 4, 4, 5};
const vec3 TINT[9] = {vec3(0.92,0.92,0.92), vec3(0.50,0.56,0.46), vec3(0.52,0.52,0.52), vec3(0.26,0.33,0.32), vec3(0.10,0.17,0.19), vec3(1.12,0.95,0.68), vec3(1.0,1.04,1.1), vec3(0.42,0.60,0.72), vec3(1.05,1.04,1.02)};
const float ROUGH[9] = {0.95, 0.97, 0.75, 0.16, 0.05, 0.95, 0.85, 0.12, 0.92};

void vertex() { world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	vec2 p = world.xz;
	float n1 = texture(noise, p / 23.0).r;
	float n2 = texture(noise, p / 140.0).r;
	vec2 wobble = vec2(n1, texture(noise, p / 19.0 + 0.4).r) - 0.5;
	vec2 g = clamp((p + wobble * 3.0) / map_size, 0.0, 1.0) * 512.0;
	vec2 b = floor(g);
	vec2 f = smoothstep(0.15, 0.85, g - b);
	vec3 col = vec3(0.0);
	float rough = 0.0;
	float water = 0.0;
	for (int i = 0; i < 4; i++) {
		vec2 o = vec2(float(i & 1), float(i >> 1));
		float w = mix(1.0 - f.x, f.x, o.x) * mix(1.0 - f.y, f.y, o.y);
		int id = int(texelFetch(ground_map, ivec2(min(b + o, vec2(512.0))), 0).r * 255.0 + 0.5);
		float layer = float(LAYER[id]);
		vec3 t = mix(texture(layers, vec3(p / 7.0, layer)).rgb, texture(layers, vec3(p.yx / 31.0, layer)).rgb, 0.45);
		col += w * t * TINT[id];
		rough += w * ROUGH[id];
		water += w * ((id == 3 || id == 4) ? 1.0 : 0.0);
	}
	col *= mix(0.72, 1.22, n2) * mix(0.9, 1.08, n1);
	vec3 nrm = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float steep = smoothstep(0.86, 0.70, nrm.y);
	vec3 cliff = mix(texture(layers, vec3(world.xy / 9.0, 5.0)).rgb, texture(layers, vec3(world.zy / 9.0, 5.0)).rgb, step(abs(nrm.z), abs(nrm.x)));
	col = mix(col, cliff * 0.95, steep * (1.0 - water));
	if (water > 0.01) {
		vec2 r = vec2(texture(noise, p / 9.0 + TIME * 0.02).r, texture(noise, p / 7.0 - TIME * 0.025).r) - 0.5;
		NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(r.x, 0.0, r.y, 0.0)).xyz * 0.25 * water);
	}
	if (sight > 0.0) {   // ground beyond sight is dimmed
		float d = smoothstep(sight * 0.97, sight * 1.03, distance(p, viewer.xz));
		col = mix(col, vec3(dot(col, vec3(0.3, 0.6, 0.1))) * 0.55, d * 0.6);
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = mix(0.2, 0.6, water);
}
