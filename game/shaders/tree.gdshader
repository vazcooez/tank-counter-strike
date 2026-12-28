shader_type spatial;
render_mode cull_disabled;
#include "res://shaders/sight.gdshaderinc"
varying vec3 local;
varying float leaf;
varying flat float seen;
float hash(vec3 p) { p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float value(vec3 x) {
	vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1,0,0)), f.x), mix(hash(i + vec3(0,1,0)), hash(i + vec3(1,1,0)), f.x), f.y),
		mix(mix(hash(i + vec3(0,0,1)), hash(i + vec3(1,0,1)), f.x), mix(hash(i + vec3(0,1,1)), hash(i + vec3(1,1,1)), f.x), f.y), f.z);
}
void vertex() {
	local = VERTEX;
	leaf = COLOR.a;
	seen = in_sight(MODEL_MATRIX[3].xz);
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	VERTEX.x += sin(TIME * 1.3 + w.x * 0.2 + w.z * 0.15) * 0.035 * max(VERTEX.y - 2.0, 0.0);
}
void fragment() {
	float n = value(local * 5.5) * 0.6 + value(local * 13.0) * 0.4;
	if (leaf > 0.5 && n < 0.40) discard;
	if (!FRONT_FACING) NORMAL = -NORMAL;      // leaves are lit by their direction from the crown, not by face
	ALBEDO = mix(0.55, 1.0, seen) * darken(COLOR.rgb * mix(0.25, 0.85, n), max(seen, 0.45));
	ROUGHNESS = 1.0;
	SPECULAR = 0.1;
}
