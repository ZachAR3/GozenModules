extends Control


const MASK_MAX_WIDTH : int = 1024
const MAX_UNDO : int = 20
const MASK_COLOR : Color = Color(0.15, 0.92, 0.55, 0.48)
const ONION_COLOR : Color = Color(1.0, 0.55, 0.15, 0.30)

signal hint_changed(has_pixels : bool)
signal brush_size_changed(new_size : float)

var brush_radius : float = 24.0
var erase_mode : bool = false
var show_onion_skin : bool = true
var preview_mode : int = 0 # 0 = Paint, 1 = Checker, 2 = Alpha, 3 = Cutout

var _frame_tex : ImageTexture = null
var _frame_size : Vector2i = Vector2i(16, 9)
var _mask_img : Image = null
var _overlay_img : Image = null
var _mask_tex : ImageTexture = null
var _onion_tex : ImageTexture = null
var _checker_tex : ImageTexture = null
var _preview_textures : Dictionary = {}

var _zoom : float = 1.0
var _pan_offset : Vector2 = Vector2.ZERO
var _is_panning : bool = false
var _pan_last_mouse : Vector2 = Vector2.ZERO
var _undo_stack : Array[PackedByteArray] = []
var _is_painting : bool = false
var _painting_erase : bool = false
var _last_mask_pos : Vector2 = Vector2.ZERO
var _mouse_pos : Vector2 = Vector2(-1000.0, -1000.0)
var _mouse_inside : bool = false
var _mask_dirty : bool = false


func _ready() -> void:
	custom_minimum_size = Vector2(100, 150)
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_CLICK
	mouse_entered.connect(func() -> void:
		_mouse_inside = true
		queue_redraw())
	mouse_exited.connect(func() -> void:
		_mouse_inside = false
		queue_redraw())


