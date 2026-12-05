extends VBoxContainer


const AsepriteDocument = preload("res://modules/gosprite/Scripts/AsepriteDocument.gd")
const AsepriteSettings = preload("res://modules/gosprite/Scripts/AsepriteSettings.gd")
const AsepriteRuntime = preload("res://modules/gosprite/Scripts/AsepriteRuntime.gd")


# Internal variables

var _file_id : int = -1
var _doc : AsepriteDocument = null
var _settings : AsepriteSettings = null
var _textures : Array[ImageTexture] = []
var _sequence : Array[Dictionary] = []

var _runtime : Node = null
var _updating := false
var _playing := true
var _embedded := false
var _preview_ms : float = 0.0
var _preview_idx : int = 0

@onready var _empty_label : Label = %EmptyLabel
@onready var _content_scroll : ScrollContainer = %ContentScroll
@onready var _content_vbox : VBoxContainer = $ContentScroll/ContentVBox
@onready var _title_label : Label = %TitleLabel
@onready var _meta_label : Label = %MetaLabel
@onready var _preview_bg : ColorRect = %PreviewBg
@onready var _preview_rect : TextureRect = %PreviewRect
@onready var _play_button : Button = %PlayButton
@onready var _frame_label : Label = %FrameLabel

@onready var _single_check : CheckBox = %SingleFrameCheck
@onready var _single_row : HBoxContainer = %SingleFrameRow
@onready var _single_spin : SpinBox = %SingleFrameSpin
@onready var _tag_option : OptionButton = %TagOption
@onready var _dir_option : OptionButton = %DirectionOption
@onready var _loop_option : OptionButton = %LoopOption
@onready var _speed_spin : SpinBox = %SpeedSpin
@onready var _filter_option : OptionButton = %FilterOption
@onready var _scale_option : OptionButton = %ScaleModeOption
@onready var _scale_spin : SpinBox = %ScaleMultSpin
@onready var _bg_option : OptionButton = %BgModeOption
@onready var _bg_picker : ColorPickerButton = %BgColorPicker
@onready var _slice_row : HBoxContainer = %SliceRow
@onready var _slice_option : OptionButton = %SliceOption

@onready var _layers_section : VBoxContainer = %LayersSection
@onready var _hidden_check : CheckBox = %IncludeHiddenCheck
@onready var _layers_list : VBoxContainer = %LayersList

@onready var _apply_clips_btn : Button = %ApplyClipsButton
@onready var _split_tags_btn : Button = %SplitTagsButton
@onready var _reload_btn : Button = %ReloadButton
@onready var _reset_btn : Button = %ResetButton


# Godot functions

func _ready() -> void:
	_fill_option(_dir_option, ["Auto (From Tag)", "Forward", "Reverse", "Ping-Pong", "Ping-Pong Reverse"])
	_fill_option(_loop_option, ["Auto (From Tag)", "Loop", "Hold Last Frame", "Clear After End"])
	_fill_option(_filter_option, ["Nearest (Pixel Art)", "Linear"])
	_fill_option(_scale_option, ["Fit", "Integer Fit", "Fill", "Original Size"])
	_fill_option(_bg_option, ["Transparent", "Solid Color"])
	_connect_signals()

	if _embedded:
		set_embedded_mode(true)
	clear_file()

	# Runtime may be added deferred
	_connect_runtime()
	if _runtime == null:
		_connect_runtime.call_deferred()


func _process(delta : float) -> void:
	if !_playing || _sequence.is_empty() || _textures.is_empty() || _settings == null || _settings.single_frame || !is_visible_in_tree():
		return

	_preview_ms += delta * 1000.0 * maxf(0.01, _settings.speed)
	var step_ms : float = maxf(1.0, float(_sequence[_preview_idx].get("duration_ms", 100)))
	if _preview_ms >= step_ms:
		_preview_ms = fmod(_preview_ms, step_ms)
		_preview_idx = (_preview_idx + 1) % _sequence.size()
		_update_preview_frame()


# Public functions

func set_embedded_mode(embedded : bool) -> void:
	_embedded = embedded
	if !is_node_ready():
		return
	if embedded:
		# Move ContentVBox directly into self so FoldableContainer measures its real height
		if _content_vbox.get_parent() == _content_scroll:
			_content_scroll.remove_child(_content_vbox)
			add_child(_content_vbox)
		_content_scroll.visible = false
		_content_vbox.visible = _file_id != -1
		size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	else:
		if _content_vbox.get_parent() == self:
			remove_child(_content_vbox)
			_content_scroll.add_child(_content_vbox)
		_content_vbox.visible = true
		_content_scroll.visible = _file_id != -1
		size_flags_vertical = Control.SIZE_EXPAND_FILL


