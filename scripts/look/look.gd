## Visual layer of the demo: sky, sun, atmosphere, clouds, ocean and all stylized materials.
## Pure presentation — reads the planet's position every frame, never changes gameplay state.
class_name Look
extends Node3D

@export var planet: NodePath
@export var camera: NodePath

const SUN_DIR := Vector3(0.55, 0.42, 0.72)   # world-space, towards the sun
const ATMO_HEIGHT := 10000.0

# Hand-tuned palettes; the seed picks one and nudges its hue a little.
const PALETTES := [
	{ "name": "meadow", "grass_a": Color(0.40, 0.66, 0.22), "grass_b": Color(0.62, 0.76, 0.27), "meadow": Color(0.86, 0.80, 0.38),
	  "rock": Color(0.58, 0.52, 0.47), "rock_dark": Color(0.40, 0.37, 0.38), "sand": Color(0.92, 0.84, 0.60),
	  "sky": Color(0.30, 0.56, 1.0), "sunset": Color(1.0, 0.55, 0.28), "shallow": Color(0.30, 0.86, 0.84), "deep": Color(0.07, 0.30, 0.62) },
	{ "name": "autumn", "grass_a": Color(0.78, 0.52, 0.20), "grass_b": Color(0.86, 0.70, 0.30), "meadow": Color(0.70, 0.30, 0.18),
	  "rock": Color(0.55, 0.47, 0.44), "rock_dark": Color(0.36, 0.30, 0.32), "sand": Color(0.94, 0.82, 0.62),
	  "sky": Color(0.40, 0.58, 0.98), "sunset": Color(1.0, 0.48, 0.30), "shallow": Color(0.36, 0.82, 0.78), "deep": Color(0.10, 0.28, 0.55) },
	{ "name": "alien", "grass_a": Color(0.36, 0.72, 0.66), "grass_b": Color(0.56, 0.50, 0.86), "meadow": Color(0.92, 0.56, 0.78),
	  "rock": Color(0.50, 0.46, 0.60), "rock_dark": Color(0.30, 0.27, 0.40), "sand": Color(0.90, 0.80, 0.86),
	  "sky": Color(0.62, 0.48, 1.0), "sunset": Color(1.0, 0.45, 0.55), "shallow": Color(0.52, 0.90, 0.80), "deep": Color(0.20, 0.18, 0.55) },
	{ "name": "dune", "grass_a": Color(0.84, 0.70, 0.42), "grass_b": Color(0.90, 0.78, 0.50), "meadow": Color(0.66, 0.70, 0.32),
	  "rock": Color(0.74, 0.50, 0.38), "rock_dark": Color(0.52, 0.32, 0.26), "sand": Color(0.96, 0.86, 0.64),
	  "sky": Color(0.42, 0.62, 1.0), "sunset": Color(1.0, 0.60, 0.30), "shallow": Color(0.34, 0.84, 0.86), "deep": Color(0.08, 0.34, 0.66) },
	{ "name": "frost", "grass_a": Color(0.52, 0.70, 0.62), "grass_b": Color(0.74, 0.84, 0.80), "meadow": Color(0.86, 0.90, 0.95),
	  "rock": Color(0.54, 0.56, 0.64), "rock_dark": Color(0.34, 0.36, 0.46), "sand": Color(0.88, 0.90, 0.94),
	  "sky": Color(0.36, 0.62, 1.0), "sunset": Color(1.0, 0.62, 0.46), "shallow": Color(0.42, 0.84, 0.92), "deep": Color(0.10, 0.28, 0.58) },
]

var _planet: Node3D
var _terrain_mat: ShaderMaterial
var _atmo_mat: ShaderMaterial
var _ocean_mat: ShaderMaterial
var _cloud_mats: Array[ShaderMaterial] = []
var _prop_mats: Array[ShaderMaterial] = []
var _prop_roles := {}   # ShaderMaterial -> role ("leaf", "grass", "bark", "rock", "flower", "keep")
var _pal: Dictionary = {}
var _shells: Array[MeshInstance3D] = []
var _ocean: MeshInstance3D
var _sun: DirectionalLight3D
var _time := 0.0
var _ship_styled := false
var _radius := 40000.0


func terrain_material() -> ShaderMaterial:
	if _terrain_mat == null:
		_terrain_mat = ShaderMaterial.new()
		_terrain_mat.shader = load("res://shaders/terrain.gdshader")
	return _terrain_mat


func _ready() -> void:
	process_priority = 1000   # run after main/planet/floating-origin so planet_center is never a frame stale
	_planet = get_node_or_null(planet)
	if _planet and "radius" in _planet:
		_radius = _planet.radius
	terrain_material()
	_build_environment()
	_build_shells()
	if _planet and _planet.has_signal("seed_changed"):
		_planet.seed_changed.connect(_apply_seed)
	_apply_seed(_planet.seed if _planet and "seed" in _planet else 1)



