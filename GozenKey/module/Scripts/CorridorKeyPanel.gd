extends PanelContainer


const KeyRuntime = preload("res://modules/gozen_key/Scripts/KeyRuntime.gd")
const KeyJobRunner = preload("res://modules/gozen_key/Scripts/KeyJobRunner.gd")


# Constants

const MODULE_FOLDER : String = "gozen_key"
const TRUST_VALUES : Array[float] = [0.50, 0.65, 0.95]


# UI references

@onready var _open_folder_btn : Button = %OpenFolderBtn
@onready var _cleanup_menu_btn : MenuButton = %CleanupMenuBtn
@onready var _refresh_btn : Button = %RefreshBtn
@onready var _setup_status_label : Label = %SetupStatusLabel
@onready var _setup_btn : Button = %SetupBtn
@onready var _cancel_setup_btn : Button = %CancelSetupBtn
@onready var _setup_progress : ProgressBar = %SetupProgress

@onready var _source_option : OptionButton = %SourceOption
@onready var _range_check : CheckBox = %RangeCheck
@onready var _start_frame_spin : SpinBox = %StartFrameSpin
@onready var _set_start_btn : Button = %SetStartBtn
@onready var _end_frame_spin : SpinBox = %EndFrameSpin
@onready var _set_end_btn : Button = %SetEndBtn
@onready var _source_info_label : Label = %SourceInfoLabel

@onready var _sync_playhead_btn : Button = %SyncPlayheadBtn
@onready var _expand_btn : Button = %ExpandBtn
@onready var _painter_host : VBoxContainer = %PainterHost
@onready var _painter_block : VBoxContainer = %PainterBlock
@onready var _hint_canvas : Control = %HintCanvas
@onready var _prev_frame_btn : Button = %PrevFrameBtn
@onready var _frame_slider : HSlider = %FrameSlider
@onready var _next_frame_btn : Button = %NextFrameBtn
@onready var _frame_spin : SpinBox = %FrameSpin

@onready var _paint_btn : Button = %PaintBtn
@onready var _erase_btn : Button = %EraseBtn
@onready var _undo_btn : Button = %UndoBtn
@onready var _copy_prev_btn : Button = %CopyPrevBtn
@onready var _clear_frame_btn : Button = %ClearFrameBtn
@onready var _brush_slider : HSlider = %BrushSlider
@onready var _onion_check : CheckBox = %OnionCheck

@onready var _hint_count_label : Label = %HintCountLabel
@onready var _prev_hint_btn : Button = %PrevHintBtn
@onready var _next_hint_btn : Button = %NextHintBtn
@onready var _clear_all_hints_btn : Button = %ClearAllHintsBtn
@onready var _hint_chips_box : HFlowContainer = %HintChipsBox

@onready var _preview_frame_btn : Button = %PreviewFrameBtn
@onready var _preview_view_option : OptionButton = %PreviewViewOption

@onready var _trust_preset_option : OptionButton = %TrustPresetOption
@onready var _despill_label : Label = %DespillLabel
@onready var _despill_slider : HSlider = %DespillSlider
@onready var _out_cutout_check : CheckBox = %OutCutoutCheck
@onready var _out_alpha_check : CheckBox = %OutAlphaCheck
@onready var _out_fg_check : CheckBox = %OutFgCheck
@onready var _out_checker_check : CheckBox = %OutCheckerCheck
@onready var _low_vram_check : CheckBox = %LowVramCheck
@onready var _apply_option : OptionButton = %ApplyOption

@onready var _run_key_btn : Button = %RunKeyBtn
@onready var _cancel_job_btn : Button = %CancelJobBtn
@onready var _job_progress : ProgressBar = %JobProgress
@onready var _job_status_label : Label = %JobStatusLabel


# Internal variables

var _source_entries : Array[Dictionary] = []
var _active_src : Dictionary = {}
var _video_reader : Video = null
var _video_reader_path : String = ""
var _video_total_frames : int = 0
var _video_fps : float = 30.0
var _video_res : Vector2i = Vector2i.ZERO

var _current_src_frame : int = 0
var _hints : Dictionary = {} # src_frame (int) -> Image (FORMAT_L8)
var _hint_dirs : Dictionary = {} # source path -> hint folder used this project session (to follow Save As)
var _hint_dirs_project_id : int = 0
var _updating_frame_ui : bool = false
var _signals_bound : bool = false
var _painter_window : Window = null


# Godot functions

func _init() -> void:
	KeyRuntime.ensure_initialized()


func _ready() -> void:
	KeyRuntime.ensure_initialized()
	_load_default_settings()
	_wire_ui()
	_try_bind_runtime()
	_refresh_sources()
	_refresh_setup_ui()


func _exit_tree() -> void:
	_close_fullscreen_painter()
	_close_video_reader()


# Internal functions