func load_file(file_id : int) -> void:
	_connect_runtime()
	_file_id = file_id
	if AsepriteRuntime.instance == null || !FileLogic.has(file_id):
		clear_file()
		return

	_doc = AsepriteRuntime.instance.get_document(file_id)
	_settings = AsepriteRuntime.instance.get_settings(file_id)
	if _doc == null || _settings == null:
		clear_file()
		return

	_empty_label.visible = false
	_content_vbox.visible = true
	_content_scroll.visible = !_embedded
	_populate_ui()


func clear_file() -> void:
	_file_id = -1
	_doc = null
	_settings = null
	# Rebind, the arrays are shared with the runtime cache
	_textures = []
	_sequence = []
	_empty_label.visible = !_embedded
	_content_scroll.visible = false
	if _embedded:
		_content_vbox.visible = false


# Internal functions

func _connect_runtime() -> void:
	var rt : Node = AsepriteRuntime.instance
	if rt == null || !is_instance_valid(rt) || rt == _runtime:
		return
	_runtime = rt
	rt.file_updated.connect(_on_runtime_file_updated)
	rt.files_changed.connect(_on_runtime_files_changed)


func _on_runtime_file_updated(fid : int) -> void:
	if fid == _file_id:
		load_file(fid)


func _on_runtime_files_changed() -> void:
	if _file_id != -1 && !FileLogic.has(_file_id):
		clear_file()


func _fill_option(opt : OptionButton, labels : Array[String]) -> void:
	opt.clear()
	for i : int in labels.size():
		opt.add_item(labels[i], i)


func _connect_signals() -> void:
	_play_button.pressed.connect(func() -> void:
		_playing = !_playing
		_play_button.text = "Pause" if _playing else "Play")

	_single_check.toggled.connect(func(v : bool) -> void:
		_single_row.visible = v
		_set_prop("single_frame", v))
	_single_spin.value_changed.connect(func(v : float) -> void: _set_prop("single_frame_index", maxi(0, int(v))))
	_tag_option.item_selected.connect(func(i : int) -> void: _set_prop("tag_name", str(_tag_option.get_item_metadata(i))))
	_dir_option.item_selected.connect(func(i : int) -> void: _set_prop("direction", i - 1))
	_loop_option.item_selected.connect(func(i : int) -> void: _set_prop("loop_mode", i))
	_speed_spin.value_changed.connect(func(v : float) -> void: _set_prop("speed", v))
	_filter_option.item_selected.connect(func(i : int) -> void: _set_prop("filter_mode", i))
	_scale_option.item_selected.connect(func(i : int) -> void: _set_prop("scale_mode", i))
	_scale_spin.value_changed.connect(func(v : float) -> void: _set_prop("scale_multiplier", v))
	_bg_option.item_selected.connect(func(i : int) -> void:
		_bg_picker.visible = i == AsepriteSettings.BackgroundMode.SOLID_COLOR
		_set_prop("background_mode", i))
	_bg_picker.color_changed.connect(func(c : Color) -> void: _set_prop("background_color", c))
	_slice_option.item_selected.connect(func(i : int) -> void: _set_prop("slice_name", str(_slice_option.get_item_metadata(i)), true))
	_hidden_check.toggled.connect(func(v : bool) -> void:
		if _updating || _settings == null: return
		_settings.include_hidden_layers = v
		_settings.layer_visibility.clear()
		_commit(true))

	_apply_clips_btn.pressed.connect(func() -> void:
		var n : int = AsepriteRuntime.instance.apply_duration_to_clips(_file_id)
		NotificationManager.info("Updated duration on %d clip(s)." % n if n > 0 else "No timeline clips found using this file."))
	_split_tags_btn.pressed.connect(func() -> void: AsepriteRuntime.instance.split_tags_to_media(_file_id))
	_reload_btn.pressed.connect(func() -> void: AsepriteRuntime.instance.reload_file(_file_id))
	_reset_btn.pressed.connect(func() -> void:
		if _settings != null:
			_settings.reset()
			_commit(true))


func _set_prop(prop : String, value : Variant, recomposite : bool = false) -> void:
	if _updating || _settings == null:
		return
	_settings.set(prop, value)
	_commit(recomposite)


func _commit(recomposite : bool) -> void:
	if _updating || _file_id == -1 || _settings == null || AsepriteRuntime.instance == null:
		return
	AsepriteRuntime.instance.update_settings(_file_id, _settings, recomposite)


