class_name Hud
extends CanvasLayer
## Small clean HUD: top-left stats, bottom-right credit, H = help, Enter = seed entry.

signal seed_submitted(text: String)

var planet: Planet
var ship: Ship
var typing := false

var _info: Label
var _credit: Label
var _help: Label
var _entry: LineEdit
var _accum := 1.0
var _fps := 0.0


func _ready() -> void:
	layer = 10
	var ctrl := Control.new()
	ctrl.set_anchors_preset(Control.PRESET_FULL_RECT)
	ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(ctrl)
	_info = _label(ctrl, 15)
	_info.position = Vector2(16, 12)
	_credit = _label(ctrl, 13)
	_credit.text = "机制拆解 07 · 粑粑柑（梭哈ai版）"
	_credit.modulate = Color(1, 1, 1, 0.7)
	_credit.anchor_left = 1.0
	_credit.anchor_right = 1.0
	_credit.anchor_top = 1.0
	_credit.anchor_bottom = 1.0
	_credit.offset_right = -16.0
	_credit.offset_bottom = -12.0
	_credit.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_credit.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_help = _label(ctrl, 14)
	_help.text = "W/S 油门  A/D 翻滚  鼠标 转向  Shift 加速  空格/Ctrl 升降\nF1 LOD颜色  F2 线框  R 随机种子  Enter 输入种子  Esc 释放鼠标  H 隐藏帮助"
	_help.anchor_top = 1.0
	_help.anchor_bottom = 1.0
	_help.offset_left = 16.0
	_help.offset_bottom = -12.0
	_help.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_entry = LineEdit.new()
	_entry.placeholder_text = "输入种子（数字或文字），回车确认"
	_entry.custom_minimum_size = Vector2(320, 0)
	_entry.anchor_left = 0.5
	_entry.anchor_right = 0.5
	_entry.anchor_top = 0.5
	_entry.anchor_bottom = 0.5
	_entry.offset_left = -160.0
	_entry.offset_right = 160.0
	_entry.offset_top = -20.0
	_entry.offset_bottom = 12.0
	_entry.visible = false
	_entry.text_submitted.connect(_on_entry)
	ctrl.add_child(_entry)


func _label(parent: Control, size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color(1, 1, 1, 0.95))
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
	l.add_theme_constant_override("outline_size", 4)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l


func toggle_help() -> void:
	_help.visible = not _help.visible


func open_seed_entry() -> void:
	typing = true
	_entry.text = ""
	_entry.visible = true
	_entry.grab_focus()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _on_entry(text: String) -> void:
	typing = false
	_entry.visible = false
	_entry.release_focus()
	if text.strip_edges() != "":
		seed_submitted.emit(text.strip_edges())
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _fmt_dist(m: float) -> String:
	return "%.2f km" % (m / 1000.0) if m >= 1000.0 else "%.0f m" % m


func refresh(delta: float) -> void:
	_accum += delta
	_fps = lerpf(_fps, 1.0 / maxf(delta, 0.0001), 0.1)
	if _accum < 0.1 or planet == null or ship == null:
		return
	_accum = 0.0
	var spd := ship.speed
	var spd_s := "%.1f km/s" % (spd / 1000.0) if spd >= 1000.0 else "%.0f m/s" % spd
	_info.text = "高度  %s\n速度  %s\n种子  %d%s\n区块  %d（可见 %d，队列 %d）\n油门  %d%%   LOD色 %s   %d FPS" % [
		_fmt_dist(ship.altitude), spd_s, planet.seed, "  · 海平面 %dm" % planet.sea_level if planet.sea_level > 0.0 else "  · 干涸星球",
		planet.chunk_count(), planet.visible_chunk_count(), planet.pending_count(),
		int(ship.throttle * 100.0), "开" if planet.debug_lod else "关", int(_fps)]