func _load_default_settings() -> void:
	var def_despill : float = float(Settings.get_module_setting(MODULE_FOLDER, "default_despill", 0.5))
	_despill_slider.value = clampf(def_despill, 0.0, 1.0)
	_despill_label.text = "Despill: %.2f" % _despill_slider.value

	var def_trust : float = float(Settings.get_module_setting(MODULE_FOLDER, "default_hint_quality", 0.65))
	if def_trust <= 0.57:
		_trust_preset_option.selected = 0
	elif def_trust >= 0.82:
		_trust_preset_option.selected = 2
	else:
		_trust_preset_option.selected = 1

	_low_vram_check.button_pressed = bool(Settings.get_module_setting(MODULE_FOLDER, "default_low_vram", false))


func _wire_ui() -> void:
	_open_folder_btn.pressed.connect(func() -> void:
		if KeyRuntime.instance != null:
			KeyRuntime.instance.tools.open_data_folder())
	var clean_popup : PopupMenu = _cleanup_menu_btn.get_popup()
	clean_popup.clear()
	clean_popup.add_item("Clean Job Cache & Temp Files", 0)
	clean_popup.add_item("Delete Model Weights (~5.5 GB)", 1)
	clean_popup.add_separator()
	clean_popup.add_item("Uninstall Environment & Models", 2)
	clean_popup.id_pressed.connect(_on_cleanup_selected)
	_refresh_btn.pressed.connect(func() -> void:
		_refresh_sources()
		_refresh_setup_ui())
	_setup_btn.pressed.connect(_on_setup_pressed)
	_cancel_setup_btn.pressed.connect(func() -> void:
		if KeyRuntime.instance != null:
			KeyRuntime.instance.tools.cancel_setup())

	_source_option.item_selected.connect(_on_source_selected)
	_range_check.toggled.connect(func(_v : bool) -> void: _on_source_selected(_source_option.selected))
	_start_frame_spin.value_changed.connect(func(_v : float) -> void:
		if !_updating_frame_ui: _on_range_spins_changed())
	_end_frame_spin.value_changed.connect(func(_v : float) -> void:
		if !_updating_frame_ui: _on_range_spins_changed())
	_set_start_btn.pressed.connect(func() -> void:
		_start_frame_spin.value = _current_src_frame
		if _end_frame_spin.value < _current_src_frame:
			_end_frame_spin.value = _current_src_frame)
	_set_end_btn.pressed.connect(func() -> void:
		_end_frame_spin.value = _current_src_frame
		if _start_frame_spin.value > _current_src_frame:
			_start_frame_spin.value = _current_src_frame)

	_sync_playhead_btn.pressed.connect(_on_sync_playhead)
	_expand_btn.pressed.connect(_on_toggle_fullscreen_painter)
	_prev_frame_btn.pressed.connect(func() -> void: _go_to_frame(_current_src_frame - 1))
	_next_frame_btn.pressed.connect(func() -> void: _go_to_frame(_current_src_frame + 1))
	_frame_slider.value_changed.connect(func(v : float) -> void:
		if !_updating_frame_ui: _go_to_frame(int(v)))
	_frame_spin.value_changed.connect(func(v : float) -> void:
		if !_updating_frame_ui: _go_to_frame(int(v)))

	_paint_btn.pressed.connect(func() -> void: _set_erase_mode(false))
	_erase_btn.pressed.connect(func() -> void: _set_erase_mode(true))
	_undo_btn.pressed.connect(func() -> void: _hint_canvas.undo())
	_copy_prev_btn.pressed.connect(_on_copy_prev_hint)
	_clear_frame_btn.pressed.connect(func() -> void: _hint_canvas.clear_mask())
	_brush_slider.value_changed.connect(func(v : float) -> void:
		_hint_canvas.brush_radius = v
		_hint_canvas.queue_redraw())
	_onion_check.toggled.connect(func(v : bool) -> void:
		_hint_canvas.show_onion_skin = v
		_hint_canvas.queue_redraw())

	_hint_canvas.hint_changed.connect(_on_canvas_hint_changed)
	_hint_canvas.brush_size_changed.connect(func(v : float) -> void:
		_brush_slider.set_value_no_signal(v))

	_prev_hint_btn.pressed.connect(func() -> void: _jump_hint(-1))
	_next_hint_btn.pressed.connect(func() -> void: _jump_hint(1))
	_clear_all_hints_btn.pressed.connect(_on_clear_all_hints)

	_preview_frame_btn.pressed.connect(_on_preview_frame_pressed)
	_preview_view_option.item_selected.connect(func(idx : int) -> void:
		_hint_canvas.preview_mode = idx
		_hint_canvas.queue_redraw())

	_despill_slider.value_changed.connect(func(v : float) -> void:
		_despill_label.text = "Despill: %.2f" % v)

	_run_key_btn.pressed.connect(_on_run_key_pressed)
	_cancel_job_btn.pressed.connect(func() -> void:
		if KeyRuntime.instance != null:
			KeyRuntime.instance.runner.cancel_job())


