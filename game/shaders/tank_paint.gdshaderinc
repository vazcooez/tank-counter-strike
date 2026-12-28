uniform vec3 paint : source_color = vec3(0.3, 0.33, 0.2);
uniform vec3 camo : source_color = vec3(0.2, 0.18, 0.12);
uniform float burnt = 0.0;
uniform float dirt = 1.0;
varying vec3 local;
float hash(vec3 p) { p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float value(vec3 x) {
	vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1,0,0)), f.x), mix(hash(i + vec3(0,1,0)), hash(i + vec3(1,1,0)), f.x), f.y),
		mix(mix(hash(i + vec3(0,0,1)), hash(i + vec3(1,0,1)), f.x), mix(hash(i + vec3(0,1,1)), hash(i + vec3(1,1,1)), f.x), f.y), f.z);
}
void fragment() {
	if (COLOR.a < 0.9) {                 // a part with its own color, not painted
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
		ALBEDO = COLOR.rgb;
#else
		ALBEDO = mix(pow((COLOR.rgb + 0.055) / 1.055, vec3(2.4)), COLOR.rgb / 12.92, lessThan(COLOR.rgb, vec3(0.04045)));
#endif
		ROUGHNESS = COLOR.a / 0.8;
	} else {
		float c = value(local * 1.1 + 7.0) * 0.65 + value(local * 2.7) * 0.35;
		float fine = value(local * 14.0) * 0.6 + value(local * 45.0) * 0.4;
		vec3 col = mix(paint, camo, smoothstep(0.53, 0.57, c));
		col *= mix(0.78, 1.12, fine);
		float streak = value(vec3(local.x * 9.0, local.y * 1.2, local.z * 9.0));
		col = mix(col, vec3(0.23, 0.13, 0.07), smoothstep(0.74, 0.95, streak) * 0.45);
		float mud = smoothstep(1.25, 0.35, local.y + fine * 0.35) * dirt;
		col = mix(col, vec3(0.27, 0.21, 0.14) * mix(0.7, 1.1, fine), mud * 0.75);
		col = mix(col, vec3(0.035, 0.03, 0.028) * mix(0.6, 1.8, fine), burnt);
		ALBEDO = col;
		ROUGHNESS = mix(0.62, 0.95, max(mud, fine * 0.4));
		METALLIC = 0.12 * (1.0 - mud);
	}
}
