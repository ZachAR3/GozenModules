extends Control


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")
const DevSuiteRuntime = preload("res://modules/gozen_dev/Scripts/DevSuiteRuntime.gd")
const DevCodeRenderer = preload("res://modules/gozen_dev/Scripts/DevCodeRenderer.gd")
const DevMathRenderer = preload("res://modules/gozen_dev/Scripts/DevMathRenderer.gd")
const DevAlgoRenderer = preload("res://modules/gozen_dev/Scripts/DevAlgoRenderer.gd")
const DevGameRenderer = preload("res://modules/gozen_dev/Scripts/DevGameRenderer.gd")

var _resolution : Vector2i = Vector2i(1920, 1080)
var _cfg : Dictionary = {}
var _progress : float = 0.0
var _bg_opacity : float = 0.94
var _zoom : float = 1.0
var _focus_override : int = 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	if _cfg.is_empty(): return
	var mono : Font = DevTheme.get_mono_font()
	var ui : Font = DevTheme.get_ui_font()
	var canvas_size := Vector2(_resolution)
	var scaled : Vector2 = canvas_size * _zoom
	var draw_rect := Rect2((canvas_size - scaled) * 0.5, scaled)
	match str(_cfg.get("category", "code")):
		"math": DevMathRenderer.draw(self, draw_rect, _cfg, _progress, _bg_opacity, mono, ui)
		"algo": DevAlgoRenderer.draw(self, draw_rect, _cfg, _progress, _bg_opacity, mono, ui)
		"gamedev": DevGameRenderer.draw(self, draw_rect, _cfg, _progress, _bg_opacity, mono, ui)
		_: DevCodeRenderer.draw(self, draw_rect, _cfg, _progress, _bg_opacity, _focus_override, mono, ui)


func setup(_framerate : float, resolution : Vector2i) -> void:
	_resolution = resolution
	custom_minimum_size = Vector2(resolution)
	size = Vector2(resolution)
	position = Vector2.ZERO


func update_frame(clip_frame_nr : int, duration : int, params : Dictionary) -> void:
	var p : Node = get_parent()
	if DevSuiteRuntime.instance == null || p == null || !p.has_meta("file_id"): return
	_cfg = DevSuiteRuntime.instance.call("get_config", int(p.get_meta("file_id", -1))) as Dictionary
	_progress = clampf(float(params.get("progress", 1.0)), 0.0, 1.0) if bool(params.get("use_manual_progress", false)) else clampf(float(maxi(0, clip_frame_nr)) / float(maxi(1, duration - 1)), 0.0, 1.0)
	_bg_opacity = clampf(float(params.get("bg_opacity", 0.94)), 0.0, 1.0)
	_zoom = clampf(float(params.get("zoom", 1.0)), 0.4, 2.0)
	_focus_override = int(params.get("focus_line", 0))
	queue_redraw()


func cleanup() -> void:
	_cfg = {}
	queue_redraw()