func _try_bind_runtime() -> void:
	if _signals_bound:
		return
	if KeyRuntime.instance == null || !is_instance_valid(KeyRuntime.instance):
		get_tree().create_timer(0.2).timeout.connect(_try_bind_runtime)
		return

	_signals_bound = true
	var rt : Node = KeyRuntime.instance
	rt.sources_changed.connect(_refresh_sources)
	rt.selection_changed.connect(func(_c : ClipData) -> void: _refresh_sources())

	rt.tools.setup_started.connect(_on_setup_started)
	rt.tools.setup_status.connect(_on_setup_status)
	rt.tools.setup_progress.connect(_on_setup_progress)
	rt.tools.setup_finished.connect(_on_setup_finished)
	rt.tools.status_changed.connect(_refresh_setup_ui)

	rt.runner.job_started.connect(_on_job_started)
	rt.runner.job_progress.connect(_on_job_progress)
	rt.runner.job_finished.connect(_on_job_finished)

	_refresh_sources()
	_refresh_setup_ui()


func _refresh_setup_ui() -> void:
	if KeyRuntime.instance == null || !is_instance_valid(KeyRuntime.instance):
		return

	var tools : Node = KeyRuntime.instance.tools
	var installing : bool = tools.is_installing()
	var ready : bool = tools.is_fully_ready()
	var gpu_text : String = tools.gpu_name
	if tools.has_supported_gpu && tools.gpu_vram_gb > 0.0:
		gpu_text = "%s (%.1f GB)" % [tools.gpu_name, tools.gpu_vram_gb]
	var backend : String = tools.get_gpu_backend()
	if tools.has_supported_gpu && !backend.is_empty():
		var backend_tag : String = "ROCm" if backend == "rocm" else "CUDA"
		gpu_text = "%s [%s]" % [gpu_text, backend_tag]

	_cancel_setup_btn.visible = installing
	_setup_progress.visible = installing

	if installing:
		_setup_btn.visible = true
		_setup_btn.disabled = true
		return

	if ready:
		_setup_status_label.text = "Ready | GPU: %s" % gpu_text
		_setup_btn.visible = false
	else:
		var missing : PackedStringArray = PackedStringArray()
		if !tools.is_repo_ready(): missing.append("CorridorKey 2.0")
		if !tools.is_venv_ready():
			var env_tag : String = "ROCm" if backend == "rocm" else "CUDA"
			missing.append("Python/PyTorch (%s) env" % env_tag)
		if !tools.are_weights_ready(): missing.append("Model weights (~5.5 GB)")
		_setup_status_label.text = "GPU: %s | Needs: %s" % [gpu_text, ", ".join(missing)]
		_setup_btn.visible = true
		_setup_btn.disabled = false
		_setup_btn.text = "Install CorridorKey 2.0 & Weights"

	_update_action_buttons()


func _update_action_buttons() -> void:
	var has_src : bool = !_active_src.is_empty()
	var tools_ready : bool = KeyRuntime.instance != null && KeyRuntime.instance.tools.is_fully_ready()
	var busy : bool = KeyRuntime.instance != null && (KeyRuntime.instance.runner.is_busy() || KeyRuntime.instance.tools.is_installing())

	_preview_frame_btn.disabled = !has_src || !tools_ready || busy
	_run_key_btn.disabled = !has_src || !tools_ready || busy
	_cancel_job_btn.visible = KeyRuntime.instance != null && KeyRuntime.instance.runner.is_busy()


func _refresh_sources() -> void:
	if KeyRuntime.instance == null || !is_instance_valid(KeyRuntime.instance):
		return

	var prev_key : String = str(_active_src.get("entry_key", ""))
	var had_active : bool = !_active_src.is_empty()
	var prev_in : int = int(_active_src.get("start_frame", 0))
	var prev_out : int = int(_active_src.get("end_frame", 0))
	_source_entries.clear()
	_source_option.clear()

	var sel_clip : ClipData = KeyRuntime.instance.get_selected_video_clip()
	if sel_clip != null && FileLogic.has(sel_clip.file):
		var cf : FileData = FileLogic.get_data(sel_clip.file)
		var entry : Dictionary = {
			"entry_key": "clip_%d" % sel_clip.id,
			"label": "Selected Clip: %s (f%d, %df)" % [cf.nickname, sel_clip.start, sel_clip.duration],
			"path": cf.path,
			"base_name": cf.nickname.get_basename(),
			"file_id": cf.id,
			"clip_id": sel_clip.id,
			"clip_start": sel_clip.start,
			"clip_begin": sel_clip.begin,
			"clip_duration": sel_clip.duration,
			"clip_track": sel_clip.track,
		}
		_source_entries.append(entry)
		_source_option.add_item(str(entry["label"]))

	for file : FileData in KeyRuntime.instance.get_video_files():
		var entry : Dictionary = {
			"entry_key": "file_%d" % file.id,
			"label": "File: %s" % file.nickname,
			"path": file.path,
			"base_name": file.nickname.get_basename(),
			"file_id": file.id,
			"clip_id": -1,
			"clip_start": 0,
			"clip_begin": 0,
			"clip_duration": file.duration,
			"clip_track": 1,
		}
		_source_entries.append(entry)
		_source_option.add_item(str(entry["label"]))

	if _source_entries.is_empty():
		_active_src = {}
		_close_video_reader()
		_source_info_label.text = "Import or select a video clip to begin."
		_hint_canvas.set_frame(null)
		_rebuild_hint_chips()
		_update_action_buttons()
		return

	var pick_idx : int = 0
	var same_source : bool = false
	for i : int in _source_entries.size():
		if str(_source_entries[i]["entry_key"]) == prev_key:
			pick_idx = i
			same_source = had_active
			break

	_source_option.selected = pick_idx
	_on_source_selected(pick_idx, same_source, prev_in, prev_out)


