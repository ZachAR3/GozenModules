extends Control


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")
const DevSuiteRuntime = preload("res://modules/gozen_dev/Scripts/DevSuiteRuntime.gd")
const DevCodeRenderer = preload("res://modules/gozen_dev/Scripts/DevCodeRenderer.gd")
const DevMathRenderer = preload("res://modules/gozen_dev/Scripts/DevMathRenderer.gd")
const DevAlgoRenderer = preload("res://modules/gozen_dev/Scripts/DevAlgoRenderer.gd")
const DevGameRenderer = preload("res://modules/gozen_dev/Scripts/DevGameRenderer.gd")


# Internal variables

var _resolution : Vector2i = Vector2i(1920, 1080)
var _cfg : Dictionary = {}
var _progress : float = 0.0
var _bg_opacity : float = 0.94
var _zoom : float = 1.0
var _focus_override : int = 0
var _mono_font : Font = null
var _ui_font : Font = null


# Godot functions

func _ready() -> void:
	_mono_font = DevTheme.get_mono_font()
	_ui_font = DevTheme.get_ui_font()
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	if _cfg.is_empty():
		return
	if _mono_font == null:
		_mono_font = DevTheme.get_mono_font()
	if _ui_font == null:
		_ui_font = DevTheme.get_ui_font()

	var canvas_size := Vector2(_resolution)
	var scaled_size : Vector2 = canvas_size * _zoom
	var draw_rect := Rect2((canvas_size - scaled_size) * 0.5, scaled_size)
	var category : String = str(_cfg.get("category", "code"))

	match category:
		"math":
			DevMathRenderer.draw(self, draw_rect, _cfg, _progress, _bg_opacity, _mono_font, _ui_font)
		"algo":
			DevAlgoRenderer.draw(self, draw_rect, _cfg, _progress, _bg_opacity, _mono_font, _ui_font)
		"gamedev":
			DevGameRenderer.draw(self, draw_rect, _cfg, _progress, _bg_opacity, _mono_font, _ui_font)
		_:
			DevCodeRenderer.draw(self, draw_rect, _cfg, _progress, _bg_opacity, _focus_override, _mono_font, _ui_font)


# GoZenModuleController interface

func setup(_framerate : float, resolution : Vector2i) -> void:
	_resolution = resolution
	custom_minimum_size = Vector2(resolution)
	size = Vector2(resolution)
	position = Vector2.ZERO


func update_frame(clip_frame_nr : int, duration : int, params : Dictionary) -> void:
	var parent_node : Node = get_parent()
	if DevSuiteRuntime.instance == null || parent_node == null || !parent_node.has_meta("file_id"):
		return

	var file_id : int = int(parent_node.get_meta("file_id", -1))
	_cfg = DevSuiteRuntime.instance.call("get_config", file_id) as Dictionary

	if bool(params.get("use_manual_progress", false)):
		_progress = clampf(float(params.get("progress", 1.0)), 0.0, 1.0)
	else:
		var denom : float = float(maxi(1, duration - 1))
		_progress = clampf(float(maxi(0, clip_frame_nr)) / denom, 0.0, 1.0)

	_bg_opacity = clampf(float(params.get("bg_opacity", 0.94)), 0.0, 1.0)
	_zoom = clampf(float(params.get("zoom", 1.0)), 0.4, 2.0)
	_focus_override = int(params.get("focus_line", 0))
	queue_redraw()


func cleanup() -> void:
	_cfg = {}
	queue_redraw()