func _build_environment() -> void:
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = load("res://shaders/sky.gdshader")
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.62, 0.85)
	env.ambient_light_energy = 0.45
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 0.95
	env.glow_enabled = true
	env.glow_intensity = 0.55
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.1
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.12
	env.adjustment_contrast = 1.04
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	_sun = DirectionalLight3D.new()
	_sun.light_color = Color(1.0, 0.96, 0.88)
	_sun.light_energy = 1.1
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_max_distance = 2500.0
	_sun.shadow_blur = 1.5
	add_child(_sun)
	_sun.look_at_from_position(Vector3.ZERO, -SUN_DIR, Vector3.UP if abs(SUN_DIR.normalized().y) < 0.99 else Vector3.FORWARD)


func _sphere(radius: float, segs: int, rings: int) -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	m.radial_segments = segs
	m.rings = rings
	return m


func _shell(mesh: Mesh, mat: ShaderMaterial, prio: int) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 1e6
	mat.render_priority = prio
	add_child(mi)
	_shells.append(mi)
	return mi


func _build_shells() -> void:
	_ocean_mat = ShaderMaterial.new()
	_ocean_mat.shader = load("res://shaders/ocean.gdshader")
	_ocean = _shell(_sphere(_radius, 512, 256), _ocean_mat, 0)

	_atmo_mat = ShaderMaterial.new()
	_atmo_mat.shader = load("res://shaders/atmosphere.gdshader")
	_atmo_mat.set_shader_parameter("atmo_height", ATMO_HEIGHT)
	_shell(_sphere(_radius + ATMO_HEIGHT, 128, 64), _atmo_mat, 1)

	for i in 2:
		var cm := ShaderMaterial.new()
		cm.shader = load("res://shaders/clouds.gdshader")
		cm.set_shader_parameter("freq", 6.0 + i * 3.5)
		cm.set_shader_parameter("coverage", 0.54 + i * 0.04)
		cm.set_shader_parameter("opacity", 0.95 - i * 0.2)
		_cloud_mats.append(cm)
		_shell(_sphere(_radius + 2800.0 + i * 900.0, 256, 128), cm, 2 + i)

	# dev: LOOK_HIDE=0,1,2,3 hides shells by index (ocean, atmo, cloud0, cloud1)
	if OS.get_environment("ATMO_DEBUG") != "":
		_atmo_mat.set_shader_parameter("debug_mode", int(OS.get_environment("ATMO_DEBUG")))
	for tok in OS.get_environment("LOOK_HIDE").split(",", false):
		_shells[int(tok)].visible = false


var palette_index := -1     ## recording: >= 0 forces PALETTES[palette_index] regardless of seed (--palette=N)


func palette_count() -> int:
	return PALETTES.size()