func _on_source_selected(index : int, preserve_range : bool = false, prev_in : int = 0, prev_out : int = 0) -> void:
	if index < 0 || index >= _source_entries.size():
		return

	var raw : Dictionary = _source_entries[index]
	var path : String = str(raw["path"])
	_open_video_reader(path)
	if _video_reader == null:
		# Don't keep painting/keying against the previous source's frames and range
		_active_src = {}
		_hints.clear()
		_hint_canvas.set_frame(null)
		_source_info_label.text = "Could not open video: %s" % path.get_file()
		_rebuild_hint_chips()
		_update_action_buttons()
		return

	var use_clip_range : bool = _range_check.button_pressed && int(raw["clip_id"]) != -1
	_range_check.disabled = int(raw["clip_id"]) == -1

	var fps_ratio : float = _get_fps_ratio()
	var max_src : int = maxi(0, _video_total_frames - 1)
	var clip_begin_src : int = clampi(int(round(float(int(raw["clip_begin"])) * fps_ratio)), 0, max_src)
	var start_src_frame : int = 0
	var end_src_frame : int = max_src
	if preserve_range:
		start_src_frame = clampi(prev_in, 0, max_src)
		end_src_frame = clampi(prev_out, start_src_frame, max_src)
	elif use_clip_range:
		var clip_len_src : int = clampi(int(round(float(int(raw["clip_duration"])) * fps_ratio)), 1, maxi(1, _video_total_frames - clip_begin_src))
		start_src_frame = clip_begin_src
		end_src_frame = clampi(clip_begin_src + clip_len_src - 1, start_src_frame, max_src)

	_active_src = {
		"entry_key": str(raw["entry_key"]),
		"path": path,
		"base_name": str(raw["base_name"]),
		"file_id": int(raw["file_id"]),
		"clip_id": int(raw["clip_id"]),
		"clip_origin_start": int(raw["clip_start"]),
		"clip_begin_src": clip_begin_src,
		"clip_start_frame": int(raw["clip_start"]),
		"clip_track": int(raw["clip_track"]),
		"start_frame": start_src_frame,
		"end_frame": end_src_frame,
		"num_frames": maxi(1, end_src_frame - start_src_frame + 1),
		"trimmed": start_src_frame > 0 || end_src_frame < max_src,
		"output_stem": str(raw["base_name"]),
	}

	_updating_frame_ui = true
	_start_frame_spin.min_value = 0
	_start_frame_spin.max_value = max_src
	_start_frame_spin.value = start_src_frame
	_end_frame_spin.min_value = 0
	_end_frame_spin.max_value = max_src
	_end_frame_spin.value = end_src_frame
	_frame_slider.min_value = 0
	_frame_slider.max_value = max_src
	_frame_spin.min_value = 0
	_frame_spin.max_value = max_src
	_updating_frame_ui = false

	_sync_active_range_fields()
	_load_hints_from_disk()
	_go_to_frame(clampi(_current_src_frame, 0, max_src) if preserve_range else clampi(_current_src_frame, start_src_frame, end_src_frame))
	_rebuild_hint_chips()
	_update_action_buttons()


func _on_range_spins_changed() -> void:
	if _active_src.is_empty():
		return
	var s : int = int(_start_frame_spin.value)
	var e : int = int(_end_frame_spin.value)
	if e < s:
		e = s
		_updating_frame_ui = true
		_end_frame_spin.value = e
		_updating_frame_ui = false
	_active_src["start_frame"] = s
	_active_src["end_frame"] = e
	_sync_active_range_fields()
	_rebuild_hint_chips()


