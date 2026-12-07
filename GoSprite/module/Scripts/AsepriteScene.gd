extends Control


const AsepriteDocument = preload("res://modules/gosprite/Scripts/AsepriteDocument.gd")
const AsepriteSettings = preload("res://modules/gosprite/Scripts/AsepriteSettings.gd")
const AsepriteRuntime = preload("res://modules/gosprite/Scripts/AsepriteRuntime.gd")

var _framerate : float = 30.0
var _resolution : Vector2i = Vector2i(1920, 1080)

@onready var _bg_rect : ColorRect = %BackgroundRect
@onready var _sprite_rect : TextureRect = %SpriteRect


func setup(framerate : float, resolution : Vector2i) -> void:
	_framerate = maxf(1.0, framerate)
	_resolution = resolution
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	custom_minimum_size = Vector2(resolution)
	size = Vector2(resolution)
	position = Vector2.ZERO


func update_frame(clip_frame_nr : int, _duration : int, params : Dictionary) -> void:
	var rt : Node = AsepriteRuntime.instance
	var p : Node = get_parent()
	if rt == null || p == null || !p.has_meta("file_id"): return
	var fid : int = int(p.get_meta("file_id", -1))
	var doc : AsepriteDocument = rt.get_document(fid)
	var settings : AsepriteSettings = rt.get_settings(fid)
	var textures : Array[ImageTexture] = rt.get_frame_textures(fid)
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


func _resolve_frame_index(doc : AsepriteDocument, settings : AsepriteSettings, count : int, clip_frame_nr : int, params : Dictionary) -> int:
	if bool(params.get("single_frame", false)): return clampi(int(params.get("frame_index", 0)), 0, count - 1)
	if settings.single_frame: return clampi(settings.single_frame_index, 0, count - 1)

	var tag_ov : String = str(params.get("tag_override", "")).strip_edges()
	var active_tag : String = tag_ov if (!tag_ov.is_empty() && !doc.find_tag(tag_ov).is_empty()) else settings.tag_name
	var seq : Array[Dictionary] = doc.get_playback_sequence(active_tag, settings.direction)
	if seq.is_empty(): return -1

	var total_ms : float = maxf(1.0, AsepriteDocument.sequence_duration_ms(seq))
	var elapsed : float = float(maxi(0, clip_frame_nr)) / _framerate * 1000.0 * maxf(0.0, settings.speed * maxf(0.0, float(params.get("speed_scale", 1.0))))
	var repeat : int = doc.get_tag_repeat(active_tag)
	var step_idx : int = 0
	match settings.loop_mode:
		AsepriteSettings.LoopMode.HOLD_LAST:
			step_idx = seq.size() - 1 if elapsed >= total_ms else AsepriteDocument.step_at_time(seq, elapsed)
		AsepriteSettings.LoopMode.CLEAR_AFTER_END:
			if elapsed >= total_ms: return -1
			step_idx = AsepriteDocument.step_at_time(seq, elapsed)
		_:
			if settings.loop_mode == AsepriteSettings.LoopMode.AUTO && repeat > 0 && elapsed >= total_ms * float(repeat):
				step_idx = seq.size() - 1
			else:
				step_idx = AsepriteDocument.step_at_time(seq, fmod(elapsed, total_ms))
	return int(seq[posmod(step_idx + int(params.get("frame_offset", 0)), seq.size())].get("frame_index", 0))


func _apply_layout(tex_size : Vector2, settings : AsepriteSettings) -> void:
	if tex_size.x <= 0.0 || tex_size.y <= 0.0: return
	var canvas := Vector2(_resolution)
	var fit : float = minf(canvas.x / tex_size.x, canvas.y / tex_size.y)
	var factor : float = 1.0
	match settings.scale_mode:
		AsepriteSettings.ScaleMode.FIT: factor = fit
		AsepriteSettings.ScaleMode.INTEGER_FIT: factor = maxf(1.0, floor(fit)) if fit >= 1.0 else fit
		AsepriteSettings.ScaleMode.FILL: factor = maxf(canvas.x / tex_size.x, canvas.y / tex_size.y)
	var target : Vector2 = tex_size * factor * maxf(0.05, settings.scale_multiplier)
	_sprite_rect.size = target
	_sprite_rect.position = (canvas - target) * 0.5
