class_name FloatingOrigin
extends Node
## Keeps the camera near (0,0,0): when it strays beyond `threshold`, every top-level Node3D of
## the scene (planet, ship, camera...) is shifted by -reference position. Nodes in group
## "float_ignore" and the node named "Look" are skipped (Look follows planet.global_position
## by itself, so shifting it would double-shift its shells).

signal shifted(offset: Vector3)

@export var threshold := 2000.0
var reference: Node3D
var root: Node
var shift_count := 0
var enabled := true     ## recording (jitter_far): false = never shift


func apply() -> void:
	if not enabled or reference == null or root == null:
		return
	var p := reference.global_position
	if p.length() < threshold:
		return
	var off := -p
	for c in root.get_children():
		if c is Node3D and c.name != &"Look" and not c.is_in_group("float_ignore"):
			(c as Node3D).global_position += off
	shift_count += 1
	shifted.emit(off)
