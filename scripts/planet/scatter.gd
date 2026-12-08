class_name Scatter
extends RefCounted
## Deterministic prop scattering (trees, rocks, grass, flowers).
## Candidates live on a fixed per-category lattice of the cube face (cell level `g`), so a
## prop keeps the same position whichever chunk LOD owns it - only its height snaps to that
## chunk's mesh. generate() is thread-safe and runs inside the chunk build task;
## attach() creates the MultiMeshInstance3D nodes on the main thread.

const CATS := [
	{"name": "tree", "g": 12, "max_size": 600.0, "range": 1300.0, "target": 10.0, "shadow": true},
	{"name": "rock", "g": 12, "max_size": 600.0, "range": 900.0, "target": 2.0, "shadow": true},
	{"name": "grass", "g": 15, "max_size": 130.0, "range": 110.0, "target": 0.9, "shadow": false},
	{"name": "flower", "g": 14, "max_size": 250.0, "range": 170.0, "target": 0.6, "shadow": false},
]
const P_MAX := [0.34, 0.24, 0.6, 0.2]

static func _mix(x: int) -> int:
	x = ((x ^ (x >> 15)) * 0x2C1B3C6D) & 0xFFFFFFFF
	x = ((x ^ (x >> 12)) * 0x297A2D39) & 0xFFFFFFFF
	return x ^ (x >> 15)


static func _rnd(h: int, k: int) -> float:
	return float(_mix((h + k * 0x9E3779B1) & 0xFFFFFFFF) & 0xFFFFFF) / 16777216.0


## Returns {cat*16+model: PackedFloat32Array(12 floats per instance)}.
## hs: (W*W) sample heights incl. 1-sample border; normals: (V*V) vertex normals.
static func generate(terrain: TerrainHeight, n: QuadChunk, hs: PackedFloat32Array, normals: PackedVector3Array,
		counts: Array, scales: Array) -> Dictionary:
	var out := {}
	var R := terrain.radius
	var sea := terrain.sea_level
	var water := sea + 6.0 if sea > 0.0 else 4.0
	var N := ChunkBuilder.N
	var W := N + 3
	var V := N + 1
	var salt := terrain.seed_value & 0xFFFFFF
	var span_a := n.a1 - n.a0
	var span_b := n.b1 - n.b0
	for ci in CATS.size():
		var c: Dictionary = CATS[ci]
		if n.size > float(c["max_size"]):
			continue
		var g: int = c["g"]
		var cells := 1 << g
		var inv := 2.0 / cells
		var i0 := clampi(int(floorf((n.a0 + 1.0) / inv)), 0, cells - 1)
		var i1 := clampi(int(ceilf((n.a1 + 1.0) / inv)) - 1, i0, cells - 1)
		var j0 := clampi(int(floorf((n.b0 + 1.0) / inv)), 0, cells - 1)
		var j1 := clampi(int(ceilf((n.b1 + 1.0) / inv)) - 1, j0, cells - 1)
		var pmax: float = P_MAX[ci]
		var mcount: int = counts[ci]
		var scl: PackedFloat32Array = scales[ci]
		for cj in range(j0, j1 + 1):
			for cii in range(i0, i1 + 1):
				var hh := _mix((n.face * 0x1F3D5B79 + g * 0x2545F491 + cii * 0x9E3779B1 + cj * 0x85EBCA6B + ci * 0x27D4EB2F + salt * 0x165667B1) & 0xFFFFFFFF)
				var rp := _rnd(hh, 1)
				if rp > pmax:
					continue
				var a := -1.0 + (cii + _rnd(hh, 2)) * inv
				var b := -1.0 + (cj + _rnd(hh, 3)) * inv
				if a < n.a0 or a >= n.a1 or b < n.b0 or b >= n.b1:
					continue
				# bilinear height / normal from this chunk's own mesh grid
				var fa := (a - n.a0) / span_a * N
				var fb := (b - n.b0) / span_b * N
				var x0 := mini(int(fa), N - 1)
				var y0 := mini(int(fb), N - 1)
				var tx := fa - x0
				var ty := fb - y0
				var s00 := (y0 + 1) * W + x0 + 1
				var h := lerpf(lerpf(hs[s00], hs[s00 + 1], tx), lerpf(hs[s00 + W], hs[s00 + W + 1], tx), ty)
				if h < water or h > 2600.0:
					continue
				var v00 := y0 * V + x0
				var nrm := (normals[v00].lerp(normals[v00 + 1], tx)).lerp(normals[v00 + V].lerp(normals[v00 + V + 1], tx), ty).normalized()
				var dir := QuadChunk.dir_at(n.face, a, b)
				var slope := acos(clampf(nrm.dot(dir), -1.0, 1.0))
				var prob := 0.0
				var moist := terrain.moisture(dir)
				var forest := smoothstep(0.0, 0.35, moist)
				match ci:
					0: # tree
						if slope < 0.5 and h < 1700.0:
							prob = 0.3 * forest * (1.0 - smoothstep(1200.0, 1700.0, h)) * (1.0 - smoothstep(0.3, 0.5, slope))
					1: # rock
						if slope < 1.2:
							prob = 0.03 + 0.2 * smoothstep(0.3, 0.9, slope) + 0.04 * (1.0 - forest)
					2: # grass
						if slope < 0.6 and h < 1500.0:
							prob = 0.55 * (1.0 - 0.5 * forest) * (1.0 - smoothstep(0.35, 0.6, slope))
					3: # flower
						if slope < 0.35 and h < 900.0:
							prob = 0.18 * (1.0 - smoothstep(0.2, 0.55, moist)) * (1.0 - smoothstep(0.2, 0.35, slope))
				if rp > prob:
					continue
				var model := int(_rnd(hh, 4) * mcount) % mcount
				var up := dir
				if ci == 1:
					up = dir.lerp(nrm, 0.6).normalized()
				var ref := Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.UP
				var xv := ref.cross(up).normalized()
				var zv := xv.cross(up)
				var yaw := _rnd(hh, 5) * TAU
				var xr := xv * cos(yaw) + zv * sin(yaw)
				var zr := xr.cross(up)
				var base := scl[model]
				var sx := 1.0
				var sy := 1.0
				var sz := 1.0
				match ci:
					0:
						sx = _rnd(hh, 6) * 0.75 + 0.75
						sy = sx * (0.9 + 0.3 * _rnd(hh, 7))
						sz = sx
					1:
						sx = 0.6 + _rnd(hh, 6) * 1.2
						sz = sx * (0.7 + 0.5 * _rnd(hh, 7))
						sy = 0.5 + _rnd(hh, 8) * 0.7
					_:
						sx = 0.7 + _rnd(hh, 6) * 0.8
						sy = sx
						sz = sx
				sx *= base
				sy *= base
				sz *= base
				var pos := dir * (R + h) - n.origin
				if ci == 1:
					pos -= up * 0.25 * sy
				var key := ci * 16 + model
				var buf: PackedFloat32Array = out.get(key, PackedFloat32Array())
				buf.append_array(PackedFloat32Array([
					xr.x * sx, up.x * sy, zr.x * sz, pos.x,
					xr.y * sx, up.y * sy, zr.y * sz, pos.y,
					xr.z * sx, up.z * sy, zr.z * sz, pos.z]))
				out[key] = buf
	return out