func _sync_active_range_fields() -> void:
	if _active_src.is_empty():
		return
	var s : int = int(_active_src["start_frame"])
	var e : int = int(_active_src["end_frame"])
	var count : int = maxi(1, e - s + 1)
	var is_subrange : bool = s > 0 || e < maxi(0, _video_total_frames - 1)
	_active_src["num_frames"] = count
	_active_src["trimmed"] = is_subrange

	# Align output clip to the exact timeline frame corresponding to the chosen In point
	var fps_ratio : float = _get_fps_ratio()
	var clip_id : int = int(_active_src["clip_id"])
	if clip_id != -1:
		var delta_tl : int = int(round(float(s - int(_active_src["clip_begin_src"])) / fps_ratio))
		_active_src["in_offset_tl"] = delta_tl
		_active_src["clip_start_frame"] = maxi(0, int(_active_src["clip_origin_start"]) + delta_tl)
	else:
		_active_src["clip_start_frame"] = maxi(0, int(round(float(s) / fps_ratio)))

	var base : String = str(_active_src["base_name"])
	_active_src["output_stem"] = "%s_f%d-%d" % [base, s, e] if is_subrange else base

	_source_info_label.text = "%dx%d | %.2f fps | Keying %d frames (src %d-%d of %d)" % [
		_video_res.x, _video_res.y, _video_fps, count, s, e, _video_total_frames,
	]


func _open_video_reader(path : String) -> void:
	if _video_reader != null && _video_reader_path == path:
		return
	_close_video_reader()
	var v := Video.new()
	if v.open(path) != OK:
		_video_total_frames = 0
		_video_res = Vector2i.ZERO
		return
	_video_reader = v
	_video_reader_path = path
	_video_total_frames = maxi(1, v.get_frame_count())
	_video_fps = v.get_framerate() if v.get_framerate() > 0.0 else 30.0
	_video_res = v.get_resolution()


func _close_video_reader() -> void:
	if _video_reader != null:
		_video_reader.close()
		_video_reader = null
	_video_reader_path = ""


func _go_to_frame(src_frame : int) -> void:
	if _active_src.is_empty() || _video_reader == null:
		return
	var max_f : int = maxi(0, _video_total_frames - 1)
	_current_src_frame = clampi(src_frame, 0, max_f)

	_updating_frame_ui = true
	_frame_slider.value = _current_src_frame
	_frame_spin.value = _current_src_frame
	_updating_frame_ui = false

	var img : Image = _video_reader.generate_thumbnail_at_frame(_current_src_frame)
	var existing : Image = _hints.get(_current_src_frame, null) as Image
	var onion : Image = _get_nearest_prev_hint(_current_src_frame)
	_preview_view_option.selected = 0
	_hint_canvas.set_frame(img, existing, onion)


func _get_nearest_prev_hint(before_frame : int) -> Image:
	var best_f : int = -1
	for f_idx : int in _hints.keys():
		if f_idx < before_frame && f_idx > best_f:
			best_f = f_idx
	return _hints[best_f] as Image if best_f != -1 else null


func _set_erase_mode(erasing : bool) -> void:
	_hint_canvas.erase_mode = erasing
	_paint_btn.set_pressed_no_signal(!erasing)
	_erase_btn.set_pressed_no_signal(erasing)
	_hint_canvas.queue_redraw()


func _get_hints_folder() -> String:
	if _active_src.is_empty():
		return ""
	# Store hints per-project beside the .gozen file so each project keeps its own hints safely
	var src_path : String = str(_active_src["path"])
	var hash_id : String = src_path.md5_text().left(16)
	var proj_path : String = Project.data.project_path if Project.data != null else ""
	var base : String = (
			proj_path.get_base_dir().path_join("gozen_key_hints")
			if !proj_path.is_empty()
			else ProjectSettings.globalize_path("user://gozen_key/hints"))
	var dir : String = base.path_join(hash_id)
	DirAccess.make_dir_recursive_absolute(dir)

	# Opening/creating a project replaces Project.data, while Save As keeps it: only carry hints
	# over within the same project, never into a different one
	var project_id : int = Project.data.get_instance_id() if Project.data != null else 0
	if project_id != _hint_dirs_project_id:
		_hint_dirs.clear()
		_hint_dirs_project_id = project_id

	# The project path changed this session (first save or Save As): bring this source's hints along
	var prev_dir : String = str(_hint_dirs.get(src_path, ""))
	if !prev_dir.is_empty() && prev_dir != dir:
		_copy_missing_hint_files(prev_dir, dir)
	_hint_dirs[src_path] = dir
	return dir


func _copy_missing_hint_files(from_dir : String, to_dir : String) -> void:
	# Copy (not move) so the previous project location keeps its own hints
	var dir : DirAccess = DirAccess.open(from_dir)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry : String = dir.get_next()
	while entry != "":
		if !dir.current_is_dir() && entry.begins_with("hint_") && entry.ends_with(".png"):
			var dest : String = to_dir.path_join(entry)
			if !FileAccess.file_exists(dest):
				DirAccess.copy_absolute(from_dir.path_join(entry), dest)
		entry = dir.get_next()
	dir.list_dir_end()


