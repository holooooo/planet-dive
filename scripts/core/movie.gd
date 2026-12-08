class_name Movie
extends RefCounted
## Cinematic / recording mode. Active with `--write-movie <path>` (Godot Movie Maker) or
## `-- --dive` / `-- --shot=<name>`. Time is frame-driven (t = frame / fps, or the fixed
## movie delta) and the planet is built synchronously each frame => deterministic output.
## Args (after `--`): --dive --seed=N --debug-lod --shot=dive|lod|orbit|seeds|ground
##                    --fps=N --duration=S --hud --bench

const SHOT_SECONDS := {"dive": 45.0, "lod": 45.0, "ground": 30.0, "orbit": 30.0, "seeds": 12.0}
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

var _planet: Planet
var _ship: Ship
var _cam: Camera3D
var _frame := 0
var _seed_idx := -1


static func parse_args() -> Dictionary:
	var out := {"movie": false, "shot": "", "seed": -1, "debug_lod": false, "fps": 0.0, "duration": 0.0,
			"hud": false, "bench": false, "write_movie": false, "t0": 0.0}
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
	if shot == "dive" or shot == "lod" or shot == "ground":
		var ap := Autopilot.new()
		ap.build(p, shot)
		s.autopilot_data = ap
		duration = args["duration"] if args["duration"] > 0.0 else ap.duration
	else:
		s.set_ship_visible(false)
	if shot == "lod":
		p.debug_lod = true


## Advance one frame: place ship/camera for the current t. Returns true once the shot is over.
func step(delta: float) -> bool:
	var dt := delta if write_movie and delta > 0.0 else 1.0 / fps
	t = t_offset + _frame * dt
	_frame += 1
	match shot:
		"dive", "lod", "ground":
			_ship.autopilot(minf(t, duration))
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