## Main thread: create one MultiMeshInstance3D child for the buffer `key` (= cat*16 + model).
static func attach_one(parent: Node3D, key: int, buf: PackedFloat32Array, lib: PropLibrary, look: Node) -> void:
	var ci: int = key / 16
	var model: int = key % 16
	var c: Dictionary = CATS[ci]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = lib.mesh_for(ci, model)
	mm.instance_count = buf.size() / 12
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "%s_%d" % [c["name"], model]
	mmi.multimesh = mm
	mmi.visibility_range_end = c["range"]
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if c["shadow"] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mmi)
	# Look.style_props duplicates the mesh; do it once per (cat, model) and reuse the result
	if look != null and look.has_method("style_props"):
		if lib.styled.has(key):
			mm.mesh = lib.styled[key]
		else:
			look.style_props(mmi)
			lib.styled[key] = mm.mesh


## Worker-thread safe: build the (not yet parented) MultiMeshInstance3D nodes for generated
## buffers. Uses lib.styled (filled by Planet.prewarm_props) so Look's toon meshes are reused.
static func make_nodes(props: Dictionary, lib: PropLibrary) -> Array:
	var out: Array = []
	for key in props:
		var buf: PackedFloat32Array = props[key]
		var ci: int = key / 16
		var model: int = key % 16
		var c: Dictionary = CATS[ci]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = lib.styled.get(key, lib.mesh_for(ci, model))
		mm.instance_count = buf.size() / 12
		mm.buffer = buf
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "%s_%d" % [c["name"], model]
		mmi.multimesh = mm
		mmi.visibility_range_end = c["range"]
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if c["shadow"] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		out.append(mmi)
	return out