func _gui_input(event : InputEvent) -> void:
	if event is InputEventMouseMotion:
		var mm : InputEventMouseMotion = event as InputEventMouseMotion
		_mouse_pos = mm.position
		if _is_panning:
			_pan_offset += mm.position - _pan_last_mouse
			_pan_last_mouse = mm.position
			accept_event()
		elif _is_painting && preview_mode == 0 && _mask_img != null:
			var cur : Vector2 = _screen_to_mask(mm.position)
			_paint_stroke(_last_mask_pos, cur, _painting_erase)
			_last_mask_pos = cur
			_upload_overlay_texture()
		queue_redraw()
		return

	if event is InputEventMouseButton:
		var mb : InputEventMouseButton = event as InputEventMouseButton
		_mouse_pos = mb.position
		if mb.button_index == MOUSE_BUTTON_MIDDLE:
			if mb.pressed && mb.double_click:
				reset_view()
			else:
				_is_panning = mb.pressed
				_pan_last_mouse = mb.position
			accept_event()
			return
		if mb.pressed && (mb.button_index == MOUSE_BUTTON_WHEEL_UP || mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var up : bool = mb.button_index == MOUSE_BUTTON_WHEEL_UP
			if mb.ctrl_pressed:
				_apply_zoom(1.2 if up else (1.0 / 1.2), mb.position)
			else:
				_scale_brush(1.15 if up else (1.0 / 1.15))
			accept_event()
			return
		if preview_mode == 0 && _mask_img != null && (mb.button_index == MOUSE_BUTTON_LEFT || mb.button_index == MOUSE_BUTTON_RIGHT):
			if mb.pressed:
				grab_focus()
				_push_undo()
				_is_painting = true
				_painting_erase = erase_mode || mb.button_index == MOUSE_BUTTON_RIGHT
				_last_mask_pos = _screen_to_mask(mb.position)
				_paint_circle(_last_mask_pos, _painting_erase)
				_upload_overlay_texture()
			elif _is_painting:
				_is_painting = false
				if _mask_dirty:
					_mask_dirty = false
					hint_changed.emit(has_any_mask_pixels())
			queue_redraw()
			accept_event()
		return

	if event is InputEventKey && (event as InputEventKey).pressed:
		var ke : InputEventKey = event as InputEventKey
		if ke.ctrl_pressed && ke.keycode == KEY_Z:
			undo()
			accept_event()
		elif ke.keycode == KEY_0:
			reset_view()
			accept_event()
		elif ke.keycode == KEY_BRACKETLEFT || ke.keycode == KEY_BRACKETRIGHT:
			_scale_brush(0.85 if ke.keycode == KEY_BRACKETLEFT else 1.18)
			accept_event()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.08, 0.08, 0.09))
	if _frame_tex == null:
		var font : Font = ThemeDB.fallback_font
		var msg : String = "Select a video clip to paint rough hints"
		var tw : float = font.get_string_size(msg, HORIZONTAL_ALIGNMENT_CENTER, -1, 13).x
		draw_string(font, Vector2((size.x - tw) * 0.5, size.y * 0.5), msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.65, 0.65, 0.7))
		return

	var dst : Rect2 = _get_image_rect()
	var keys := PackedStringArray(["", "checker", "alpha", "cutout"])
	if preview_mode > 0 && preview_mode < keys.size() && _preview_textures.has(keys[preview_mode]):
		if preview_mode == 3:
			draw_texture_rect(_get_checker_texture(), dst, true)
		draw_texture_rect(_preview_textures[keys[preview_mode]] as Texture2D, dst, false)
		draw_rect(dst, Color(0.3, 0.3, 0.35, 0.8), false, 1.0)
		_draw_zoom_badge()
		return

	draw_texture_rect(_frame_tex, dst, false)
	if show_onion_skin && _onion_tex != null:
		draw_texture_rect(_onion_tex, dst, false, ONION_COLOR)
	if _mask_tex != null:
		draw_texture_rect(_mask_tex, dst, false, MASK_COLOR)
	draw_rect(dst, Color(0.28, 0.28, 0.33, 0.9), false, 1.0)
	_draw_zoom_badge()

	if _mouse_inside && preview_mode == 0 && _mask_img != null && dst.has_point(_mouse_pos):
		var r_screen : float = maxf(2.0, _get_effective_mask_radius() * dst.size.x / float(maxi(1, _mask_img.get_width())))
		var ring : Color = Color(1.0, 0.35, 0.35, 0.95) if erase_mode else Color(0.25, 1.0, 0.65, 0.95)
		draw_arc(_mouse_pos, r_screen, 0.0, TAU, 32, Color(0.0, 0.0, 0.0, 0.75), 3.0)
		draw_arc(_mouse_pos, r_screen, 0.0, TAU, 32, ring, 1.5)


func reset_view() -> void:
	_zoom = 1.0
	_pan_offset = Vector2.ZERO
	queue_redraw()


func set_frame(frame_img : Image, existing_mask : Image = null, onion_mask : Image = null) -> void:
	_undo_stack.clear()
	_preview_textures.clear()
	preview_mode = 0
	if frame_img == null || frame_img.is_empty():
		_frame_tex = null
		_mask_img = null
		_overlay_img = null
		_mask_tex = null
		_onion_tex = null
		queue_redraw()
		return

	_frame_size = Vector2i(frame_img.get_width(), frame_img.get_height())
	_frame_tex = ImageTexture.create_from_image(frame_img)
	var mw : int = mini(MASK_MAX_WIDTH, maxi(16, _frame_size.x))
	var mh : int = maxi(16, int(round(float(mw) * float(_frame_size.y) / float(maxi(1, _frame_size.x)))))
	if existing_mask != null && !existing_mask.is_empty():
		_mask_img = _normalize_mask(existing_mask, mw, mh)
	else:
		_mask_img = Image.create_empty(mw, mh, false, Image.FORMAT_L8)
		_mask_img.fill(Color(0, 0, 0, 1))
	_onion_tex = ImageTexture.create_from_image(_l8_to_white_alpha(onion_mask)) if (onion_mask != null && !onion_mask.is_empty()) else null
	_rebuild_overlay_from_mask()
	queue_redraw()


func set_preview_images(checker_img : Image, alpha_img : Image, cutout_img : Image) -> void:
	_preview_textures.clear()
	for pair : Array in [["checker", checker_img], ["alpha", alpha_img], ["cutout", cutout_img]]:
		var img : Image = pair[1] as Image
		if img != null && !img.is_empty():
			_preview_textures[pair[0]] = ImageTexture.create_from_image(img)
	queue_redraw()


