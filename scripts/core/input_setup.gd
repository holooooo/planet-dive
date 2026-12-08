class_name InputSetup
extends RefCounted
## Registers every input action in code so project.godot stays minimal.

const ACTIONS := {
	"throttle_up": [KEY_W],
	"throttle_down": [KEY_S],
	"roll_left": [KEY_A],
	"roll_right": [KEY_D],
	"boost": [KEY_SHIFT],
	"move_up": [KEY_SPACE],
	"move_down": [KEY_CTRL],
	"debug_lod": [KEY_F1],
	"wireframe": [KEY_F2],
	"random_seed": [KEY_R],
	"enter_seed": [KEY_ENTER, KEY_KP_ENTER],
	"release_mouse": [KEY_ESCAPE],
	"help": [KEY_H],
}


static func ensure() -> void:
	for action in ACTIONS:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for k in ACTIONS[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(action, ev)
