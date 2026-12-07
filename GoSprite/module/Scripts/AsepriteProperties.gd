extends VBoxContainer


const AsepriteDocument = preload("res://modules/gosprite/Scripts/AsepriteDocument.gd")
const AsepriteSettings = preload("res://modules/gosprite/Scripts/AsepriteSettings.gd")
const AsepriteRuntime = preload("res://modules/gosprite/Scripts/AsepriteRuntime.gd")

const STATIC_OPTIONS : Array = [
	["DirectionOption", "direction", -1, ["Auto (From Tag)", "Forward", "Reverse", "Ping-Pong", "Ping-Pong Reverse"]],
	["LoopOption", "loop_mode", 0, ["Auto (From Tag)", "Loop", "Hold Last Frame", "Clear After End"]],
	["FilterOption", "filter_mode", 0, ["Nearest (Pixel Art)", "Linear"]],
	["ScaleModeOption", "scale_mode", 0, ["Fit", "Integer Fit", "Fill", "Original Size"]],
	["BgModeOption", "background_mode", 0, ["Transparent", "Solid Color"]],
]

var _file_id : int = -1
var _doc : AsepriteDocument = null
var _settings : AsepriteSettings = null
var _textures : Array[ImageTexture] = []
var _sequence : Array[Dictionary] = []
var _runtime : Node = null
var _updating : bool = false
var _playing : bool = true
var _embedded : bool = false
var _preview_ms : float = 0.0
var _preview_idx : int = 0

@onready var _content_scroll : ScrollContainer = %ContentScroll
@onready var _content_vbox : VBoxContainer = $ContentScroll/ContentVBox
@onready var _preview_rect : TextureRect = %PreviewRect
@onready var _frame_label : Label = %FrameLabel


func _ready() -> void:
	for spec : Array in STATIC_OPTIONS:
		var opt : OptionButton = get_node("%" + str(spec[0])) as OptionButton
		opt.clear()
		var labels : Array = spec[3] as Array
		for i : int in labels.size(): opt.add_item(str(labels[i]), i)
		var prop : String = str(spec[1])
		var off : int = int(spec[2])
		opt.item_selected.connect(func(i : int) -> void:
			if prop == "background_mode": %BgColorPicker.visible = i == AsepriteSettings.BackgroundMode.SOLID_COLOR
			_set_prop(prop, i + off))

	%PlayButton.pressed.connect(func() -> void:
		_playing = !_playing
		%PlayButton.text = "Pause" if _playing else "Play")
	%SingleFrameCheck.toggled.connect(func(v : bool) -> void:
		%SingleFrameRow.visible = v
		_set_prop("single_frame", v))
	%SingleFrameSpin.value_changed.connect(func(v : float) -> void: _set_prop("single_frame_index", maxi(0, int(v))))
	%TagOption.item_selected.connect(func(i : int) -> void: _set_prop("tag_name", str(%TagOption.get_item_metadata(i))))
	%SpeedSpin.value_changed.connect(func(v : float) -> void: _set_prop("speed", v))
	%ScaleMultSpin.value_changed.connect(func(v : float) -> void: _set_prop("scale_multiplier", v))
	%BgColorPicker.color_changed.connect(func(c : Color) -> void: _set_prop("background_color", c))
	%SliceOption.item_selected.connect(func(i : int) -> void: _set_prop("slice_name", str(%SliceOption.get_item_metadata(i)), true))
	%IncludeHiddenCheck.toggled.connect(func(v : bool) -> void:
		if _updating || _settings == null: return
		_settings.include_hidden_layers = v
		_settings.layer_visibility.clear()
		_commit(true))
	%ApplyClipsButton.pressed.connect(func() -> void:
		var n : int = AsepriteRuntime.instance.apply_duration_to_clips(_file_id)
		NotificationManager.info("Updated duration on %d clip(s)." % n if n > 0 else "No timeline clips found using this file."))
	%SplitTagsButton.pressed.connect(func() -> void: AsepriteRuntime.instance.split_tags_to_media(_file_id))
	%ReloadButton.pressed.connect(func() -> void: AsepriteRuntime.instance.reload_file(_file_id))
	%ResetButton.pressed.connect(func() -> void:
		if _settings != null:
			_settings.reset()
			_commit(true))

	if _embedded:
		set_embedded_mode(true)
	_connect_runtime()
	if _runtime == null:
		_connect_runtime.call_deferred()
	if _file_id != -1:
		load_file(_file_id)
	else:
		clear_file()


