class_name FallbackTerrain
extends RefCounted
## Temporary vertex-colour terrain material used only when no Look node exists.
## Same parameter names as the real terrain shader (sea_level, debug_lod, lod_level).

const CODE := """
shader_type spatial;
uniform float sea_level = 0.0;
uniform bool debug_lod = false;
instance uniform int lod_level = 0;
vec3 hsv(float h) {
	vec3 k = clamp(abs(fract(vec3(h) + vec3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
	return k;
}
void fragment() {
	float h = COLOR.r * 3500.0;
	float slope = COLOR.b;
	vec3 grass = mix(vec3(0.30, 0.52, 0.20), vec3(0.55, 0.62, 0.26), smoothstep(100.0, 700.0, h));
	vec3 rock = vec3(0.46, 0.42, 0.40);
	vec3 col = mix(grass, rock, smoothstep(0.25, 0.5, slope));
	col = mix(col, vec3(0.95), smoothstep(2200.0, 2600.0, h) * (1.0 - smoothstep(0.5, 0.8, slope)));
	if (sea_level > 1.0) {
		col = mix(vec3(0.85, 0.78, 0.55), col, smoothstep(sea_level + 2.0, sea_level + 20.0, h));
		if (h < sea_level) col = vec3(0.1, 0.3, 0.55);
	}
	if (debug_lod) col = hsv(float(lod_level) / 15.0 * 0.85);
	ALBEDO = col;
	ROUGHNESS = 1.0;
}
"""

static func make() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = CODE
	var m := ShaderMaterial.new()
	m.shader = sh
	return m
