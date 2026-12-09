class_name Movie
extends RefCounted
## Cinematic / recording mode. Active with `--write-movie <path>` (Godot Movie Maker) or
## `-- --dive` / `-- --shot=<name>`. Time is frame-driven (t = frame / fps, or the fixed
## movie delta) and the planet is built synchronously each frame => deterministic output.
## Args (after `--`): --dive --seed=N --debug-lod --shot=dive|lod|orbit|seeds|ground
##                    --fps=N --duration=S --hud --bench
## Explainer-video shots (each also writes build_meta/<shot>.jsonl, one JSON object per frame):
##   layers1/2/3  40 s, same slow low camera over a mountain range, octaves 1 / 3 / full
##   bump         12 s, orbit, terrain height factor ramps 0 -> bump_max (smoothstep 1.5..8 s)
##   build        dive path + new-chunk flash (normal grass colours); build_lod = same + debug-lod colours
##   jitter_near / jitter_far   8 s, hovering ship 12 m above a meadow; far = origin 6371 km away, no floating origin
##   origin       12 s, fast low flight, floating origin shifts ~3 times
## Extra args: --octaves=N (1..6) --bump-max=X --flash-new

const SHOT_SECONDS := {"dive": 45.0, "lod": 45.0, "ground": 30.0, "orbit": 30.0, "seeds": 12.0,
		"layers1": 40.0, "layers2": 40.0, "layers3": 40.0, "bump": 12.0, "build": 46.0, "build_lod": 46.0,
		"jitter_near": 8.0, "jitter_far": 8.0, "origin": 12.0}
const META_SHOTS := ["layers1", "layers2", "layers3", "bump", "build", "build_lod", "jitter_near", "jitter_far", "origin"]
const LAYER_OCTAVES := {"layers1": 1, "layers2": 3, "layers3": 0}
const LAYER_SEED := 1337
## bump never goes below this: sea level stays > 0 so the ocean shell exists from frame 0 (no green->blue pop);
## at 0.4 % the relief is < 14 m on a 40 km planet, i.e. a bald ball.
const BUMP_FLOOR := 0.004
const FAR_DISTANCE := 6371000.0
const ORIGIN_SPEED := 650.0
const SEED_PERIOD := 1.5

var active := false
var finished := false
var shot := "dive"
var t := 0.0
var duration := 45.0
var fps := 30.0
var write_movie := false
var base_seed := 20260
var show_hud := false
var t_offset := 0.0
var floating: FloatingOrigin = null
var octaves := 0
var bump_max := 1.0
var flash_new := false

var _planet: Planet
var _ship: Ship
var _cam: Camera3D
var _frame := 0
var _seed_idx := -1
var _meta: FileAccess = null
var _meta_built := 0
var _meta_shifts := 0
var _bump := 0.0
var _bump_applied := -1.0
# layers / jitter / origin path data (all planet-local)
var _lay_r := 0.0
var _lay_c0 := Vector3.UP
var _lay_fwd := Vector3.FORWARD
var _lay_lat := Vector3.RIGHT
var _lay_target := Vector3.ZERO
var _site_dir := Vector3.UP
var _site_fwd := Vector3.FORWARD
var _site_planet_pos := Vector3.ZERO
var _org_s := PackedFloat32Array()    # smoothed ground+clearance radius offset every ORG_STEP m
var _org_dir0 := Vector3.UP
var _org_fwd := Vector3.FORWARD
const ORG_STEP := 5.0
const JITTER_SPEED := 1.2
const JITTER_ALT := 12.0


static func parse_args() -> Dictionary:
	var out := {"movie": false, "shot": "", "seed": -1, "debug_lod": false, "fps": 0.0, "duration": 0.0,
			"hud": false, "bench": false, "write_movie": false, "t0": 0.0,
			"palette": -1, "octaves": 0, "bump_max": 1.0, "flash_new": false}
	var all: Array = []
	all.append_array(OS.get_cmdline_args())
	all.append_array(OS.get_cmdline_user_args())
	for a in all:
		var s := str(a)
		if s == "--dive":
			out["movie"] = true
			if out["shot"] == "":
				out["shot"] = "dive"
		elif s.begins_with("--shot="):
			out["movie"] = true
			out["shot"] = s.substr(7)
		elif s.begins_with("--seed="):
			out["seed"] = int(s.substr(7))
		elif s == "--debug-lod":
			out["debug_lod"] = true
		elif s.begins_with("--fps="):
			out["fps"] = float(s.substr(6))
		elif s.begins_with("--duration="):
			out["duration"] = float(s.substr(11))
		elif s.begins_with("--t0="):
			out["t0"] = float(s.substr(5))
		elif s.begins_with("--octaves="):
			out["octaves"] = clampi(int(s.substr(10)), 1, 6)
		elif s.begins_with("--palette="):
			out["palette"] = int(s.substr(10))
		elif s.begins_with("--bump-max="):
			out["bump_max"] = float(s.substr(11))
		elif s == "--flash-new":
			out["flash_new"] = true
		elif s == "--hud":
			out["hud"] = true
		elif s == "--bench":
			out["bench"] = true
		elif s == "--write-movie":
			out["write_movie"] = true
			out["movie"] = true
	if out["movie"] and out["shot"] == "":
		out["shot"] = "dive"
	return out