func _apply_seed(s: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(s) ^ 0x5eed
	var pal: Dictionary = PALETTES[posmod(s if palette_index < 0 else palette_index, PALETTES.size())].duplicate()
	var hue_nudge := rng.randf_range(-0.03, 0.03)
	for k in ["grass_a", "grass_b", "meadow", "rock", "rock_dark", "sand"]:
		var cc: Color = pal[k]
		cc.h = fposmod(cc.h + hue_nudge, 1.0)
		pal[k] = cc
	_pal = pal
	for pm in _prop_mats:
		_tint(pm, _prop_roles.get(pm, "keep"))
	var tm := terrain_material()
	tm.set_shader_parameter("planet_radius", _radius)
	for k in ["grass_a", "grass_b", "meadow", "rock", "rock_dark", "sand"]:
		tm.set_shader_parameter("col_" + k, pal[k])
	tm.set_shader_parameter("snow_line", rng.randf_range(0.55, 0.75))
	_atmo_mat.set_shader_parameter("rayleigh", pal["sky"])
	_atmo_mat.set_shader_parameter("sunset", pal["sunset"])
	_atmo_mat.set_shader_parameter("planet_radius", _radius)
	_ocean_mat.set_shader_parameter("col_shallow", pal["shallow"])
	_ocean_mat.set_shader_parameter("col_deep", pal["deep"])
	for i in _cloud_mats.size():
		_cloud_mats[i].set_shader_parameter("seed_off", float(posmod(s * 37 + i * 11, 1000)))
		_cloud_mats[i].set_shader_parameter("coverage", rng.randf_range(0.5, 0.6) + i * 0.04)
	var sea := 0.0
	if _planet and "sea_level" in _planet:
		sea = _planet.sea_level
	tm.set_shader_parameter("sea_level", sea)
	_ocean.visible = sea > 1.0
	_ocean_mat.set_shader_parameter("radius", _radius + sea)


## Recording: change the sea level without re-seeding (bump shot scales it with the terrain).
func set_sea_level(sea: float) -> void:
	if _terrain_mat:
		_terrain_mat.set_shader_parameter("sea_level", sea)
	_ocean.visible = sea > 0.05
	_ocean_mat.set_shader_parameter("radius", _radius + sea)


func _role_for(mat_name: String, key: String) -> String:
	var n := mat_name.to_lower()
	if "wood" in n or "bark" in n or "trunk" in n:
		return "bark"
	if "stone" in n or "rock" in n or ("rock" in key and not "leaf" in n):
		return "rock"
	if "leaf" in n or "leaves" in n:
		return "leaf"
	if "grass" in n or "grass" in key:
		return "grass"
	if "flower" in key and ("red" in n or "yellow" in n or "purple" in n or "petal" in n or "blue" in n):
		return "keep"
	if "plant" in n or "bush" in key:
		return "leaf"
	return "keep"


func _tint(m: ShaderMaterial, role: String) -> void:
	if _pal.is_empty() or role == "keep":
		return
	var c: Color
	match role:
		"leaf":
			c = (_pal["grass_a"] as Color).darkened(0.18)
			c.h = fposmod(c.h + 0.015, 1.0)
		"grass":
			c = (_pal["grass_b"] as Color).lerp(_pal["grass_a"], 0.4)
		"bark":
			c = Color(0.48, 0.32, 0.22)
		"rock":
			c = (_pal["rock"] as Color).lightened(0.08)
	m.set_shader_parameter("albedo_col", c)
	m.set_shader_parameter("use_tex", false)


## Toon-style any mesh hierarchy (used for the player ship). Keeps its colours.
func style_node(root: Node) -> void:
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var mesh: Mesh = (mi as MeshInstance3D).mesh
		if mesh == null:
			continue
		for si in mesh.get_surface_count():
			var old := mesh.surface_get_material(si)
			var m := ShaderMaterial.new()
			m.shader = load("res://shaders/props.gdshader")
			if old is BaseMaterial3D:
				m.set_shader_parameter("albedo_col", old.albedo_color)
			m.set_shader_parameter("saturation", 1.25)
			(mi as MeshInstance3D).set_surface_override_material(si, m)


## Swap a scatter layer's materials for the toon prop shader (keeps each surface's colour/texture).
func style_props(mmi: MultiMeshInstance3D) -> void:
	if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null:
		return
	var src: Mesh = mmi.multimesh.mesh
	var key := (src.resource_path + " " + String(mmi.name)).to_lower()
	var wind := 0.0
	if "grass" in key:
		wind = 0.25
	elif "flower" in key or "bush" in key:
		wind = 0.15
	elif "tree" in key or "pine" in key:
		wind = 0.05
	var mesh: Mesh = src.duplicate()
	for si in mesh.get_surface_count():
		var old := mesh.surface_get_material(si)
		var m := ShaderMaterial.new()
		m.shader = load("res://shaders/props.gdshader")
		m.set_shader_parameter("wind", wind)
		if old is BaseMaterial3D:
			m.set_shader_parameter("albedo_col", old.albedo_color)
			if old.albedo_texture:
				m.set_shader_parameter("albedo_tex", old.albedo_texture)
				m.set_shader_parameter("use_tex", true)
			if old.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				m.set_shader_parameter("alpha_cut", 0.5)
		var role := _role_for(String(old.resource_name if old else ""), key)
		m.set_shader_parameter("vary", 0.0 if role == "keep" else 0.22)
		mesh.surface_set_material(si, m)
		_prop_mats.append(m)
		_prop_roles[m] = role
		_tint(m, role)
	mmi.multimesh.mesh = mesh
	mmi.material_override = null
	if wind >= 0.15:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _process(delta: float) -> void:
	_time += delta
	if not _ship_styled and get_parent():
		var vis := get_parent().get_node_or_null("Ship/Visual")
		if vis and vis.get_child_count() > 0:
			style_node(vis)
			_ship_styled = true
	var center := _planet.global_position if _planet else Vector3.ZERO
	for sh in _shells:
		sh.global_position = center
	var sun := SUN_DIR.normalized()
	if _terrain_mat:
		_terrain_mat.set_shader_parameter("planet_center", center)
		if _planet and "debug_lod" in _planet:
			_terrain_mat.set_shader_parameter("debug_lod", _planet.debug_lod)
	_atmo_mat.set_shader_parameter("planet_center", center)
	_atmo_mat.set_shader_parameter("sun_dir", sun)
	_ocean_mat.set_shader_parameter("planet_center", center)
	_ocean_mat.set_shader_parameter("sun_dir", sun)
	_ocean_mat.set_shader_parameter("time_s", _time)
	for cm in _cloud_mats:
		cm.set_shader_parameter("planet_center", center)
		cm.set_shader_parameter("sun_dir", sun)
		cm.set_shader_parameter("time_s", _time)
	for pm in _prop_mats:
		pm.set_shader_parameter("time_s", _time)
	# keep shadows following the camera (directional light only needs rotation, but keep it near origin)
	var cam := get_node_or_null(camera) as Node3D
	if cam:
		_sun.global_position = cam.global_position
