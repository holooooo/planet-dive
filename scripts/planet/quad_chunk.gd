class_name QuadChunk
extends RefCounted
## One node of a face quadtree on the cube sphere.
## Face parameters a,b live in [-1,1]; the cube point is mapped to the sphere with an
## equal-angle (tan) warp so chunks stay roughly square. u x v == n for every face
## (right-handed), which fixes triangle winding in ChunkBuilder.

const FACE_N := [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, -1, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]
const FACE_U := [Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0)]
const FACE_V := [Vector3(0, 0, 1), Vector3(0, 1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0), Vector3(1, 0, 0)]

enum State { NONE, QUEUED, BUILDING, READY }

var face := 0
var level := 0
var ix := 0
var iy := 0
var a0 := -1.0
var a1 := 1.0
var b0 := -1.0
var b1 := 1.0
var size := 0.0                 ## approximate edge length in metres
var center_dir := Vector3.UP
var origin := Vector3.ZERO      ## planet-local position of the chunk node (centre on the bare sphere)
var center_pos := Vector3.ZERO  ## planet-local centre including terrain height (for LOD distance)

var parent: QuadChunk = null
var children: Array[QuadChunk] = []
var state := State.NONE
var mesh_inst: MeshInstance3D = null
var task_id := -1
var result: Dictionary = {}
var generation := 0
var dead := false
var dist := 0.0
var show_children := false
var active := false              ## all ancestors show their children
var pending_mmis: Array = []     ## built prop MultiMeshInstance3D nodes, parented when first shown
var shown := false              ## cached MeshInstance3D.visible (avoids engine calls)


func setup(f: int, lv: int, x: int, y: int, radius: float) -> void:
	face = f
	level = lv
	ix = x
	iy = y
	var n := float(1 << lv)
	a0 = -1.0 + 2.0 * x / n
	a1 = -1.0 + 2.0 * (x + 1) / n
	b0 = -1.0 + 2.0 * y / n
	b1 = -1.0 + 2.0 * (y + 1) / n
	size = radius * PI * 0.5 / n
	center_dir = dir_at(f, (a0 + a1) * 0.5, (b0 + b1) * 0.5)
	origin = center_dir * radius


func is_ready() -> bool:
	return state == State.READY


## Unit sphere direction for face parameters (a, b) in [-1,1] (slightly beyond is fine).
static func dir_at(f: int, a: float, b: float) -> Vector3:
	var ta := tan(a * PI * 0.25)
	var tb := tan(b * PI * 0.25)
	var n: Vector3 = FACE_N[f]
	var u: Vector3 = FACE_U[f]
	var v: Vector3 = FACE_V[f]
	return (n + u * ta + v * tb).normalized()