func _populate_ui() -> void:
	_updating = true

	var file : FileData = FileLogic.get_data(_file_id)
	_title_label.text = file.nickname if file != null else _doc.source_path.get_file()
	var dur_f : int = file.duration if file != null else 1
	_meta_label.text = "%dx%d | %d frames | %d-bit | %.2fs (%df)" % [
		_doc.width, _doc.height, _doc.get_frame_count(), _doc.color_depth, float(dur_f) / maxf(1.0, Project.get_framerate()), dur_f]

	_single_check.button_pressed = _settings.single_frame
	_single_row.visible = _settings.single_frame
	_single_spin.max_value = maxi(0, _doc.get_frame_count() - 1)
	_single_spin.value = clampi(_settings.single_frame_index, 0, maxi(0, _doc.get_frame_count() - 1))

	_tag_option.clear()
	_tag_option.add_item("All Frames (0..%d)" % maxi(0, _doc.get_frame_count() - 1), 0)
	_tag_option.set_item_metadata(0, "")
	var tag_sel : int = 0
	for i : int in _doc.tags.size():
		var t : Dictionary = _doc.tags[i]
		var tname : String = str(t.get("name", ""))
		_tag_option.add_item("%s (%d..%d)" % [tname, int(t.get("from", 0)), int(t.get("to", 0))], i + 1)
		_tag_option.set_item_metadata(i + 1, tname)
		if tname == _settings.tag_name:
			tag_sel = i + 1
	_tag_option.select(tag_sel)

	_dir_option.select(clampi(_settings.direction + 1, 0, _dir_option.item_count - 1))
	_loop_option.select(clampi(_settings.loop_mode, 0, _loop_option.item_count - 1))
	_speed_spin.value = _settings.speed
	_filter_option.select(clampi(_settings.filter_mode, 0, _filter_option.item_count - 1))
	_scale_option.select(clampi(_settings.scale_mode, 0, _scale_option.item_count - 1))
	_scale_spin.value = _settings.scale_multiplier
	_bg_option.select(clampi(_settings.background_mode, 0, _bg_option.item_count - 1))
	_bg_picker.color = _settings.background_color
	_bg_picker.visible = _settings.background_mode == AsepriteSettings.BackgroundMode.SOLID_COLOR

	_slice_row.visible = !_doc.slices.is_empty()
	_slice_option.clear()
	_slice_option.add_item("Full Canvas", 0)
	_slice_option.set_item_metadata(0, "")
	var slice_sel : int = 0
	for i : int in _doc.slices.size():
		var sname : String = str(_doc.slices[i].get("name", ""))
		_slice_option.add_item(sname, i + 1)
		_slice_option.set_item_metadata(i + 1, sname)
		if sname == _settings.slice_name:
			slice_sel = i + 1
	_slice_option.select(slice_sel)

	_layers_section.visible = !_doc.layers.is_empty()
	_hidden_check.button_pressed = _settings.include_hidden_layers
	for child : Node in _layers_list.get_children():
		child.queue_free()
	for i : int in _doc.layers.size():
		var layer : Dictionary = _doc.layers[i]
		var cb := CheckBox.new()
		var is_ref : bool = _doc.is_reference_layer(i)
		cb.text = "  ".repeat(int(layer.get("child_level", 0))) + ("[Group] " if int(layer.get("type", 0)) == 1 else "") + ("[Reference] " if is_ref else "") + str(layer.get("name", "Layer %d" % i))
		cb.button_pressed = bool(_settings.layer_visibility.get(i, !is_ref && (_settings.include_hidden_layers || bool(layer.get("visible", true)))))
		cb.toggled.connect(func(v : bool) -> void:
			if _updating || _settings == null: return
			_settings.layer_visibility[i] = v
			_commit(true))
		_layers_list.add_child(cb)

	_split_tags_btn.disabled = _doc.tags.is_empty()
	_updating = false
	_refresh_preview()


func _refresh_preview() -> void:
	_textures = AsepriteRuntime.instance.get_frame_textures(_file_id)
	_sequence = _doc.get_playback_sequence(_settings.tag_name, _settings.direction)
	_preview_ms = 0.0
	_preview_idx = 0
	_preview_bg.color = _settings.background_color if _settings.background_mode == AsepriteSettings.BackgroundMode.SOLID_COLOR else Color(0.11, 0.11, 0.13, 1.0)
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
	if _sequence.is_empty():
		return
	_preview_idx = clampi(_preview_idx, 0, _sequence.size() - 1)
	var fidx : int = int(_sequence[_preview_idx].get("frame_index", 0))
	_preview_rect.texture = _textures[fidx]
	_frame_label.text = "Frame %d / %d (#%d)" % [_preview_idx + 1, _sequence.size(), fidx]
