// Toon shader for scattered props (trees, rocks, grass, flowers). Keeps the asset's colour/texture, adds wind + cel light.
shader_type spatial;
render_mode diffuse_lambert, specular_disabled, cull_disabled;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform bool use_tex = false;
uniform vec4 albedo_col : source_color = vec4(1.0);
uniform float alpha_cut = 0.0;
uniform float wind = 0.0;          // 0 rocks, ~0.08 trees, ~0.25 grass
uniform float time_s = 0.0;
uniform vec3 col_shadow : source_color = vec3(0.30, 0.34, 0.58);
uniform float saturation = 1.1;
uniform float vary = 0.0;          // per-instance brightness/hue variation
varying float v_var;

void vertex() {
	vec3 o = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	v_var = fract(sin(dot(floor(o * 0.37), vec3(12.9898, 78.233, 37.719))) * 43758.5453);
	if (wind > 0.0) {
		vec3 wp = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
		float ph = dot(wp, vec3(0.05, 0.0, 0.07));
		float sway = sin(time_s * 1.7 + ph) * 0.6 + sin(time_s * 3.1 + ph * 1.7) * 0.25;
		float k = max(VERTEX.y, 0.0);
		VERTEX.x += sway * wind * k * k * 0.15;
		VERTEX.z += sway * wind * k * k * 0.08;
	}
}

void fragment() {
	vec4 c = albedo_col;
	if (use_tex) c *= texture(albedo_tex, UV);
	if (alpha_cut > 0.0 && c.a < alpha_cut) discard;
	c.rgb *= 1.0 + (v_var - 0.5) * vary;
	float l = dot(c.rgb, vec3(0.299, 0.587, 0.114));
	ALBEDO = mix(vec3(l), c.rgb * COLOR.rgb, saturation);
	ROUGHNESS = 1.0;
	float rim = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 3.0);
	EMISSION = ALBEDO * rim * 0.25;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float lit = smoothstep(-0.05, 0.1, ndl) * smoothstep(0.2, 0.6, ATTENUATION);
	DIFFUSE_LIGHT += mix(col_shadow * 0.6, vec3(1.0), lit) * LIGHT_COLOR / PI;
}
