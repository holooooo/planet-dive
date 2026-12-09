class_name Planet
extends Node3D
## Cube-sphere quadtree terrain. Six face roots, split by camera distance / chunk size with
## hysteresis; chunk meshes are built on WorkerThreadPool and finalised on the main thread
## under a time budget. A parent stays visible until all four children are ready (no holes).
## The planet node itself is never rotated or scaled (planet-local == world - global_position).

signal seed_changed(seed: int)

@warning_ignore("shadowed_global_identifier")
@export var seed: int = 20260
@export var radius := 40000.0
@export var terrain_material: ShaderMaterial
@export_group("LOD")
@export var min_level := 2
@export var max_level := 14
@export var split_factor := 1.8        ## split when distance < chunk size * this
@export var merge_hysteresis := 1.15    ## merge only when distance > split distance * this
@export var nodes_per_tick := 240      ## quadtree nodes evaluated per tick (round-robin)
@export var build_budget_usec := 1500  ## main-thread mesh finalisation budget per tick
@export var max_inflight := 8
@export var max_splits_per_update := 10  ## caps main-thread node creation per quadtree pass
@export var cull_behind := true       ## don't split chunks that are behind the camera
@export var shadow_min_level := 8      ## chunks at or above this level cast shadows

var sea_level := 0.0
var bump := 1.0                       ## recording: terrain height multiplier (see set_bump)
var flash_new := false                ## recording: newly built chunk meshes flash (--flash-new)
var flash_clock := 0.0                ## seconds, driven by Movie
var built_count := 0                  ## total chunk meshes created so far (recording meta)
const FLASH_SECONDS := 0.6
var _flashes: Array = []              ## [MeshInstance3D, StandardMaterial3D, t_start]
var debug_lod := false:
	set(v):
		debug_lod = v
		if terrain_material:
			terrain_material.set_shader_parameter("debug_lod", v)
var terrain: TerrainHeight
var props := PropLibrary.new()
var look_node: Node = null            ## set by main if a Look exists (style_props hook)
var camera: Camera3D
var scatter_enabled := true
var last_tick_usec := 0
var prof_update_usec := 0   # last tick: quadtree pass
var prof_dispatch_usec := 0
var prof_mesh_max := 0
var prof_attach_max := 0
var prof_final_usec := 0     # last tick: mesh finalisation

var _roots: Array[QuadChunk] = []
var _pending: Array[QuadChunk] = []
var _inflight: Array[QuadChunk] = []
var _generation := 0
var _tick := 0
var _nodes: Array[QuadChunk] = []
var _cursor := 0
var _dead_in_list := 0
var _props_counts: Array = []
var _cam_fwd := Vector3.FORWARD
var _prop_queue: Array = []
var _split_budget := 0
var _unlimited := false
var _chunk_total := 0
var _chunk_visible := 0
const SURF_FLAGS := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT


func _ready() -> void:
	set_process(false)
	props.load_all()
	_props_counts = props.counts()


func _exit_tree() -> void:
	for n in _inflight:
		WorkerThreadPool.wait_for_task_completion(n.task_id)
		if n.result.has("mmis"):
			for m in n.result["mmis"]:
				m.free()
	_inflight.clear()
	for e in _prop_queue:
		(e[1] as Node).free()
	_prop_queue.clear()
	for n in _nodes:
		for m in n.pending_mmis:
			m.free()
		n.pending_mmis = []


func set_camera(c: Camera3D) -> void:
	camera = c


func set_terrain_material(m: ShaderMaterial) -> void:
	terrain_material = m
	_push_material_params()
	_each_node(_assign_material)


## Regenerate the whole planet for a seed (same seed => identical planet).
func set_seed(s: int) -> void:
	_regen(s, true)


## Rebuild every chunk from the current seed (recording: bump / octave changes).
func rebuild_terrain() -> void:
	_regen(seed, false)


func set_bump(f: float) -> void:
	bump = f
	rebuild_terrain()


func set_octaves(n: int) -> void:
	TerrainHeight.octave_limit = n
	scatter_enabled = scatter_enabled and not (n > 0 and n < 6)
	rebuild_terrain()