func get_mask_image() -> Image:
	return _mask_img.duplicate() as Image if _mask_img != null else null


func has_any_mask_pixels() -> bool:
	if _mask_img == null:
		return false
	if _overlay_img == null:
		_rebuild_overlay_from_mask()
	return _overlay_img != null && _overlay_img.get_used_rect().has_area()


func clear_mask() -> void:
	if _mask_img == null:
		return
	_push_undo()
	_mask_img.fill(Color(0, 0, 0, 1))
	_overlay_img.fill(Color(1, 1, 1, 0))
	_upload_overlay_texture()
	hint_changed.emit(false)
	queue_redraw()


func apply_mask_copy(src_mask : Image) -> void:
	if _mask_img == null || src_mask == null || src_mask.is_empty():
		return
	_push_undo()
	_mask_img = _normalize_mask(src_mask, _mask_img.get_width(), _mask_img.get_height())
	_rebuild_overlay_from_mask()
	hint_changed.emit(has_any_mask_pixels())
	queue_redraw()


func undo() -> void:
	if _mask_img == null || _undo_stack.is_empty():
		return
	_mask_img = Image.create_from_data(_mask_img.get_width(), _mask_img.get_height(), false, Image.FORMAT_L8, _undo_stack.pop_back())
	_rebuild_overlay_from_mask()
	hint_changed.emit(has_any_mask_pixels())
	queue_redraw()


func _scale_brush(mult : float) -> void:
	brush_radius = clampf(brush_radius * mult, 1.0, 120.0)
	brush_size_changed.emit(brush_radius)
	queue_redraw()


func _normalize_mask(src_mask : Image, mw : int, mh : int) -> Image:
	var copy : Image = src_mask.duplicate() as Image
	if copy.get_format() != Image.FORMAT_L8:
		copy.convert(Image.FORMAT_L8)
	if copy.get_width() != mw || copy.get_height() != mh:
		copy.resize(mw, mh, Image.INTERPOLATE_BILINEAR)
	return copy


func _push_undo() -> void:
	if _mask_img == null:
		return
	_undo_stack.append(_mask_img.get_data())
	if _undo_stack.size() > MAX_UNDO:
		_undo_stack.pop_front()


func _get_base_rect() -> Rect2:
	var aspect : float = float(maxi(1, _frame_size.x)) / float(maxi(1, _frame_size.y))
	var w : float = size.x
	var h : float = w / aspect
	if h > size.y:
		h = size.y
		w = h * aspect
	return Rect2((size.x - w) * 0.5, (size.y - h) * 0.5, w, h)


func _get_image_rect() -> Rect2:
	var base : Rect2 = _get_base_rect()
	var zsize : Vector2 = base.size * _zoom
	return Rect2(base.position + base.size * 0.5 + _pan_offset - zsize * 0.5, zsize)


func _apply_zoom(factor : float, pivot : Vector2) -> void:
	var new_zoom : float = clampf(_zoom * factor, 1.0, 10.0)
	if is_equal_approx(new_zoom, _zoom):
		return
	if new_zoom <= 1.01:
		reset_view()
		return
	var base : Rect2 = _get_base_rect()
	var base_center : Vector2 = base.position + base.size * 0.5
	_pan_offset = pivot + (base_center + _pan_offset - pivot) * (new_zoom / _zoom) - base_center
	_zoom = new_zoom
	queue_redraw()


func _get_effective_mask_radius() -> float:
	if _mask_img == null:
		return brush_radius
	return maxf(0.75, (brush_radius * float(_mask_img.get_width()) / 512.0) / maxf(1.0, _zoom))


func _screen_to_mask(pos : Vector2) -> Vector2:
	var dst : Rect2 = _get_image_rect()
	if dst.size.x <= 0.0 || dst.size.y <= 0.0 || _mask_img == null:
		return Vector2.ZERO
	return Vector2((pos.x - dst.position.x) / dst.size.x * float(_mask_img.get_width()), (pos.y - dst.position.y) / dst.size.y * float(_mask_img.get_height()))


