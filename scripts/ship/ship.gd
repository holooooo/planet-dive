class_name Ship
extends Node3D
## Player ship: free flight with altitude-scaled speed, chase camera, and autopilot playback.
## Forward is -Z. The chase camera is rigidly attached to a *smoothed* orientation of the ship
## (no positional lag, so it also works at 8 km/s) and the ship model grows with chase distance
## so it stays readable from orbit.

const BASE_LEN := 8.0
const BASE_CHASE := 28.0
const BASE_FOV := 65.0

var planet: Planet
var cam: Camera3D
var autopilot_data: Autopilot
var altitude := 0.0              ## above ground (m); above sea-level sphere when very high
var speed := 0.0
var throttle := 0.6
var boosting := false
var input_enabled := true
var mouse_sens := 0.0022
var model_yaw_deg := 180.0       ## glTF models face +Z; Godot forward is -Z
var model_source := "primitive"

var _visual: Node3D
var _mouse := Vector2.ZERO
var _vel := Vector3.ZERO
var _cam_basis := Basis.IDENTITY
var _fov_kick := 0.0
var _prev_pos := Vector3.ZERO
var _prev_t := -1.0


func setup(p: Planet, c: Camera3D) -> void:
	planet = p
	cam = c
	_build_visual()


## Speed limit as a function of altitude: ~3 m/s on the ground .. ~8 km/s in orbit.
static func speed_for_alt(alt: float) -> float:
	return 3.0 + maxf(alt, 0.0) * 0.07


func chase_distance() -> float:
	return clampf(altitude * 0.0125, BASE_CHASE, 1500.0)


func set_ship_visible(v: bool) -> void:
	_visual.visible = v


func reset_to_orbit() -> void:
	var local := Vector3(0.28, 0.18, 1.0).normalized() * (planet.radius * 3.0 - 700.0)
	global_position = planet.global_position + local
	global_basis = Basis.looking_at(-local.normalized(), Vector3.UP)
	_vel = Vector3.ZERO
	altitude = local.length() - planet.radius
	place_camera(0.0, true)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and input_enabled:
		_mouse += (event as InputEventMouseMotion).relative


# ------------------------------------------------------------ manual flight

func fly(dt: float) -> void:
	var local := global_position - planet.global_position
	_update_altitude(local)
	var roll_in := 0.0
	var thr_in := 0.0
	var vert := 0.0
	boosting = false
	if input_enabled:
		roll_in = Input.get_axis("roll_left", "roll_right")
		thr_in = Input.get_axis("throttle_down", "throttle_up")
		vert = Input.get_axis("move_down", "move_up")
		boosting = Input.is_action_pressed("boost")
	var yaw := -_mouse.x * mouse_sens
	var pitch := -_mouse.y * mouse_sens
	_mouse = Vector2.ZERO
	global_basis = (global_basis * Basis.from_euler(Vector3(pitch, yaw, -roll_in * dt * 1.6))).orthonormalized()

	# gentle auto-level (roll only) close to the ground when the player isn't rolling
	if absf(roll_in) < 0.01 and altitude < 15000.0:
		var radial := local.normalized()
		var fwd := -global_basis.z
		var rp := radial - fwd * radial.dot(fwd)
		if rp.length() > 0.2:
			var ang := global_basis.y.signed_angle_to(rp.normalized(), fwd)
			var k := 1.2 * (1.0 - smoothstep(3000.0, 15000.0, altitude))
			global_basis = (Basis(fwd, ang * minf(1.0, dt * k)) * global_basis).orthonormalized()

	throttle = clampf(throttle + thr_in * dt * 0.5, 0.0, 1.0)
	var vmax := speed_for_alt(altitude)
	var target := -global_basis.z * vmax * throttle * (4.0 if boosting else 1.0)
	target += global_basis.y * vmax * 0.4 * vert
	_vel = _vel.lerp(target, 1.0 - exp(-dt * 2.5))
	global_position += _vel * dt

	# ground collision: never below height + 2 m
	local = global_position - planet.global_position
	var r := local.length()
	var dir := local / r
	if r - planet.radius < 4500.0:
		var ground := planet.radius + planet.height_at(dir) + 2.0
		if r < ground:
			local = dir * ground
			global_position = planet.global_position + local
			var vr := _vel.dot(dir)
			if vr < 0.0:
				_vel -= dir * vr
			_vel *= 1.0 - minf(dt * 3.0, 1.0)
	speed = _vel.length()
	_update_altitude(global_position - planet.global_position)
	place_camera(dt, false)


func _update_altitude(local: Vector3) -> void:
	var r := local.length()
	if r - planet.radius > 6000.0:
		altitude = r - planet.radius
	else:
		altitude = r - planet.radius - planet.height_at(local / r)


# ------------------------------------------------------------ autopilot

## Pure function of t (planet-local path precomputed by Autopilot). Places ship and camera.
func autopilot(t: float) -> void:
	if autopilot_data == null:
		return
	autopilot_data.sample(t)
	global_position = planet.global_position + autopilot_data.s_pos
	global_basis = autopilot_data.s_basis
	altitude = autopilot_data.s_agl
	if _prev_t >= 0.0 and t > _prev_t:
		speed = (autopilot_data.s_pos - _prev_pos).length() / (t - _prev_t)
	_prev_pos = autopilot_data.s_pos
	_prev_t = t
	_fov_kick = autopilot_data.s_boost
	place_camera(0.0, true)


