extends Node3D
## Wires everything together: planet, ship, camera, floating origin, HUD, movie / bench modes.
## Look (scripts/look/look.gd) is instanced at runtime when present; otherwise a plain
## environment + sun + vertex-colour terrain material is created so the demo runs on its own.

const BENCH_SECONDS := 30.0

var planet: Planet
var ship: Ship
var cam: Camera3D
var hud: Hud
var floating: FloatingOrigin
var look: Node = null
var movie: Movie = null
var args := {}
var bench := false
var _bench_clock := 0.0
var _bench_frames: Array[float] = []
var _bench_script: Array[float] = []
var _bench_tick: Array[float] = []
var _bench_upd: Array[float] = []
var _bench_dis: Array[float] = []
var _bench_fin: Array[float] = []
var _bench_chunks: Array[int] = []
var _bench_settle := 0
var _wire := false
var _dbg := false          # --dbg: print per-30-frame debug line


func _ready() -> void:
	set_process(false)
	args = Movie.parse_args()
	_dbg = OS.get_cmdline_user_args().has("--dbg")
	InputSetup.ensure()
	RenderingServer.set_debug_generate_wireframes(true)
	planet = $Planet
	ship = $Ship
	cam = $Camera3D
	hud = $HUD
	cam.near = 0.3
	cam.far = 400000.0
	cam.fov = Ship.BASE_FOV

	if ResourceLoader.exists("res://scripts/look/look.gd"):
		var scr := load("res://scripts/look/look.gd") as GDScript
		look = scr.new()
		look.name = "Look"
		look.set("planet", NodePath("../Planet"))
		look.set("camera", NodePath("../Camera3D"))
		add_child(look)
		planet.terrain_material = look.terrain_material()
		planet.look_node = look
	else:
		planet.terrain_material = FallbackTerrain.make()
		_fallback_environment()
	planet.set_camera(cam)
	if OS.get_cmdline_user_args().has("--no-props"):
		planet.scatter_enabled = false
	if args["debug_lod"]:
		planet.debug_lod = true
	await get_tree().process_frame     # let the planet's _ready (prop library) finish
	planet.prewarm_props()
	planet.set_seed(args["seed"] if args["seed"] >= 0 else planet.seed)

	ship.setup(planet, cam)
	floating = FloatingOrigin.new()
	floating.name = "FloatingOrigin"
	floating.reference = cam
	floating.root = self
	add_child(floating)
	hud.planet = planet
	hud.ship = ship
	hud.seed_submitted.connect(_on_seed_text)

	bench = args["bench"]
	if args["movie"]:
		movie = Movie.new()
		movie.floating = floating
		movie.setup(args, planet, ship, cam)
		hud.visible = movie.show_hud
		movie.step(0.0)
		movie_reset_frame()
	else:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		if bench:
			var ap := Autopilot.new()
			ap.build(planet, "dive")
			ship.autopilot_data = ap
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
			Engine.max_fps = 0
			ship.autopilot(0.0)
		else:
			ship.reset_to_orbit()
	floating.apply()
	planet.build_all_sync()
	set_process(true)


func movie_reset_frame() -> void:
	# movie.step(0) above consumed frame 0; rewind so the first rendered frame is t = 0
	movie.t = movie.t_offset
	movie._frame = 0


