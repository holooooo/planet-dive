// Single-scattering-ish atmosphere on a back-face shell. Works from orbit and from inside.
// Gives the planet its glowing rim from space, blue/orange sky on the ground and aerial haze on terrain.
shader_type spatial;
render_mode unshaded, cull_front, depth_draw_never, depth_test_disabled, blend_mix, shadows_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec3 planet_center;
uniform float planet_radius = 40000.0;
uniform float atmo_height = 14000.0;
uniform vec3 sun_dir = vec3(0.4, 0.6, 0.7);      // world, towards the sun
uniform vec3 rayleigh : source_color = vec3(0.30, 0.56, 1.0);
uniform vec3 sunset : source_color = vec3(1.0, 0.55, 0.28);
uniform float density = 0.75;
uniform float haze = 0.55;          // mie-ish forward glow strength
uniform float scale_height = 0.24;  // fraction of atmo_height
uniform int debug_mode = 0;

vec2 ray_sphere(vec3 o, vec3 d, float r) {
	float b = dot(o, d);
	float c = dot(o, o) - r * r;
	float h = b * b - c;
	if (h < 0.0) return vec2(1e9, -1e9);
	h = sqrt(h);
	return vec2(-b - h, -b + h);
}

void fragment() {
	vec3 cam = CAMERA_POSITION_WORLD - planet_center;
	vec3 wpos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz - planet_center;
	vec3 dir = normalize(wpos - cam);
	float ra = planet_radius + atmo_height;

	// distance to whatever opaque thing is behind this pixel
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	vp.xyz /= vp.w;
	float scene = length(vp.xyz);
	if (d <= 0.0000001) scene = 1e12; // sky (reverse-z far)

	vec2 ta = ray_sphere(cam, dir, ra);
	float t0 = max(ta.x, 0.0);
	float t1 = min(ta.y, scene);
	if (t1 <= t0) discard;

	const int N = 10;
	float ds = (t1 - t0) / float(N);
	vec3 sun = normalize(sun_dir);
	float mu = dot(dir, sun);
	float phase_r = 0.75 * (1.0 + mu * mu);
	float g = 0.76;
	float phase_m = (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * mu, 1.5) * 0.08;

	vec3 inscat = vec3(0.0);
	float optical = 0.0;
	for (int i = 0; i < N; i++) {
		vec3 p = cam + dir * (t0 + ds * (float(i) + 0.5));
		float r = length(p);
		float h = clamp((r - planet_radius) / atmo_height, 0.0, 1.0);
		float rho = exp(-h / scale_height) * (1.0 - smoothstep(0.85, 1.0, h));
		float step_od = rho * ds / atmo_height * density;
		// sun visibility & colour: low sun through thick air -> warm
		vec3 up = p / r;
		float sun_up = dot(up, sun);
		float day = smoothstep(-0.18, 0.12, sun_up);
		vec3 sun_col = mix(sunset, vec3(1.0), smoothstep(0.05, 0.45, sun_up));
		float trans = exp(-optical);
		inscat += trans * step_od * day * sun_col * (rayleigh * phase_r + vec3(haze) * phase_m);
		optical += step_od;
	}
	// Stylized: the open sky seen from inside the air should read as a bright painted sky,
	// while terrain only gets a gentle haze. From orbit the limb stays a soft glow.
	float cam_alt = (length(cam) - planet_radius) / atmo_height;
	bool is_sky = d <= 0.0000001;
	float k = is_sky ? mix(14.0, 2.0, smoothstep(0.15, 1.1, cam_alt)) : 0.9;
	float alpha = clamp(1.0 - exp(-optical * k), 0.0, 1.0);
	vec3 col = inscat / max(alpha, 1e-3);
	float peak = max(max(col.r, col.g), col.b);
	col *= min(1.0, 0.92 / max(peak, 1e-3));
	// gentle stylization: lift saturation & keep it soft
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(vec3(lum), col, 1.15);
	if (is_sky) {
		// painted sky gradient for views from inside the air; fades into the scattering look with altitude
		vec3 upv = normalize(cam);
		float e = clamp(dot(dir, upv), -0.2, 1.0);
		float sun_up = dot(upv, sun);
		vec3 zenith = rayleigh * 0.78;
		vec3 horizon_c = mix(vec3(0.93, 0.96, 1.0), sunset, 0.55 * (1.0 - smoothstep(0.0, 0.35, sun_up)));
		vec3 painted = mix(horizon_c, zenith, pow(clamp(e + 0.04, 0.0, 1.0), 0.45));
		painted += sunset * pow(max(mu, 0.0), 12.0) * 0.45 + vec3(1.0, 0.95, 0.85) * pow(max(mu, 0.0), 120.0) * 0.6;
		painted *= mix(0.12, 1.0, smoothstep(-0.25, 0.15, sun_up));
		float inside = 1.0 - smoothstep(0.25, 0.9, cam_alt);
		col = mix(col, painted, inside);
		alpha = mix(alpha, 1.0, inside);
	}
	ALBEDO = col;
	ALPHA = alpha;
	if (debug_mode == 1) { ALBEDO = vec3(is_sky ? 1.0 : 0.0, alpha, clamp(t1 - t0, 0.0, 60000.0) / 60000.0); ALPHA = 1.0; }
}