func _regen(s: int, emit: bool) -> void:
	seed = s
	_generation += 1
	for n in _inflight:
		WorkerThreadPool.wait_for_task_completion(n.task_id)
		if n.result.has("mmis"):
			for m in n.result["mmis"]:
				m.free()
		n.result = {}
	_inflight.clear()
	_pending.clear()
	for e in _prop_queue:
		(e[1] as Node).free()
	_prop_queue.clear()
	for r in _roots:
		_destroy(r)
	_roots.clear()
	_nodes.clear()
	_cursor = 0
	_dead_in_list = 0
	_chunk_total = 0
	_chunk_visible = 0
	_flashes.clear()
	terrain = TerrainHeight.new(s, radius)
	terrain.bump = bump
	sea_level = terrain.sea_level * bump
	_push_material_params()
	if look_node != null and not emit and look_node.has_method("set_sea_level"):
		look_node.call("set_sea_level", sea_level)
	for f in 6:
		var r := _make_node(f, 0, 0, 0, null)
		_roots.append(r)
	if emit:
		seed_changed.emit(s)


func _assign_material(n: QuadChunk) -> void:
	if n.mesh_inst:
		n.mesh_inst.material_override = terrain_material


func _push_material_params() -> void:
	if terrain_material:
		terrain_material.set_shader_parameter("sea_level", sea_level)
		terrain_material.set_shader_parameter("planet_radius", radius)
		terrain_material.set_shader_parameter("debug_lod", debug_lod)


## Terrain height in metres above `radius` for a planet-local unit direction.
func height_at(dir: Vector3) -> float:
	return terrain.height(dir)


## Planet-local surface position for a unit direction.
func surface_point(dir: Vector3) -> Vector3:
	return dir * (radius + terrain.height(dir))


func chunk_count() -> int:
	return _chunk_total


func visible_chunk_count() -> int:
	return _chunk_visible


## Visible chunk count per LOD level (debug / bench).
func level_histogram() -> PackedInt32Array:
	var h := PackedInt32Array()
	h.resize(max_level + 1)
	var stack: Array[QuadChunk] = _roots.duplicate()
	while not stack.is_empty():
		var n: QuadChunk = stack.pop_back()
		if n.mesh_inst != null and n.mesh_inst.visible:
			h[n.level] += 1
		stack.append_array(n.children)
	return h


func debug_all_levels() -> String:
	var h := {}
	for n in _nodes:
		if not n.dead and n.mesh_inst != null:
			var k := "%d%s" % [n.level, "v" if n.shown else "h"]
			h[k] = h.get(k, 0) + 1
	return str(h)


func is_settled() -> bool:
	return _pending.is_empty() and _inflight.is_empty()


func pending_count() -> int:
	return _pending.size() + _inflight.size()


## Camera position in planet-local space.
func cam_local() -> Vector3:
	return camera.global_position - global_position


## Per-frame driver (called by main after ship/camera/floating origin are updated).
func tick() -> void:
	if terrain == null or camera == null:
		return
	var t0 := Time.get_ticks_usec()
	_tick += 1
	prof_update_usec = 0
	_update_tree()
	prof_update_usec = Time.get_ticks_usec() - t0
	var t1 := Time.get_ticks_usec()
	_dispatch(false)
	var t2 := Time.get_ticks_usec()
	prof_dispatch_usec = t2 - t1
	_finalize(build_budget_usec, false)
	_attach_props(build_budget_usec / 2, false)
	var t3 := Time.get_ticks_usec()
	prof_final_usec = t3 - t2
	last_tick_usec = t3 - t0
	update_flashes()


## Finish every build needed for the current camera synchronously (movie mode).
func build_all_sync() -> void:
	if terrain == null or camera == null:
		return
	_unlimited = true
	for i in 64:
		_update_tree()
		if _pending.is_empty() and _inflight.is_empty():
			break
		_dispatch(true)
		_finalize(0, true)
	_attach_props(0, true)
	_update_tree()
	_unlimited = false
	update_flashes()


# ---------------------------------------------------------------- quadtree
# The tree is stored as a flat node list processed round-robin (nodes_per_tick per tick), so the
# per-frame cost is bounded. Visibility is maintained incrementally: a node is "active" when all
# its ancestors show their children; it is drawn when active and its own children aren't shown.

func _make_node(f: int, lv: int, x: int, y: int, parent: QuadChunk) -> QuadChunk:
	var n := QuadChunk.new()
	n.setup(f, lv, x, y, radius)
	n.parent = parent
	n.generation = _generation
	n.center_pos = n.center_dir * (radius + terrain.height(n.center_dir))
	n.active = parent == null
	_nodes.append(n)
	return n