func _load_hints_from_disk() -> void:
	_hints.clear()
	var dir_path : String = _get_hints_folder()
	if dir_path.is_empty() || !DirAccess.dir_exists_absolute(dir_path):
		return
	var dir : DirAccess = DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry : String = dir.get_next()
	while entry != "":
		if entry.begins_with("hint_") && entry.ends_with(".png"):
			var num_str : String = entry.substr(5, entry.length() - 9)
			if num_str.is_valid_int():
				var img : Image = Image.load_from_file(dir_path.path_join(entry))
				if img != null && !img.is_empty():
					if img.get_format() != Image.FORMAT_L8:
						img.convert(Image.FORMAT_L8)
					_hints[int(num_str)] = img
		entry = dir.get_next()
	dir.list_dir_end()


func _save_single_hint_to_disk(src_frame : int, mask : Image) -> String:
	var dir_path : String = _get_hints_folder()
	if dir_path.is_empty():
		return ""
	var png_path : String = dir_path.path_join("hint_%d.png" % src_frame)
	if mask == null:
		if FileAccess.file_exists(png_path):
			DirAccess.remove_absolute(png_path)
		return ""
	mask.save_png(png_path)
	return png_path


func _export_sparse_hints_map() -> Dictionary:
	# Export only hints inside [start_frame..end_frame], remapped to 0..(num_frames-1) for the slice
	var result : Dictionary = {}
	if _active_src.is_empty():
		return result
	var s : int = int(_active_src["start_frame"])
	var e : int = int(_active_src["end_frame"])
	for f_idx : int in _hints.keys():
		if f_idx < s || f_idx > e:
			continue
		var img : Image = _hints[f_idx] as Image
		if img == null: continue
		var path : String = _save_single_hint_to_disk(f_idx, img)
		if !path.is_empty():
			result[str(f_idx - s)] = path
	return result


func _get_fps_ratio() -> float:
	var proj_fps : float = Project.data.framerate if Project.data != null else _video_fps
	return _video_fps / maxf(1.0, proj_fps)


func _sorted_hint_frames() -> Array[int]:
	var frames : Array[int] = []
	for k : Variant in _hints.keys():
		frames.append(int(k))
	frames.sort()
	return frames


func _rebuild_hint_chips() -> void:
	for child : Node in _hint_chips_box.get_children():
		child.queue_free()

	var frames : Array[int] = _sorted_hint_frames()

	if frames.is_empty():
		_hint_count_label.text = "Hints: 0 (auto-key mode)"
		_prev_hint_btn.disabled = true
		_next_hint_btn.disabled = true
		_clear_all_hints_btn.disabled = true
		return

	var s : int = int(_active_src.get("start_frame", 0))
	var e : int = int(_active_src.get("end_frame", maxi(0, _video_total_frames - 1)))
	var in_range : int = 0
	for f_idx : int in frames:
		if f_idx >= s && f_idx <= e:
			in_range += 1

	_hint_count_label.text = (
			"Hints: %d in range (%d total)" % [in_range, frames.size()]
			if in_range != frames.size()
			else "Hints: %d frame(s)" % frames.size())
	_prev_hint_btn.disabled = false
	_next_hint_btn.disabled = false
	_clear_all_hints_btn.disabled = false

	for f_idx : int in frames:
		var chip := Button.new()
		var active : bool = f_idx >= s && f_idx <= e
		chip.text = "f%d" % f_idx if active else "(f%d)" % f_idx
		chip.tooltip_text = "Jump to hint frame %d" % f_idx if active else "Hint frame %d (outside In/Out range)" % f_idx
		chip.pressed.connect(func() -> void: _go_to_frame(f_idx))
		_hint_chips_box.add_child(chip)


func _jump_hint(direction : int) -> void:
	var frames : Array[int] = _sorted_hint_frames()
	if frames.is_empty():
		return

	if direction > 0:
		for f : int in frames:
			if f > _current_src_frame:
				_go_to_frame(f)
				return
		_go_to_frame(frames[0])
	else:
		for i : int in range(frames.size() - 1, -1, -1):
			if frames[i] < _current_src_frame:
				_go_to_frame(frames[i])
				return
		_go_to_frame(frames[frames.size() - 1])


func _get_hint_trust() -> float:
	var idx : int = clampi(_trust_preset_option.selected, 0, TRUST_VALUES.size() - 1)
	return TRUST_VALUES[idx]


# Signal functions

func _on_setup_pressed() -> void:
	if KeyRuntime.instance != null:
		KeyRuntime.instance.tools.start_full_setup()