func _fallback_environment() -> void:
	var we := WorldEnvironment.new()
	we.name = "FallbackEnv"
	var env := Environment.new()
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.name = "FallbackSun"
	sun.rotation_degrees = Vector3(-40, 35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 3000.0
	add_child(sun)


func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	if movie != null:
		var done := movie.step(delta)
		floating.apply()
		planet.build_all_sync()
		movie.log_frame()
		if done and movie.write_movie:
			get_tree().quit()
	elif bench:
		_bench_clock += delta
		ship.autopilot(minf(_bench_clock * Autopilot.DIVE_SECONDS / BENCH_SECONDS, Autopilot.DIVE_SECONDS))
		floating.apply()
		planet.tick()
	else:
		ship.fly(delta)
		floating.apply()
		planet.tick()
	hud.refresh(delta)
	if _dbg and Engine.get_process_frames() % 30 == 1:
		print("DBG t=%.2f chunks=%d vis=%d ship=%s fwd=%s planet=%s cam=%s alt=%.0f spd=%.0f lv=%s all=%s" % [movie.t if movie else 0.0, planet.chunk_count(), planet.visible_chunk_count(), ship.global_position, -ship.global_basis.z, planet.global_position, cam.global_position, ship.altitude, ship.speed, planet.level_histogram(), planet.debug_all_levels()])
	if bench:
		_bench_record(delta, float(Time.get_ticks_usec() - t0) / 1000.0)


func _bench_record(delta: float, script_ms: float) -> void:
	if _bench_clock < 1.0:
		return
	_bench_frames.append(delta * 1000.0)
	_bench_script.append(script_ms)
	_bench_tick.append(planet.last_tick_usec / 1000.0)
	_bench_upd.append(planet.prof_update_usec / 1000.0)
	_bench_dis.append(planet.prof_dispatch_usec / 1000.0)
	_bench_fin.append(planet.prof_final_usec / 1000.0)
	_bench_chunks.append(planet.chunk_count())
	if _bench_clock >= BENCH_SECONDS:
		_print_bench()
		get_tree().quit()


static func _stats(a: Array[float]) -> String:
	var s := a.duplicate()
	s.sort()
	var sum := 0.0
	for v in s:
		sum += v
	return "avg %.2f  p99 %.2f  max %.2f" % [sum / s.size(), s[int(s.size() * 0.99)], s[s.size() - 1]]


func _print_bench() -> void:
	var cmax := 0
	var csum := 0
	for c in _bench_chunks:
		cmax = maxi(cmax, c)
		csum += c
	print("BENCH seed=%d frames=%d" % [planet.seed, _bench_frames.size()])
	print("BENCH frame ms (wall):   ", _stats(_bench_frames))
	print("BENCH script ms/frame:   ", _stats(_bench_script))
	print("BENCH planet.tick ms:    ", _stats(_bench_tick))
	print("BENCH   quadtree update ms: ", _stats(_bench_upd))
	print("BENCH   dispatch ms:        ", _stats(_bench_dis))
	print("BENCH   finalize ms:        ", _stats(_bench_fin))
	print("BENCH   max mesh-create %.2f ms, max props-attach %.2f ms" % [planet.prof_mesh_max / 1000.0, planet.prof_attach_max / 1000.0])
	print("BENCH chunks (mesh nodes): avg %d  max %d   floating-origin shifts: %d" % [csum / maxi(_bench_chunks.size(), 1), cmax, floating.shift_count])
	print("BENCH Performance TIME_PROCESS now: %.2f ms  objects: %d  prims: %d" % [
		Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
		Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)])


func _unhandled_input(event: InputEvent) -> void:
	if movie != null or hud.typing:
		return
	if event.is_action_pressed("debug_lod"):
		planet.debug_lod = not planet.debug_lod
	elif event.is_action_pressed("wireframe"):
		_wire = not _wire
		get_viewport().debug_draw = Viewport.DEBUG_DRAW_WIREFRAME if _wire else Viewport.DEBUG_DRAW_DISABLED
	elif event.is_action_pressed("random_seed"):
		planet.set_seed(randi() % 1000000)
		planet.build_all_sync()
	elif event.is_action_pressed("enter_seed"):
		hud.open_seed_entry()
	elif event.is_action_pressed("release_mouse"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event.is_action_pressed("help"):
		hud.toggle_help()
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _on_seed_text(text: String) -> void:
	planet.set_seed(int(text) if text.is_valid_int() else text.hash())
	planet.build_all_sync()