func _update_tree() -> void:
	var cam := cam_local()
	_split_budget = max_splits_per_update
	_cam_fwd = -camera.global_basis.z
	if _dead_in_list > 256 and _dead_in_list * 3 > _nodes.size():
		var live: Array[QuadChunk] = []
		for n in _nodes:
			if not n.dead:
				live.append(n)
		_nodes = live
		_dead_in_list = 0
		_cursor = 0
	if _unlimited:
		var i := 0
		while i < _nodes.size():          # nodes created during the sweep are visited too
			var n := _nodes[i]
			i += 1
			if not n.dead:
				_update_node(n, cam)
	else:
		var total := _nodes.size()
		var lim := mini(total, nodes_per_tick)
		var i := _cursor
		for k in lim:
			if i >= total:
				i = 0
			var n := _nodes[i]
			i += 1
			if not n.dead:
				_update_node(n, cam)
		_cursor = i


func _update_node(n: QuadChunk, cam: Vector3) -> void:
	var d := maxf(cam.distance_to(n.center_pos) - n.size * 0.6, 0.0)
	n.dist = d
	var has_children := not n.children.is_empty()
	var th := n.size * split_factor
	if has_children:
		th *= merge_hysteresis
	var want := n.level < max_level and (n.level < min_level or d < th)
	if want and not has_children and n.level >= min_level:
		# don't create children for chunks entirely behind the camera
		if cull_behind and (n.center_pos - cam).dot(_cam_fwd) < -n.size * 1.2:
			want = false
	if want and not has_children and not _unlimited:
		if _split_budget <= 0:
			want = false
		else:
			_split_budget -= 1
	var needs_mesh := n.level >= min_level
	if want:
		if not has_children:
			_create_children(n)
		elif not n.show_children:
			var all := true
			for c in n.children:
				if not (c.show_children or c.state == QuadChunk.State.READY):
					all = false
					break
			if all:
				n.show_children = true
				_refresh_vis(n)
				for c in n.children:
					_set_active(c, n.active)
		if needs_mesh and n.state == QuadChunk.State.NONE:
			_enqueue(n)
	elif has_children:
		if needs_mesh and n.state != QuadChunk.State.READY:
			if n.state == QuadChunk.State.NONE:
				_enqueue(n)             # need the parent mesh before merging; children keep covering
			return
		for c in n.children:
			_destroy(c)
		n.children.clear()
		n.show_children = false
		_refresh_vis(n)
	elif needs_mesh and n.state == QuadChunk.State.NONE:
		_enqueue(n)


func _create_children(n: QuadChunk) -> void:
	for k in 4:
		var c := _make_node(n.face, n.level + 1, n.ix * 2 + (k & 1), n.iy * 2 + (k >> 1), n)
		n.children.append(c)
		if c.level >= min_level:
			_enqueue(c)


func _set_active(n: QuadChunk, a: bool) -> void:
	if n.active == a:
		return
	n.active = a
	_refresh_vis(n)
	for c in n.children:
		_set_active(c, a and n.show_children)


func _refresh_vis(n: QuadChunk) -> void:
	var show := n.active and not n.show_children and n.mesh_inst != null
	if show != n.shown:
		n.shown = show
		n.mesh_inst.visible = show
		_chunk_visible += 1 if show else -1
		if show and not n.pending_mmis.is_empty():
			# props are only parented for chunks that actually get displayed
			for m in n.pending_mmis:
				_prop_queue.append([n, m])
			n.pending_mmis = []


func _destroy(n: QuadChunk) -> void:
	n.dead = true
	_dead_in_list += 1
	for c in n.children:
		_destroy(c)
	n.children.clear()
	if n.mesh_inst != null:
		_chunk_total -= 1
		if n.shown:
			_chunk_visible -= 1
			n.shown = false
		n.mesh_inst.visible = false
		n.mesh_inst.queue_free()
		n.mesh_inst = null
	n.result = {}
	for m in n.pending_mmis:
		m.free()
	n.pending_mmis = []


## Prime Look's styled prop meshes so the first real chunk with props doesn't hitch.
func prewarm_props() -> void:
	var holder := Node3D.new()
	add_child(holder)
	for ci in 4:
		for m in props.meshes[ci].size():
			Scatter.attach_one(holder, ci * 16 + m, PackedFloat32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0]), props, look_node)
	holder.queue_free()