func setup(args: Dictionary, p: Planet, s: Ship, c: Camera3D) -> void:
	active = true
	_planet = p
	_ship = s
	_cam = c
	shot = args["shot"]
	if not SHOT_SECONDS.has(shot):
		push_warning("unknown --shot=%s, using dive" % shot)
		shot = "dive"
	write_movie = args["write_movie"]
	base_seed = p.seed
	show_hud = args["hud"]
	t_offset = args["t0"]
	duration = args["duration"] if args["duration"] > 0.0 else SHOT_SECONDS[shot]
	fps = args["fps"] if args["fps"] > 0.0 else float(ProjectSettings.get_setting("editor/movie_writer/fps", 30))
	if META_SHOTS.has(shot) and args["fps"] <= 0.0:
		fps = 30.0     # godot_shots.sh records 30 fps; the project setting reads 60 here, which would halve shot time
	octaves = args["octaves"]
	bump_max = args["bump_max"]
	flash_new = args["flash_new"]
	if shot == "build" or shot == "build_lod":   # build_lod = same with debug-lod colours
		flash_new = true
		p.debug_lod = shot == "build_lod"
	p.flash_new = flash_new
	if shot == "dive" or shot == "lod" or shot == "ground" or shot == "build" or shot == "build_lod":
		var ap := Autopilot.new()
		ap.build(p, shot)
		s.autopilot_data = ap
		duration = args["duration"] if args["duration"] > 0.0 else ap.duration
	else:
		s.set_ship_visible(false)
	if shot == "lod":
		p.debug_lod = true
	match shot:
		"layers1", "layers2", "layers3":
			if args["seed"] < 0:
				p.set_seed(LAYER_SEED)      # a bigger, daylit mountain range than the default 20260; palette is forced to 20260's (grass)
			var look = p.look_node
			if look != null:      # grass palette of seed 20260 (the film's palette) unless --palette=N
				look.palette_index = args["palette"] if args["palette"] >= 0 else posmod(20260, look.palette_count())
				p.set_seed(p.seed)
			_setup_layers()
			if octaves == 0:
				octaves = LAYER_OCTAVES[shot]
		"bump":
			p.set_bump(BUMP_FLOOR)
			_bump_applied = BUMP_FLOOR
		"jitter_near", "jitter_far":
			_setup_jitter()
		"origin":
			_setup_origin()
	if octaves > 0:
		p.set_octaves(octaves)     # after any path/site search, which must see the full terrain
	if META_SHOTS.has(shot):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://build_meta"))
		_meta = FileAccess.open("res://build_meta/%s.jsonl" % shot, FileAccess.WRITE)


## Advance one frame: place ship/camera for the current t. Returns true once the shot is over.
func step(delta: float) -> bool:
	var dt := delta if write_movie and delta > 0.0 else 1.0 / fps
	t = t_offset + _frame * dt
	_frame += 1
	_planet.flash_clock = t
	match shot:
		"dive", "lod", "ground", "build", "build_lod":
			_ship.autopilot(minf(t, duration))
		"layers1", "layers2", "layers3":
			_step_layers()
		"bump":
			_bump = bump_max * smoothstep(1.5, 8.0, t)
			_bump = maxf(_bump, BUMP_FLOOR)
			if absf(_bump - _bump_applied) > 1e-5:
				_bump_applied = _bump
				_planet.set_bump(_bump)
			_place_orbit(t * 0.11, 0.38)
		"jitter_near", "jitter_far":
			_step_jitter()
		"origin":
			_step_origin()
		"orbit":
			var az := t * 0.11
			_place_orbit(az, 0.38)
		"seeds":
			var idx := int(t / SEED_PERIOD)
			if idx != _seed_idx:
				_seed_idx = idx
				_planet.set_seed(base_seed + idx * 7919 + 13)
			_place_orbit(t * 0.05 + 0.6, 0.3)
	if t >= duration + 2.0 * dt:
		finished = true
	return finished