# ------------------------------------------------------------ camera

func place_camera(dt: float, snap: bool) -> void:
	var d := chase_distance()
	var target := Quaternion(global_basis.orthonormalized())
	if snap:
		_cam_basis = Basis(target)
	else:
		_cam_basis = Basis(Quaternion(_cam_basis.orthonormalized()).slerp(target, 1.0 - exp(-dt * 5.0)))
	if _visual:
		_visual.scale = Vector3.ONE * maxf(1.0, d / 70.0)
	var cb := _cam_basis * Basis(Vector3.RIGHT, -0.16)
	var pos := global_position + _cam_basis * Vector3(0.0, d * 0.3, d)
	if altitude < 4000.0:      # keep the camera out of the ground
		var lp := pos - planet.global_position
		var lr := lp.length()
		var gmin := planet.radius + planet.height_at(lp / lr) + 1.5
		if lr < gmin:
			pos = planet.global_position + lp / lr * gmin
	cam.global_transform = Transform3D(cb, pos)
	var kick_target := _fov_kick
	if not snap:
		kick_target = (1.0 if boosting else 0.0) * clampf(speed / maxf(speed_for_alt(altitude) * 2.0, 1.0), 0.0, 1.0)
		_fov_kick = lerpf(_fov_kick, kick_target, 1.0 - exp(-dt * 4.0))
	cam.fov = BASE_FOV + 22.0 * _fov_kick


# ------------------------------------------------------------ model

func _build_visual() -> void:
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	var model := _load_model()
	if model == null:
		model = _primitive_ship()
	_visual.add_child(model)


func _load_model() -> Node3D:
	var files: Array = []
	var listing := PackedStringArray()
	if DirAccess.dir_exists_absolute("res://assets/ship"):
		listing = DirAccess.get_files_at("res://assets/ship")
	for f in listing:
		var e := f.get_extension().to_lower()
		if e == "glb" or e == "gltf":
			files.append(f)
	files.sort()
	for f in files:
		var path: String = "res://assets/ship/" + str(f)
		if not ResourceLoader.exists(path):
			continue
		var ps := load(path) as PackedScene
		if ps == null:
			continue
		var inst := ps.instantiate() as Node3D
		if inst == null:
			continue
		var bb := _aabb_of(inst, Transform3D.IDENTITY)
		if bb.size.length() < 0.001:
			inst.free()
			continue
		var holder := Node3D.new()
		holder.name = "Model"
		var yaw := deg_to_rad(model_yaw_deg)
		var long_axis_x := bb.size.x > bb.size.z * 1.25
		if long_axis_x:
			yaw += PI * 0.5
		var s := BASE_LEN / maxf(maxf(bb.size.x, bb.size.z), 0.001)
		inst.position = -(bb.position + bb.size * 0.5)
		holder.add_child(inst)
		holder.scale = Vector3.ONE * s
		holder.rotation.y = yaw
		model_source = path
		return holder
	return null


func _aabb_of(node: Node, xf: Transform3D) -> AABB:
	var t := xf
	if node is Node3D:
		t = xf * (node as Node3D).transform
	var out := AABB()
	var have := false
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		out = t * (node as MeshInstance3D).mesh.get_aabb()
		have = true
	for c in node.get_children():
		var sub := _aabb_of(c, t)
		if sub.size.length() > 0.0:
			out = out.merge(sub) if have else sub
			have = true
	return out


func _primitive_ship() -> Node3D:
	var root := Node3D.new()
	root.name = "PrimitiveShip"
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.93, 0.94, 0.97)
	white.roughness = 0.5
	var accent := StandardMaterial3D.new()
	accent.albedo_color = Color(0.95, 0.42, 0.2)
	accent.roughness = 0.6
	var glow := StandardMaterial3D.new()
	glow.albedo_color = Color(0.4, 0.8, 1.0)
	glow.emission_enabled = true
	glow.emission = Color(0.4, 0.8, 1.0)
	glow.emission_energy_multiplier = 3.0
	var body := CapsuleMesh.new()
	body.radius = 0.7
	body.height = 5.0
	var mi := MeshInstance3D.new()
	mi.mesh = body
	mi.material_override = white
	mi.rotation.x = PI * 0.5
	root.add_child(mi)
	var nose := CylinderMesh.new()
	nose.top_radius = 0.0
	nose.bottom_radius = 0.7
	nose.height = 2.4
	mi = MeshInstance3D.new()
	mi.mesh = nose
	mi.material_override = accent
	mi.rotation.x = -PI * 0.5
	mi.position = Vector3(0, 0, -3.7)
	root.add_child(mi)
	var wing := BoxMesh.new()
	wing.size = Vector3(7.0, 0.12, 1.8)
	mi = MeshInstance3D.new()
	mi.mesh = wing
	mi.material_override = accent
	mi.position = Vector3(0, -0.1, 0.9)
	root.add_child(mi)
	var fin := BoxMesh.new()
	fin.size = Vector3(0.12, 1.4, 1.4)
	mi = MeshInstance3D.new()
	mi.mesh = fin
	mi.material_override = white
	mi.position = Vector3(0, 0.9, 1.7)
	root.add_child(mi)
	var eng := SphereMesh.new()
	eng.radius = 0.45
	eng.height = 0.9
	for sx in [-0.7, 0.7]:
		mi = MeshInstance3D.new()
		mi.mesh = eng
		mi.material_override = glow
		mi.position = Vector3(sx, 0, 2.7)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
	return root
