extends Control


const AsepriteDocument = preload("res://modules/gosprite/Scripts/AsepriteDocument.gd")
const AsepriteSettings = preload("res://modules/gosprite/Scripts/AsepriteSettings.gd")
const AsepriteRuntime = preload("res://modules/gosprite/Scripts/AsepriteRuntime.gd")


# Internal variables

var _framerate : float = 30.0
var _resolution : Vector2i = Vector2i(1920, 1080)

@onready var _bg_rect : ColorRect = %BackgroundRect
@onready var _sprite_rect : TextureRect = %SpriteRect


# GoZenModuleController interface

func setup(framerate : float, resolution : Vector2i) -> void:
	_framerate = maxf(1.0, framerate)
	_resolution = resolution
	custom_minimum_size = Vector2(resolution)
	size = Vector2(resolution)
	position = Vector2.ZERO


func update_frame(clip_frame_nr : int, _duration : int, params : Dictionary) -> void:
	var parent_node : Node = get_parent()
	if AsepriteRuntime.instance == null || parent_node == null || !parent_node.has_meta("file_id"):
		return

	var file_id : int = int(parent_node.get_meta("file_id", -1))
	var doc : AsepriteDocument = AsepriteRuntime.instance.get_document(file_id)
	var settings : AsepriteSettings = AsepriteRuntime.instance.get_settings(file_id)
	var textures : Array[ImageTexture] = AsepriteRuntime.instance.get_frame_textures(file_id)
	if doc == null || settings == null || textures.is_empty():
		_sprite_rect.texture = null
		return

	_bg_rect.visible = settings.background_mode == AsepriteSettings.BackgroundMode.SOLID_COLOR
	_bg_rect.color = settings.background_color

	var frame_idx : int = _resolve_frame_index(doc, settings, textures.size(), clip_frame_nr, params)
	if frame_idx < 0 || frame_idx >= textures.size():
		_sprite_rect.texture = null
		return

	var tex : ImageTexture = textures[frame_idx]
	_sprite_rect.texture = tex
	_sprite_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if settings.filter_mode == AsepriteSettings.FilterMode.NEAREST else CanvasItem.TEXTURE_FILTER_LINEAR
	_sprite_rect.flip_h = bool(params.get("flip_h", false))
	_sprite_rect.flip_v = bool(params.get("flip_v", false))
	_sprite_rect.modulate = params.get("tint", Color.WHITE) as Color
	_apply_layout(tex.get_size(), settings)


func cleanup() -> void:
	_sprite_rect.texture = null


# Internal helpers

func _resolve_frame_index(doc : AsepriteDocument, settings : AsepriteSettings, count : int, clip_frame_nr : int, params : Dictionary) -> int:
	if bool(params.get("single_frame", false)):
		return clampi(int(params.get("frame_index", 0)), 0, count - 1)
	if settings.single_frame:
		return clampi(settings.single_frame_index, 0, count - 1)

	var tag_override : String = str(params.get("tag_override", "")).strip_edges()
	var active_tag : String = tag_override if !tag_override.is_empty() && !doc.find_tag(tag_override).is_empty() else settings.tag_name
	var sequence : Array[Dictionary] = doc.get_playback_sequence(active_tag, settings.direction)
	if sequence.is_empty():
		return -1

	var total_ms : float = 0.0
	for step : Dictionary in sequence:
		total_ms += float(step.get("duration_ms", 100))
	total_ms = maxf(1.0, total_ms)

	var effective_speed : float = maxf(0.0, settings.speed * maxf(0.0, float(params.get("speed_scale", 1.0))))
	var elapsed_ms : float = (float(maxi(0, clip_frame_nr)) / _framerate) * 1000.0 * effective_speed
	var repeat : int = doc.get_tag_repeat(active_tag)
	var step_idx : int = 0

	if settings.loop_mode == AsepriteSettings.LoopMode.HOLD_LAST:
		step_idx = sequence.size() - 1 if elapsed_ms >= total_ms else _step_at_time(sequence, elapsed_ms)
	elif settings.loop_mode == AsepriteSettings.LoopMode.CLEAR_AFTER_END:
		if elapsed_ms >= total_ms:
			return -1
		step_idx = _step_at_time(sequence, elapsed_ms)
	elif settings.loop_mode == AsepriteSettings.LoopMode.AUTO && repeat > 0 && elapsed_ms >= total_ms * float(repeat):
		step_idx = sequence.size() - 1
	else:
		step_idx = _step_at_time(sequence, fmod(elapsed_ms, total_ms))

	var final_idx : int = posmod(step_idx + int(params.get("frame_offset", 0)), sequence.size())
	return int(sequence[final_idx].get("frame_index", 0))


func _step_at_time(sequence : Array[Dictionary], time_ms : float) -> int:
	var acc : float = 0.0
	for i : int in sequence.size():
		acc += float(sequence[i].get("duration_ms", 100))
		if time_ms < acc:
			return i
	return sequence.size() - 1


func _apply_layout(tex_size : Vector2, settings : AsepriteSettings) -> void:
	if tex_size.x <= 0.0 || tex_size.y <= 0.0:
		return

	var canvas := Vector2(_resolution)
	var factor : float = 1.0
	match settings.scale_mode:
		AsepriteSettings.ScaleMode.FIT:
			factor = minf(canvas.x / tex_size.x, canvas.y / tex_size.y)
		AsepriteSettings.ScaleMode.INTEGER_FIT:
			var raw : float = minf(canvas.x / tex_size.x, canvas.y / tex_size.y)
			factor = maxf(1.0, floor(raw)) if raw >= 1.0 else raw
		AsepriteSettings.ScaleMode.FILL:
			factor = maxf(canvas.x / tex_size.x, canvas.y / tex_size.y)

	var target : Vector2 = tex_size * factor * maxf(0.05, settings.scale_multiplier)
	_sprite_rect.size = target
	_sprite_rect.position = (canvas - target) * 0.5