func _place_orbit(az: float, tilt: float) -> void:
	var r := _planet.radius * 3.0
	var dir := Vector3(cos(az) * cos(tilt), sin(tilt), sin(az) * cos(tilt))
	var pos := _planet.global_position + dir * r
	_cam.global_transform = Transform3D(Basis.looking_at(-dir, Vector3.UP), pos)
	_cam.fov = 62.0
	_ship.global_position = pos
	_ship.altitude = r - _planet.radius
	_ship.speed = 0.0


# ---------------------------------------------------------------- meta sidecar

## Called by main after the frame's floating-origin shift and chunk build. One JSON line per frame.
func log_frame() -> void:
	if _meta == null or _frame <= 0:
		return
	var sp := _ship.global_position
	var shifts := floating.shift_count if floating else 0
	var built := _planet.built_count
	var o := {
		"frame": _frame - 1,
		"t": snappedf(t, 0.0001),
		"ship_x": sp.x, "ship_y": sp.y, "ship_z": sp.z,
		"ship_len": sp.length(),
		"cam_len": _cam.global_position.length(),
		"origin_shifts": shifts,
		"shifted": shifts != _meta_shifts,
		"octaves": octaves if octaves > 0 else 6,
		"bump": _bump_applied if shot == "bump" else 1.0,
		"chunks_built": built - _meta_built,
		"chunks_total": _planet.chunk_count(),
	}
	_meta_shifts = shifts
	_meta_built = built
	_meta.store_line(JSON.stringify(o))
	_meta.flush()


# ---------------------------------------------------------------- layers (octave-limited terrain)

func _site_ap() -> Autopilot:
	var ap := Autopilot.new()
	ap._planet = _planet
	ap._R = _planet.radius
	ap._find_site()
	return ap


func _setup_layers() -> void:
	# Everything here is computed on the FULL terrain, before octaves are limited, so the three
	# layer shots share the exact same camera path.
	var ap := _site_ap()
	var R := _planet.radius
	var M := ap.ridge_dir
	var best := -INF
	var best_az := 0.0
	for k in 16:
		var az := k * TAU / 16.0
		var c0 := Autopilot._move(M, Autopilot._tangent_at(M, az), 9500.0 / R)
		var fw := (M - c0 * c0.dot(M)).normalized()
		var lat := c0.cross(fw)
		var hs := PackedFloat32Array()
		for dd: float in [2000.0, 5000.0, 8000.0, 11000.0, 14000.0]:
			for side: float in [-0.7, -0.35, 0.0, 0.35, 0.7]:
				var dir: Vector3 = (c0 + (fw * cos(side) + lat * sin(side)) * (dd / R)).normalized()
				hs.append(_planet.height_at(dir))
		var mean := 0.0
		for h in hs:
			mean += h
		mean /= hs.size()
		var v := 0.0
		for h in hs:
			v += (h - mean) * (h - mean)
		var score := sqrt(v / hs.size())
		var minh := INF
		for h in hs:
			minh = minf(minh, h)
		if minh < maxf(_planet.sea_level, 0.0) + 5.0:
			score *= 0.4                     # avoid ocean in the foreground
		if score > best:
			best = score
			best_az = az
	var c0b := Autopilot._move(M, Autopilot._tangent_at(M, best_az), 9500.0 / R)
	_lay_c0 = c0b
	_lay_fwd = (M - c0b * c0b.dot(M)).normalized()
	_lay_lat = c0b.cross(_lay_fwd)
	var hmax := -INF
	var saved := TerrainHeight.octave_limit
	for lim in [0, 1, 3]:          # clear every stage's terrain, so all three share one path
		TerrainHeight.octave_limit = lim
		var th := TerrainHeight.new(_planet.seed, R)
		for i in 80:
			var dir := (c0b + _lay_fwd * (i * 150.0 / R)).normalized()
			hmax = maxf(hmax, th.height(dir))
	TerrainHeight.octave_limit = saved
	_lay_r = R + hmax + 900.0
	var tdir := (c0b + _lay_fwd * (14000.0 / R)).normalized()
	_lay_target = tdir * (R + _planet.height_at(tdir) * 0.5 + 200.0)
	print("LAYERS az=%.2f score=%.0f hmax=%.0f r_alt=%.0f" % [best_az, best, hmax, hmax + 900.0])


func _step_layers() -> void:
	var R := _planet.radius
	var d := (_lay_c0 + _lay_fwd * (18.0 * t / R) + _lay_lat * (10.0 * t / R)).normalized()
	var local := d * _lay_r
	var gp := _planet.global_position
	var fwd := (_lay_target - local).normalized()
	_cam.global_transform = Transform3D(Basis.looking_at(fwd, d), gp + local)
	_cam.fov = 55.0
	_ship.global_position = gp + local
	_ship.altitude = _lay_r - R
	_ship.speed = 0.0