func _each_node(f: Callable) -> void:
	var stack: Array[QuadChunk] = _roots.duplicate()
	while not stack.is_empty():
		var n: QuadChunk = stack.pop_back()
		f.call(n)
		stack.append_array(n.children)


# ---------------------------------------------------------------- build queue

func _enqueue(n: QuadChunk) -> void:
	n.state = QuadChunk.State.QUEUED
	_pending.append(n)


func _dispatch(all: bool) -> void:
	# drop dead entries lazily, then start the nearest pending chunks
	var limit := 100000 if all else max_inflight
	while _inflight.size() < limit and not _pending.is_empty():
		var best := -1
		var bd := INF
		for i in _pending.size():
			var n := _pending[i]
			if n.dead:
				continue
			if n.dist < bd:
				bd = n.dist
				best = i
		if best < 0:
			_pending.clear()
			return
		var c := _pending[best]
		_pending.remove_at(best)
		c.state = QuadChunk.State.BUILDING
		var with_props := scatter_enabled and c.level >= 6
		c.task_id = WorkerThreadPool.add_task(ChunkBuilder.build.bind(terrain, c, _props_counts, props.scales, props, with_props), false, "chunk")
		_inflight.append(c)


func _finalize(budget: int, wait: bool) -> void:
	var t0 := Time.get_ticks_usec()
	var i := 0
	while i < _inflight.size():
		var n := _inflight[i]
		if not wait and not WorkerThreadPool.is_task_completed(n.task_id):
			i += 1
			continue
		if not wait and budget > 0 and Time.get_ticks_usec() - t0 > budget:
			break
		WorkerThreadPool.wait_for_task_completion(n.task_id)
		_inflight.remove_at(i)
		if n.dead or n.generation != _generation:
			if n.result.has("mmis"):
				for m in n.result["mmis"]:
					m.free()
			n.result = {}
			continue
		_create_mesh(n)


func _attach_props(budget: int, flush: bool) -> void:
	var t0 := Time.get_ticks_usec()
	while not _prop_queue.is_empty():
		if not flush and Time.get_ticks_usec() - t0 > budget:
			break
		var e: Array = _prop_queue.pop_front()
		var n: QuadChunk = e[0]
		var m: Node = e[1]
		if n.dead or n.mesh_inst == null:
			m.free()
			continue
		var ta := Time.get_ticks_usec()
		n.mesh_inst.add_child(m)
		prof_attach_max = maxi(prof_attach_max, Time.get_ticks_usec() - ta)


func _create_mesh(n: QuadChunk) -> void:
	var tm0 := Time.get_ticks_usec()
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, n.result["arrays"], [], {}, SURF_FLAGS)
	var mi := MeshInstance3D.new()
	mi.mesh = am
	mi.position = n.origin
	mi.visible = false
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if n.level >= shadow_min_level else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if terrain_material:
		mi.material_override = terrain_material
	mi.set_instance_shader_parameter("lod_level", n.level)
	add_child(mi)
	var tm1 := Time.get_ticks_usec()
	prof_mesh_max = maxi(prof_mesh_max, tm1 - tm0)
	if n.result.has("mmis"):
		n.pending_mmis = n.result["mmis"]
	n.mesh_inst = mi
	built_count += 1
	if flash_new:
		var fm := StandardMaterial3D.new()
		fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		fm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		fm.albedo_color = Color(1.0, 1.0, 1.0, 0.8)
		fm.no_depth_test = false
		mi.material_overlay = fm
		_flashes.append([mi, fm, flash_clock])
	n.state = QuadChunk.State.READY
	n.result = {}
	_chunk_total += 1
	_refresh_vis(n)


## Fade out the new-chunk flash overlays (--flash-new); driven by `flash_clock`.
func update_flashes() -> void:
	if _flashes.is_empty():
		return
	var keep: Array = []
	for e in _flashes:
		var mi = e[0]
		if not is_instance_valid(mi) or mi.is_queued_for_deletion():
			continue
		var k := 1.0 - (flash_clock - float(e[2])) / FLASH_SECONDS
		if k <= 0.0:
			mi.material_overlay = null
			continue
		var m: StandardMaterial3D = e[1]
		m.albedo_color = Color(1.0, 1.0, 1.0, 0.8 * k * k)
		keep.append(e)
	_flashes = keep
