class_name PropLibrary
extends RefCounted
## Scans assets/nature/{trees,rocks,grass,flowers} for .glb/.gltf and merges each into one
## ArrayMesh (normalised to the category's target height, base at y=0). Falls back to
## primitive meshes so the demo always runs. Read-only after load() => thread-safe.

const DIRS := ["trees", "rocks", "grass", "flowers"]
const MAX_MODELS := 4

var meshes: Array = [[], [], [], []]            # per category: Array[Mesh]
var scales: Array = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
var styled: Dictionary = {}                      # (cat*16+model) -> Look-styled mesh cache
var source_names: Array = [[], [], [], []]


func counts() -> Array:
	return [meshes[0].size(), meshes[1].size(), meshes[2].size(), meshes[3].size()]


func mesh_for(cat: int, model: int) -> Mesh:
	return meshes[cat][model]


func load_all() -> void:
	for ci in 4:
		var target: float = Scatter.CATS[ci]["target"]
		var dir: String = "res://assets/nature/" + str(DIRS[ci])
		var files: Array = []
		var listing := PackedStringArray()
		if DirAccess.dir_exists_absolute(dir):
			listing = DirAccess.get_files_at(dir)
		for f in listing:
			var ext := f.get_extension().to_lower()
			if ext == "glb" or ext == "gltf":
				files.append(f)
		files.sort()
		for f in files:
			if meshes[ci].size() >= MAX_MODELS:
				break
			var path: String = dir + "/" + f
			if not ResourceLoader.exists(path):
				continue
			var ps := load(path) as PackedScene
			if ps == null:
				continue
			var inst := ps.instantiate()
			var am := ArrayMesh.new()
			_merge(inst, Transform3D.IDENTITY, am)
			inst.free()
			if am.get_surface_count() == 0:
				continue
			var bb := am.get_aabb()
			if bb.size.y < 0.0001:
				continue
			# normalise: base on y=0, centred on xz, scaled so height == target
			var shift := Transform3D(Basis.IDENTITY, Vector3(-(bb.position.x + bb.size.x * 0.5), -bb.position.y, -(bb.position.z + bb.size.z * 0.5)))
			var norm := ArrayMesh.new()
			for s in am.get_surface_count():
				_append(norm, am, s, shift, am.surface_get_material(s))
			norm.resource_path = ""
			meshes[ci].append(norm)
			scales[ci].append(target / bb.size.y)
			source_names[ci].append(f)
		if meshes[ci].is_empty():
			meshes[ci].append(_fallback(ci))
			scales[ci].append(1.0)
			source_names[ci].append("primitive")


func _merge(node: Node, xf: Transform3D, into: ArrayMesh) -> void:
	var t := xf
	if node is Node3D:
		t = xf * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var mi := node as MeshInstance3D
		for s in mi.mesh.get_surface_count():
			_append(into, mi.mesh, s, t, mi.get_active_material(s))
	for c in node.get_children():
		_merge(c, t, into)


## Append surface `s` of `src` (vertices/normals transformed by xf) to `dst`.
func _append(dst: ArrayMesh, src: Mesh, s: int, xf: Transform3D, mat: Material) -> void:
	var arrs := src.surface_get_arrays(s)
	var verts: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX]
	if verts.is_empty():
		return
	var nv := verts.size()
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	var tv := PackedVector3Array()
	tv.resize(nv)
	for i in nv:
		tv[i] = xf * verts[i]
	out[Mesh.ARRAY_VERTEX] = tv
	if arrs[Mesh.ARRAY_NORMAL] != null:
		var ns: PackedVector3Array = arrs[Mesh.ARRAY_NORMAL]
		var tn := PackedVector3Array()
		tn.resize(ns.size())
		var nb := xf.basis.inverse().transposed()
		for i in ns.size():
			tn[i] = (nb * ns[i]).normalized()
		out[Mesh.ARRAY_NORMAL] = tn
	if arrs[Mesh.ARRAY_COLOR] != null:
		out[Mesh.ARRAY_COLOR] = arrs[Mesh.ARRAY_COLOR]
	if arrs[Mesh.ARRAY_TEX_UV] != null:
		out[Mesh.ARRAY_TEX_UV] = arrs[Mesh.ARRAY_TEX_UV]
	if arrs[Mesh.ARRAY_INDEX] != null:
		out[Mesh.ARRAY_INDEX] = arrs[Mesh.ARRAY_INDEX]
	dst.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	if mat != null:
		dst.surface_set_material(dst.get_surface_count() - 1, mat)


func _mat(c: Color, rough := 0.9) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m


func _fallback(ci: int) -> Mesh:
	var am := ArrayMesh.new()
	match ci:
		0: # cone tree: trunk + two foliage cones, ~9 m tall
			var trunk := CylinderMesh.new()
			trunk.top_radius = 0.25
			trunk.bottom_radius = 0.35
			trunk.height = 2.5
			trunk.radial_segments = 6
			trunk.rings = 1
			_append(am, trunk, 0, Transform3D(Basis.IDENTITY, Vector3(0, 1.25, 0)), _mat(Color(0.42, 0.28, 0.18)))
			var cone := CylinderMesh.new()
			cone.top_radius = 0.0
			cone.bottom_radius = 2.4
			cone.height = 5.5
			cone.radial_segments = 8
			cone.rings = 1
			_append(am, cone, 0, Transform3D(Basis.IDENTITY, Vector3(0, 4.5, 0)), _mat(Color(0.24, 0.5, 0.26)))
			cone = cone.duplicate()
			cone.bottom_radius = 1.7
			cone.height = 4.0
			_append(am, cone, 0, Transform3D(Basis.IDENTITY, Vector3(0, 7.0, 0)), _mat(Color(0.3, 0.58, 0.3)))
		1: # low-poly rock, ~1 m radius
			var sph := SphereMesh.new()
			sph.radius = 1.0
			sph.height = 2.0
			sph.radial_segments = 6
			sph.rings = 3
			_append(am, sph, 0, Transform3D(Basis.from_scale(Vector3(1.0, 0.8, 1.0)), Vector3(0, 0.7, 0)), _mat(Color(0.55, 0.52, 0.5), 1.0))
		2: # grass tuft: three thin cones
			var blade := CylinderMesh.new()
			blade.top_radius = 0.0
			blade.bottom_radius = 0.07
			blade.height = 0.9
			blade.radial_segments = 3
			blade.rings = 1
			var gm := _mat(Color(0.45, 0.72, 0.28))
			for k in 3:
				var ang := k * TAU / 3.0
				var b := Basis(Vector3(0, 0, 1), 0.25).rotated(Vector3.UP, ang)
				_append(am, blade, 0, Transform3D(b, Vector3(cos(ang) * 0.08, 0.45, sin(ang) * 0.08)), gm)
		3: # flower: stem + bloom
			var stem := CylinderMesh.new()
			stem.top_radius = 0.015
			stem.bottom_radius = 0.02
			stem.height = 0.45
			stem.radial_segments = 4
			stem.rings = 1
			_append(am, stem, 0, Transform3D(Basis.IDENTITY, Vector3(0, 0.225, 0)), _mat(Color(0.3, 0.6, 0.25)))
			var bloom := SphereMesh.new()
			bloom.radius = 0.1
			bloom.height = 0.14
			bloom.radial_segments = 6
			bloom.rings = 2
			_append(am, bloom, 0, Transform3D(Basis.IDENTITY, Vector3(0, 0.5, 0)), _mat(Color(0.98, 0.86, 0.25)))
	return am