# ---------------------------------------------------------------- jitter (float precision demo)

func _setup_jitter() -> void:
	var ap := _site_ap()
	_site_dir = ap.landing_dir
	_site_fwd = Autopilot._tangent_at(_site_dir, 0.9)
	var local0 := _site_dir * (_planet.radius + _planet.height_at(_site_dir) + JITTER_ALT)
	# near: camera ~ world origin.  far: camera FAR_DISTANCE from the origin, floating origin off.
	_site_planet_pos = -local0
	if shot == "jitter_far":
		_site_planet_pos += Vector3(FAR_DISTANCE, 0.0, 0.0)
		if floating:
			floating.enabled = false
	_ship.set_ship_visible(true)


func _step_jitter() -> void:
	var R := _planet.radius
	# heading stays fixed, the ship strafes slowly sideways (lateral steps read best as jitter)
	var side := _site_fwd.cross(_site_dir)
	var d := (_site_dir + side * (JITTER_SPEED * t / R)).normalized()
	var fwd := (_site_fwd - d * d.dot(_site_fwd)).normalized()
	var alt := JITTER_ALT
	var local := d * (R + _planet.height_at(d) + alt)
	_planet.global_position = _site_planet_pos
	_ship.global_position = _site_planet_pos + local
	_ship.global_basis = Basis(fwd.cross(d), d, -fwd).orthonormalized()
	_ship.altitude = alt
	_ship.speed = JITTER_SPEED
	_ship.place_camera(0.0, true)


# ---------------------------------------------------------------- origin (floating origin shifts)

func _setup_origin() -> void:
	var ap := _site_ap()
	var R := _planet.radius
	var L := ap.landing_dir
	var total := ORIGIN_SPEED * duration + 400.0
	var n := int(total / ORG_STEP) + 1
	var best_score := -INF
	var best_az := 0.0
	var sea := maxf(_planet.sea_level, 0.0)
	for k in 16:
		var az := k * TAU / 16.0
		var f := Autopilot._tangent_at(L, az)
		var minh := INF
		var rough := 0.0
		var prev := 0.0
		for i in range(0, n, 8):
			var dd := (L + f * (i * ORG_STEP / R)).normalized()
			var h := _planet.height_at(dd)
			minh = minf(minh, h)
			if i > 0:
				rough += absf(h - prev)
			prev = h
		var score := -rough + (1000000.0 if minh > sea + 8.0 else 0.0)
		if score > best_score:
			best_score = score
			best_az = az
	_org_dir0 = L
	_org_fwd = Autopilot._tangent_at(L, best_az)
	var hs := PackedFloat32Array()
	hs.resize(n)
	for i in n:
		var dd := (L + _org_fwd * (i * ORG_STEP / R)).normalized()
		hs[i] = maxf(_planet.height_at(dd), sea)
	var pooled := Autopilot._maxpool(hs, int(150.0 / ORG_STEP))
	_org_s = Autopilot._blur(pooled, int(60.0 / ORG_STEP), 2)
	var local0 := L * (R + _org_s[0] + 45.0)
	_planet.global_position = -local0
	_ship.set_ship_visible(true)
	print("ORIGIN heading az=%.2f score=%.0f" % [best_az, best_score])


func _org_h(s: float) -> float:
	var f := clampf(s / ORG_STEP, 0.0, float(_org_s.size() - 2))
	var k := int(f)
	return lerpf(_org_s[k], _org_s[k + 1], f - k)


func _step_origin() -> void:
	var R := _planet.radius
	var s := ORIGIN_SPEED * t
	var d := (_org_dir0 + _org_fwd * (s / R)).normalized()
	var fwd := (_org_fwd - d * d.dot(_org_fwd)).normalized()
	var clear := 45.0
	var h := _org_h(s)
	var slope := (_org_h(s + 60.0) - _org_h(s - 60.0)) / 120.0
	var pitch := clampf(atan(slope), -0.6, 0.6)
	var local := d * (R + h + clear)
	var gp := _planet.global_position
	var fw := fwd * cos(pitch) + d * sin(pitch)
	var up := d * cos(pitch) - fwd * sin(pitch)
	_ship.global_position = gp + local
	_ship.global_basis = Basis(fw.cross(up), up, -fw).orthonormalized()
	_ship.altitude = clear
	_ship.speed = ORIGIN_SPEED
	_ship.set("_fov_kick", 0.5)
	_ship.place_camera(0.0, true)
