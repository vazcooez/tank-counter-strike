shader_type spatial;
render_mode cull_disabled;
instance uniform float scroll = 0.0;
void fragment() {
	float link = fract((UV.y - scroll) / 0.16);
	float gap = smoothstep(0.0, 0.10, link) * smoothstep(1.0, 0.88, link);
	float cleat = smoothstep(0.40, 0.48, link) * smoothstep(0.62, 0.54, link);
	float edge = smoothstep(0.5, 0.42, abs(UV.x - 0.5));
	vec3 steel = mix(vec3(0.075, 0.066, 0.058), vec3(0.21, 0.185, 0.16), cleat);
	ALBEDO = mix(vec3(0.02), steel, gap) * mix(0.7, 1.0, edge);
	ROUGHNESS = 0.8;
	METALLIC = 0.35;
}