func _paint_stroke(a : Vector2, b : Vector2, erase : bool) -> void:
	var steps : int = maxi(1, int(ceil(a.distance_to(b) / maxf(0.75, _get_effective_mask_radius() * 0.25))))
	for i : int in range(1, steps + 1):
		_paint_circle(a.lerp(b, float(i) / float(steps)), erase)


func _paint_circle(center : Vector2, erase : bool) -> void:
	if _mask_img == null || _overlay_img == null:
		return
	var eff_r : float = _get_effective_mask_radius()
	var r : int = int(ceil(eff_r))
	var r_sq : float = eff_r * eff_r
	var w : int = _mask_img.get_width()
	var h : int = _mask_img.get_height()
	var raw_y0 : int = int(floor(center.y)) - r
	var raw_y1 : int = int(ceil(center.y)) + r
	if raw_y1 < 0 || raw_y0 >= h:
		return
	var y0 : int = maxi(0, raw_y0)
	var y1 : int = mini(h - 1, raw_y1)
	var mask_col := Color(0, 0, 0, 1) if erase else Color(1, 1, 1, 1)
	var ov_col := Color(1, 1, 1, 0) if erase else Color(1, 1, 1, 1)
	for y : int in range(y0, y1 + 1):
		var dy : float = float(y) - center.y
		var rem : float = r_sq - dy * dy
		if rem < 0.0:
			continue
		var dx : float = sqrt(rem)
		var raw_x0 : int = int(ceil(center.x - dx))
		var raw_x1 : int = int(floor(center.x + dx))
		if raw_x1 < 0 || raw_x0 >= w:
			continue
		var x0 : int = maxi(0, raw_x0)
		var x1 : int = mini(w - 1, raw_x1)
		if x1 >= x0:
			var span := Rect2i(x0, y, x1 - x0 + 1, 1)
			_mask_img.fill_rect(span, mask_col)
			_overlay_img.fill_rect(span, ov_col)
			_mask_dirty = true


func _rebuild_overlay_from_mask() -> void:
	_overlay_img = _l8_to_white_alpha(_mask_img) if _mask_img != null else null
	_upload_overlay_texture()


func _upload_overlay_texture() -> void:
	if _overlay_img == null:
		_mask_tex = null
	elif _mask_tex != null && _mask_tex.get_size() == Vector2(_overlay_img.get_size()):
		_mask_tex.update(_overlay_img)
	else:
		_mask_tex = ImageTexture.create_from_image(_overlay_img)


func _l8_to_white_alpha(l8 : Image) -> Image:
	# L8 -> LA8 gives [L, 255] per pixel; shifting by one byte turns it into [255, L] natively
	var la : Image = l8.duplicate() as Image
	if la.get_format() != Image.FORMAT_L8:
		la.convert(Image.FORMAT_L8)
	la.convert(Image.FORMAT_LA8)
	var data : PackedByteArray = la.get_data()
	var shifted := PackedByteArray([255])
	shifted.append_array(data.slice(0, data.size() - 1))
	return Image.create_from_data(la.get_width(), la.get_height(), false, Image.FORMAT_LA8, shifted)


func _draw_zoom_badge() -> void:
	if _zoom <= 1.01 && _pan_offset.length_squared() < 4.0:
		return
	var font : Font = ThemeDB.fallback_font
	var text : String = "%.1fx  (0 to reset)" % _zoom
	draw_rect(Rect2(6, 6, font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 12, 20), Color(0, 0, 0, 0.65))
	draw_string(font, Vector2(12, 20), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.92, 0.92, 0.95))


func _get_checker_texture() -> ImageTexture:
	if _checker_tex == null:
		var img : Image = Image.create_empty(24, 24, false, Image.FORMAT_RGB8)
		img.fill(Color(0.28, 0.28, 0.30))
		img.fill_rect(Rect2i(12, 0, 12, 12), Color(0.18, 0.18, 0.20))
		img.fill_rect(Rect2i(0, 12, 12, 12), Color(0.18, 0.18, 0.20))
		_checker_tex = ImageTexture.create_from_image(img)
	return _checker_tex