func _process(delta : float) -> void:
	if !_playing || _sequence.is_empty() || _textures.is_empty() || _settings == null || _settings.single_frame || !is_visible_in_tree():
		return
	_preview_ms += delta * 1000.0 * maxf(0.01, _settings.speed)
	var step_ms : float = maxf(1.0, float(_sequence[_preview_idx].get("duration_ms", 100)))
	if _preview_ms >= step_ms:
		_preview_ms = fmod(_preview_ms, step_ms)
		_preview_idx = (_preview_idx + 1) % _sequence.size()
		_update_preview_frame()


func set_embedded_mode(embedded : bool) -> void:
	_embedded = embedded
	if !is_node_ready(): return
	var target : Node = self if embedded else _content_scroll
	if _content_vbox.get_parent() != target:
		_content_vbox.reparent(target, false)
	_content_scroll.visible = !embedded && _file_id != -1
	_content_vbox.visible = !embedded || _file_id != -1
	size_flags_vertical = Control.SIZE_SHRINK_BEGIN if embedded else Control.SIZE_EXPAND_FILL


func load_file(file_id : int) -> void:
	_file_id = file_id
	if !is_node_ready():
		return
	_connect_runtime()
	if AsepriteRuntime.instance == null || !FileLogic.has(file_id):
		clear_file()
		return
	_doc = AsepriteRuntime.instance.get_document(file_id)
	_settings = AsepriteRuntime.instance.get_settings(file_id)
	if _doc == null || _settings == null:
		clear_file()
		return
	%EmptyLabel.visible = false
	_content_vbox.visible = true
	_content_scroll.visible = !_embedded
	_populate_ui()


func clear_file() -> void:
	_file_id = -1
	_doc = null
	_settings = null
	_textures = []
	_sequence = []
	if !is_node_ready():
		return
	%EmptyLabel.visible = !_embedded
	_content_scroll.visible = false
	if _embedded:
		_content_vbox.visible = false


func _connect_runtime() -> void:
	var rt : Node = AsepriteRuntime.instance
	if rt == null || !is_instance_valid(rt) || rt == _runtime: return
	_runtime = rt
	rt.file_updated.connect(func(fid : int) -> void:
		if fid == _file_id: load_file(fid))
	rt.files_changed.connect(func() -> void:
		if _file_id != -1 && !FileLogic.has(_file_id): clear_file())


func _set_prop(prop : String, value : Variant, recomposite : bool = false) -> void:
	if _updating || _settings == null: return
	_settings.set(prop, value)
	_commit(recomposite)


func _commit(recomposite : bool) -> void:
	if !_updating && _file_id != -1 && _settings != null && AsepriteRuntime.instance != null:
		AsepriteRuntime.instance.update_settings(_file_id, _settings, recomposite)


func _fill_meta_option(opt : OptionButton, default_text : String, labels : PackedStringArray, metas : PackedStringArray, selected : String) -> void:
	opt.clear()
	opt.add_item(default_text, 0)
	opt.set_item_metadata(0, "")
	var pick : int = 0
	for i : int in labels.size():
		opt.add_item(labels[i], i + 1)
		opt.set_item_metadata(i + 1, metas[i])
		if metas[i] == selected: pick = i + 1
	opt.select(pick)