func _on_cleanup_selected(id : int) -> void:
	if KeyRuntime.instance == null:
		return
	var tools : Node = KeyRuntime.instance.tools
	if tools.is_installing() || KeyRuntime.instance.runner.is_busy():
		NotificationManager.warning("GoZen Key: Wait for the active job or install to finish first.")
		return

	if id == 0:
		var freed_mb : float = tools.clean_job_cache()
		NotificationManager.info("GoZen Key: Cleaned temp & job caches (freed %.1f MB)." % freed_mb)
		return

	var title : String = "Delete CorridorKey Model Weights?" if id == 1 else "Uninstall GoZen Key Environment?"
	var body : String = (
			"Delete downloaded CorridorKey 2.0 & foundation weights?\nYour isolated Python env and saved project hints will be kept."
			if id == 1
			else "Delete the entire isolated Python venv, CorridorKey 2.0 repo, models, and caches?\nYour saved project hints and keyed outputs will NOT be deleted.")

	var dlg := ConfirmationDialog.new()
	dlg.title = title
	dlg.dialog_text = body
	dlg.ok_button_text = "Delete"
	dlg.confirmed.connect(func() -> void:
		var freed_mb : float = tools.delete_model_weights() if id == 1 else tools.uninstall_all_runtime()
		NotificationManager.info("GoZen Key: Freed %.2f GB." % (freed_mb / 1024.0))
		_refresh_setup_ui()
		dlg.queue_free())
	dlg.canceled.connect(func() -> void: dlg.queue_free())
	add_child(dlg)
	dlg.popup_centered()


func _on_setup_started(label : String) -> void:
	_setup_status_label.text = label
	_setup_progress.value = 0.0
	_refresh_setup_ui()


func _on_setup_status(message : String) -> void:
	_setup_status_label.text = message


func _on_setup_progress(percent : float) -> void:
	_setup_progress.value = percent


func _on_setup_finished(success : bool, message : String) -> void:
	_setup_status_label.text = message
	if success:
		NotificationManager.info("GoZen Key: " + message)
	else:
		NotificationManager.warning("GoZen Key: " + message)
	_refresh_setup_ui()


func _on_sync_playhead() -> void:
	if _active_src.is_empty():
		return
	var timeline_f : int = EditorCore.frame_nr
	var clip_origin : int = int(_active_src.get("clip_origin_start", 0))
	var clip_begin_src : int = int(_active_src.get("clip_begin_src", 0))
	var src_f : int = clip_begin_src + int(round(float(timeline_f - clip_origin) * _get_fps_ratio()))
	_go_to_frame(src_f)


func _on_toggle_fullscreen_painter() -> void:
	if _painter_window != null && is_instance_valid(_painter_window):
		_close_fullscreen_painter()
		return

	var win := Window.new()
	win.title = "CorridorKey 2.0 - Hint Painter (Esc to close)"
	win.transient = true
	win.min_size = Vector2i(800, 560)

	var root_win : Window = get_window()
	var target_size := Vector2i(1280, 800)
	if root_win != null:
		target_size = Vector2i(maxi(960, int(float(root_win.size.x) * 0.9)), maxi(640, int(float(root_win.size.y) * 0.9)))
	win.size = target_size

	var bg := PanelContainer.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	win.add_child(bg)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	bg.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	margin.add_child(vbox)

	var top_bar := HBoxContainer.new()
	var help_lbl := Label.new()
	help_lbl.text = "Left: Paint | Right: Erase | Wheel: Brush | Ctrl+Wheel: Zoom | Mid-Drag: Pan | 0: Reset | Ctrl+Z: Undo | Esc: Close"
	help_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var close_btn := Button.new()
	close_btn.text = "Done"
	close_btn.pressed.connect(_close_fullscreen_painter)
	top_bar.add_child(help_lbl)
	top_bar.add_child(close_btn)
	vbox.add_child(top_bar)

	# Reparent live painter block so all controls and painted hints stay in sync
	_painter_block.reparent(vbox, false)
	_painter_block.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_hint_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL

	win.close_requested.connect(_close_fullscreen_painter)
	win.window_input.connect(func(ev : InputEvent) -> void:
		if ev is InputEventKey && (ev as InputEventKey).pressed && (ev as InputEventKey).keycode == KEY_ESCAPE:
			_close_fullscreen_painter())

	_painter_window = win
	_expand_btn.text = "Dock"
	get_tree().root.add_child(win)
	win.popup_centered()
	_hint_canvas.queue_redraw()


func _close_fullscreen_painter() -> void:
	if _painter_window == null || !is_instance_valid(_painter_window):
		_painter_window = null
		return

	if is_instance_valid(_painter_block) && is_instance_valid(_painter_host):
		_painter_block.reparent(_painter_host, false)
		_painter_block.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_hint_canvas.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_hint_canvas.reset_view()

	_painter_window.queue_free()
	_painter_window = null
	if is_instance_valid(_expand_btn):
		_expand_btn.text = "Expand"


func _on_canvas_hint_changed(has_pixels : bool) -> void:
	if _active_src.is_empty():
		return
	if has_pixels:
		var mask : Image = _hint_canvas.get_mask_image()
		_hints[_current_src_frame] = mask
		_save_single_hint_to_disk(_current_src_frame, mask)
	else:
		_hints.erase(_current_src_frame)
		_save_single_hint_to_disk(_current_src_frame, null)
	_rebuild_hint_chips()


func _on_copy_prev_hint() -> void:
	var prev : Image = _get_nearest_prev_hint(_current_src_frame)
	if prev == null:
		NotificationManager.info("GoZen Key: No previous hint frame to copy.")
		return
	_hint_canvas.apply_mask_copy(prev)


