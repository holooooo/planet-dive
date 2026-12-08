class_name ChunkBuilder
extends RefCounted
## Builds the mesh arrays (and scatter buffers) of one quadtree chunk. Pure function of
## (terrain, chunk) so it is safe to run on WorkerThreadPool and deterministic.
## Vertex layout per contract: VERTEX chunk-local, NORMAL, COLOR(r=h/3500, g=0, b=slope),
## CUSTOM0 = (unit dir xyz, level/16). 33x33 grid + 4 skirts.

const N := 32                 # quads per side
const V := N + 1              # vertices per side
const W := N + 3              # height samples per side (1-sample border for normals)


static func build(terrain: TerrainHeight, n: QuadChunk, counts: Array, scales: Array, lib: PropLibrary, with_props: bool) -> void:
	var R := terrain.radius
	var fn: Vector3 = QuadChunk.FACE_N[n.face]
	var fu: Vector3 = QuadChunk.FACE_U[n.face]
	var fv: Vector3 = QuadChunk.FACE_V[n.face]
	var da := (n.a1 - n.a0) / N
	var db := (n.b1 - n.b0) / N
	var ta := PackedFloat32Array()
	var tb := PackedFloat32Array()
	ta.resize(W)
	tb.resize(W)
	for i in W:
		ta[i] = tan((n.a0 + (i - 1) * da) * PI * 0.25)
		tb[i] = tan((n.b0 + (i - 1) * db) * PI * 0.25)
	var dirs := PackedVector3Array()
	var pos := PackedVector3Array()
	var hs := PackedFloat32Array()
	dirs.resize(W * W)
	pos.resize(W * W)
	hs.resize(W * W)
	for j in W:
		var bv := fv * tb[j] + fn
		for i in W:
			var d := (bv + fu * ta[i]).normalized()
			var h := terrain.height(d)
			var s := j * W + i
			dirs[s] = d
			hs[s] = h
			pos[s] = d * (R + h)

	var skirt := n.size * 0.05 + 0.3
	var nv := V * V + 4 * V
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var cust := PackedFloat32Array()
	verts.resize(nv)
	norms.resize(nv)
	cols.resize(nv)
	cust.resize(nv * 4)
	var origin := n.origin
	var lv := float(n.level) / 16.0
	var inv_h := 1.0 / TerrainHeight.MAX_HEIGHT
	var normals_grid := PackedVector3Array()
	normals_grid.resize(V * V)
	for j in V:
		for i in V:
			var s := (j + 1) * W + i + 1
			var nm := (pos[s + 1] - pos[s - 1]).cross(pos[s + W] - pos[s - W]).normalized()
			var d := dirs[s]
			var k := j * V + i
			verts[k] = pos[s] - origin
			norms[k] = nm
			normals_grid[k] = nm
			var slope := clampf(acos(clampf(nm.dot(d), -1.0, 1.0)) / (PI * 0.5), 0.0, 1.0)
			cols[k] = Color(clampf(hs[s] * inv_h, 0.0, 1.0), 0.0, slope, 1.0)
			var c4 := k * 4
			cust[c4] = d.x
			cust[c4 + 1] = d.y
			cust[c4 + 2] = d.z
			cust[c4 + 3] = lv
	# skirts: copy of each edge vertex pushed toward the planet centre
	# edge order: 0 bottom (j=0), 1 top (j=N), 2 left (i=0), 3 right (i=N)
	var sb := V * V
	for e in 4:
		for t in V:
			var k := 0
			match e:
				0: k = t
				1: k = N * V + t
				2: k = t * V
				3: k = t * V + N
			var sk := sb + e * V + t
			var dsk := Vector3(cust[k * 4], cust[k * 4 + 1], cust[k * 4 + 2])
			verts[sk] = verts[k] - dsk * skirt
			norms[sk] = norms[k]
			cols[sk] = cols[k]
			var c4 := sk * 4
			cust[c4] = dsk.x
			cust[c4 + 1] = dsk.y
			cust[c4 + 2] = dsk.z
			cust[c4 + 3] = lv

	# indices (clockwise winding seen from outside)
	var idx := PackedInt32Array()
	idx.resize(N * N * 6 + 4 * N * 6)
	var p := 0
	for j in N:
		for i in N:
			var a := j * V + i
			var b := a + V         # +v
			var c := a + 1         # +u
			var d2 := b + 1
			idx[p] = a
			idx[p + 1] = b
			idx[p + 2] = c
			idx[p + 3] = b
			idx[p + 4] = d2
			idx[p + 5] = c
			p += 6
	for e in 4:
		for t in N:
			var e0 := 0
			var e1 := 0
			match e:
				0:
					e0 = t
					e1 = t + 1
				1:
					e0 = N * V + t
					e1 = e0 + 1
				2:
					e0 = t * V
					e1 = e0 + V
				3:
					e0 = t * V + N
					e1 = e0 + V
			var s0 := sb + e * V + t
			var s1 := s0 + 1
			if e == 0 or e == 3:
				idx[p] = e0
				idx[p + 1] = e1
				idx[p + 2] = s0
				idx[p + 3] = e1
				idx[p + 4] = s1
				idx[p + 5] = s0
			else:
				idx[p] = e1
				idx[p + 1] = e0
				idx[p + 2] = s1
				idx[p + 3] = e0
				idx[p + 4] = s0
				idx[p + 5] = s1
			p += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_CUSTOM0] = cust
	arrays[Mesh.ARRAY_INDEX] = idx
	var res := {"arrays": arrays}
	if with_props:
		var pr := Scatter.generate(terrain, n, hs, normals_grid, counts, scales)
		if not pr.is_empty():
			res["mmis"] = Scatter.make_nodes(pr, lib)
	n.result = res