func _populate_ui() -> void:
	_updating = true
	var file : FileData = FileLogic.get_data(_file_id)
	var dur_f : int = file.duration if file != null else 1
	%TitleLabel.text = file.nickname if file != null else _doc.source_path.get_file()
	%MetaLabel.text = "%dx%d | %d frames | %d-bit | %.2fs (%df)" % [_doc.width, _doc.height, _doc.get_frame_count(), _doc.color_depth, float(dur_f) / maxf(1.0, Project.get_framerate()), dur_f]

	%SingleFrameCheck.button_pressed = _settings.single_frame
	%SingleFrameRow.visible = _settings.single_frame
	var max_f : int = maxi(0, _doc.get_frame_count() - 1)
	%SingleFrameSpin.max_value = max_f
	%SingleFrameSpin.value = clampi(_settings.single_frame_index, 0, max_f)

	var tag_lbls := PackedStringArray()
	var tag_metas := PackedStringArray()
	for t : Dictionary in _doc.tags:
		var n : String = str(t.get("name", ""))
		tag_lbls.append("%s (%d..%d)" % [n, int(t.get("from", 0)), int(t.get("to", 0))])
		tag_metas.append(n)
	_fill_meta_option(%TagOption, "All Frames (0..%d)" % max_f, tag_lbls, tag_metas, _settings.tag_name)

	for spec : Array in STATIC_OPTIONS:
		var opt : OptionButton = get_node("%" + str(spec[0])) as OptionButton
		opt.select(clampi(int(_settings.get(str(spec[1]))) - int(spec[2]), 0, opt.item_count - 1))
	%SpeedSpin.value = _settings.speed
	%ScaleMultSpin.value = _settings.scale_multiplier
	%BgColorPicker.color = _settings.background_color
	%BgColorPicker.visible = _settings.background_mode == AsepriteSettings.BackgroundMode.SOLID_COLOR

	%SliceRow.visible = !_doc.slices.is_empty()
	var slice_names := PackedStringArray()
	for s : Dictionary in _doc.slices: slice_names.append(str(s.get("name", "")))
	_fill_meta_option(%SliceOption, "Full Canvas", slice_names, slice_names, _settings.slice_name)

	%LayersSection.visible = !_doc.layers.is_empty()
	%IncludeHiddenCheck.button_pressed = _settings.include_hidden_layers
	for child : Node in %LayersList.get_children(): child.queue_free()
	for i : int in _doc.layers.size():
		var layer : Dictionary = _doc.layers[i]
		var is_ref : bool = _doc.is_reference_layer(i)
		var cb := CheckBox.new()
		cb.text = "  ".repeat(int(layer.get("child_level", 0))) + ("[Group] " if int(layer.get("type", 0)) == 1 else "") + ("[Reference] " if is_ref else "") + str(layer.get("name", "Layer %d" % i))
		cb.button_pressed = bool(_settings.layer_visibility.get(i, !is_ref && (_settings.include_hidden_layers || bool(layer.get("visible", true)))))
		cb.toggled.connect(func(v : bool) -> void:
			if _updating || _settings == null: return
			_settings.layer_visibility[i] = v
			_commit(true))
		%LayersList.add_child(cb)

	%SplitTagsButton.disabled = _doc.tags.is_empty()
	_updating = false
	_textures = AsepriteRuntime.instance.get_frame_textures(_file_id)
	_sequence = _doc.get_playback_sequence(_settings.tag_name, _settings.direction)
	_preview_ms = 0.0
	_preview_idx = 0
	%PreviewBg.color = _settings.background_color if _settings.background_mode == AsepriteSettings.BackgroundMode.SOLID_COLOR else Color(0.11, 0.11, 0.13)
	_preview_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if _settings.filter_mode == AsepriteSettings.FilterMode.NEAREST else CanvasItem.TEXTURE_FILTER_LINEAR
	_update_preview_frame()


func _update_preview_frame() -> void:
	if _textures.is_empty():
		_preview_rect.texture = null
		_frame_label.text = "Frame 0 / 0"
		return
	if _settings.single_frame:
		var idx : int = clampi(_settings.single_frame_index, 0, _textures.size() - 1)
		_preview_rect.texture = _textures[idx]
		_frame_label.text = "Single Frame #%d" % idx
		return
	if _sequence.is_empty(): return
	_preview_idx = clampi(_preview_idx, 0, _sequence.size() - 1)
	var fidx : int = int(_sequence[_preview_idx].get("frame_index", 0))
	_preview_rect.texture = _textures[fidx]
	_frame_label.text = "Frame %d / %d (#%d)" % [_preview_idx + 1, _sequence.size(), fidx]