func _on_clear_all_hints() -> void:
	for f_idx : int in _hints.keys():
		_save_single_hint_to_disk(int(f_idx), null)
	_hints.clear()
	_hint_canvas.clear_mask()
	_rebuild_hint_chips()


func _on_preview_frame_pressed() -> void:
	if _active_src.is_empty() || KeyRuntime.instance == null:
		return
	var tools : Node = KeyRuntime.instance.tools
	var hint_png : String = ""
	if _hints.has(_current_src_frame):
		hint_png = _save_single_hint_to_disk(_current_src_frame, _hints[_current_src_frame] as Image)

	KeyRuntime.instance.runner.run_preview_frame(
			tools.get_python_path(),
			tools.get_repo_dir(),
			tools.get_ffmpeg_path(),
			str(_active_src["path"]),
			_current_src_frame,
			hint_png,
			_get_hint_trust(),
			_despill_slider.value,
			_low_vram_check.button_pressed,
			tools.get_gpu_backend(),
			tools.get_rocm_gfx_override())


func _on_run_key_pressed() -> void:
	if _active_src.is_empty() || KeyRuntime.instance == null:
		return

	var outputs := PackedStringArray()
	if _out_cutout_check.button_pressed: outputs.append("cutout")
	if _out_alpha_check.button_pressed: outputs.append("alpha")
	if _out_fg_check.button_pressed: outputs.append("fg")
	if _out_checker_check.button_pressed: outputs.append("checker")
	if outputs.is_empty():
		NotificationManager.warning("GoZen Key: Select at least one output type.")
		return

	var tools : Node = KeyRuntime.instance.tools
	var sparse_map : Dictionary = _export_sparse_hints_map()
	var out_dir : String = KeyRuntime.instance.get_output_dir(str(_active_src["output_stem"]))

	# Snapshot the source so In/Out edits made while the job runs don't change how its output is applied
	KeyRuntime.instance.runner.run_key_clip(
			tools.get_python_path(),
			tools.get_repo_dir(),
			tools.get_ffmpeg_path(),
			_active_src.duplicate(),
			out_dir,
			sparse_map,
			_get_hint_trust(),
			_despill_slider.value,
			outputs,
			_low_vram_check.button_pressed,
			_apply_option.selected,
			tools.get_gpu_backend(),
			tools.get_rocm_gfx_override())


func _on_job_started(label : String) -> void:
	_job_progress.visible = true
	_job_progress.value = 1.0
	_job_status_label.text = label
	_update_action_buttons()


func _on_job_progress(percent : float, message : String) -> void:
	_job_progress.value = percent
	_job_status_label.text = message


func _on_job_finished(job_type : String, success : bool, payload : Dictionary) -> void:
	_job_progress.visible = false
	_update_action_buttons()

	if !success:
		var err_msg : String = str(payload.get("error", "Unknown error"))
		_job_status_label.text = err_msg
		NotificationManager.error("GoZen Key: " + err_msg)
		return

	if job_type == "preview":
		# Only show the preview over the frame it was computed for
		var preview_path : String = str(payload.get("video_path", ""))
		if _active_src.is_empty() || str(_active_src.get("path", "")) != preview_path:
			_job_status_label.text = "Frame preview discarded (source changed while it was running)."
			return
		var preview_frame : int = int(payload.get("source_frame", _current_src_frame))
		if preview_frame != _current_src_frame:
			_go_to_frame(preview_frame)
		var work_dir : String = str(payload.get("work_dir", ""))
		var checker_img : Image = Image.load_from_file(work_dir.path_join("preview_checker.png"))
		var alpha_img : Image = Image.load_from_file(work_dir.path_join("preview_alpha.png"))
		var cutout_img : Image = Image.load_from_file(work_dir.path_join("preview_cutout.png"))
		_hint_canvas.set_preview_images(checker_img, alpha_img, cutout_img)
		_preview_view_option.selected = 1
		_hint_canvas.preview_mode = 1
		_hint_canvas.queue_redraw()
		_job_status_label.text = "Frame preview ready (switch view above to inspect Checker / Alpha / Cutout)."
		NotificationManager.info("GoZen Key: Frame preview ready.")
		return

	if job_type == "key":
		var out_map : Dictionary = payload.get("outputs", {}) as Dictionary
		var apply_mode : int = int(payload.get("apply_mode", 0))
		var src : Dictionary = payload.get("src", {}) as Dictionary
		# ClipLogic.add selects the new cutout clip; don't let that switch this panel's source to the output
		var rt : Node = KeyRuntime.instance
		if rt != null:
			rt.ignore_selection = true
		var summary : String = KeyJobRunner.apply_keyed_outputs(out_map, apply_mode, src)
		if rt != null:
			rt.ignore_selection = false
		_job_status_label.text = summary
		NotificationManager.info("GoZen Key: " + summary)
