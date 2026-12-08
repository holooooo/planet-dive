// Puffy toon cloud shell: thresholded noise, two-tone lighting, soft edges, drifting.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled;
#include "res://shaders/noise.gdshaderinc"

uniform vec3 planet_center;
uniform vec3 sun_dir = vec3(0.4, 0.6, 0.7);
uniform float coverage = 0.52;
uniform float softness = 0.06;
uniform float freq = 7.0;
uniform float seed_off = 0.0;
uniform float drift = 0.004;
uniform float time_s = 0.0;           // driven by script (deterministic in movie mode)
uniform vec3 col_lit : source_color = vec3(1.0, 0.99, 0.96);
uniform vec3 col_shade : source_color = vec3(0.62, 0.70, 0.88);
uniform float opacity = 0.92;

void fragment() {
	vec3 wpos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 p = normalize(wpos - planet_center);
	vec3 sun = normalize(sun_dir);
	vec3 q = p * freq + vec3(seed_off, seed_off * 0.7, 0.0) + vec3(time_s * drift, 0.0, time_s * drift * 0.6);
	// warp for swirly painterly shapes
	q += (vec3(vnoise(q * 0.7), vnoise(q * 0.7 + 9.1), vnoise(q * 0.7 + 3.7)) - 0.5) * 1.2;
	float n = fbm3(q, 5);
	float lat = abs(p.y);
	float cov = coverage - lat * 0.06;
	float a = smoothstep(cov, cov + softness, n);
	if (a < 0.01) discard;
	// fake self shadow: sample toward the sun
	float n2 = fbm3(q + sun * 0.35, 4);
	float shadow = smoothstep(cov, cov + 0.12, n2);
	float day = smoothstep(-0.15, 0.2, dot(p, sun));
	vec3 c = mix(col_lit, col_shade, clamp(shadow * 0.85 + (1.0 - day) * 0.6, 0.0, 1.0));
	c *= mix(0.25, 1.0, day);
	// seen from underneath: lighter, thinner, so low flight isn't under a grey lid
	bool below = length(CAMERA_POSITION_WORLD - planet_center) < length(wpos - planet_center);
	if (below) c = mix(c, col_lit * mix(0.35, 0.95, day), 0.6);
	// fade when the camera is right at the shell so flying through doesn't show a flat sheet
	float cd = length(VERTEX);
	float near_fade = smoothstep(400.0, 3500.0, cd);
	// grazing angle fade
	float graze = smoothstep(0.0, 0.18, abs(dot(normalize(NORMAL), normalize(VIEW))));
	ALBEDO = c;
	ALPHA = a * opacity * near_fade * mix(0.35, 1.0, graze) * (below ? 0.75 : 1.0);
}
