extends PanelContainer


const KeyRuntime = preload("res://modules/gozen_key/Scripts/KeyRuntime.gd")
const KeyJobRunner = preload("res://modules/gozen_key/Scripts/KeyJobRunner.gd")

const MODULE_FOLDER : String = "gozen_key"
const TRUST_VALUES : Array[float] = [0.50, 0.65, 0.95]

# Keep direct refs for PainterBlock children because PainterBlock reparents when expanded.
@onready var _painter_block : VBoxContainer = %PainterBlock
@onready var _hint_canvas : Control = %HintCanvas
@onready var _frame_slider : HSlider = %FrameSlider
@onready var _frame_spin : SpinBox = %FrameSpin
@onready var _paint_btn : Button = %PaintBtn
@onready var _erase_btn : Button = %EraseBtn
@onready var _brush_slider : HSlider = %BrushSlider
@onready var _hint_count_label : Label = %HintCountLabel
@onready var _prev_hint_btn : Button = %PrevHintBtn
@onready var _next_hint_btn : Button = %NextHintBtn
@onready var _clear_all_hints_btn : Button = %ClearAllHintsBtn
@onready var _hint_chips_box : HFlowContainer = %HintChipsBox
@onready var _preview_frame_btn : Button = %PreviewFrameBtn
@onready var _preview_view_option : OptionButton = %PreviewViewOption

var _source_entries : Array[Dictionary] = []
var _active_src : Dictionary = {}
var _video_reader : Video = null
var _video_reader_path : String = ""
var _video_total_frames : int = 0
var _video_fps : float = 30.0
var _video_res : Vector2i = Vector2i.ZERO

var _current_src_frame : int = 0
var _hints : Dictionary = {} # src_frame (int) -> Image (FORMAT_L8)
var _hint_dirs : Dictionary = {} # source path -> hint folder (follows Save As)
var _hint_dirs_project_id : int = 0
var _updating_frame_ui : bool = false
var _signals_bound : bool = false
var _painter_window : Window = null
var _error_details : String = ""


func _init() -> void:
	KeyRuntime.ensure_initialized()


func _ready() -> void:
	KeyRuntime.ensure_initialized()
	%DespillSlider.value = clampf(float(Settings.get_module_setting(MODULE_FOLDER, "default_despill", 0.5)), 0.0, 1.0)
	%DespillLabel.text = "Despill: %.2f" % %DespillSlider.value
	var def_trust : float = float(Settings.get_module_setting(MODULE_FOLDER, "default_hint_quality", 0.65))
	%TrustPresetOption.selected = 0 if def_trust <= 0.57 else (2 if def_trust >= 0.82 else 1)
	%LowVramCheck.button_pressed = bool(Settings.get_module_setting(MODULE_FOLDER, "default_low_vram", false))
	_wire_ui()
	_try_bind_runtime()
	_refresh_sources()
	_refresh_setup_ui()


func _exit_tree() -> void:
	_close_fullscreen_painter()
	_close_video_reader()


func _wire_ui() -> void:
	var clean_popup : PopupMenu = %CleanupMenuBtn.get_popup()
	clean_popup.clear()
	clean_popup.add_item("Clean Job Cache & Temp Files", 0)
	clean_popup.add_item("Delete Model Weights (~5.5 GB)", 1)
	clean_popup.add_separator()
	clean_popup.add_item("Uninstall Environment & Models", 2)
	clean_popup.id_pressed.connect(_on_cleanup_selected)

	%OpenFolderBtn.pressed.connect(func() -> void:
		if KeyRuntime.instance != null:
			KeyRuntime.instance.tools.open_data_folder())
	%RefreshBtn.pressed.connect(func() -> void:
		_refresh_sources()
		_refresh_setup_ui())
	%SetupBtn.pressed.connect(func() -> void:
		if KeyRuntime.instance != null:
			KeyRuntime.instance.tools.start_full_setup())
	%CancelSetupBtn.pressed.connect(func() -> void:
		if KeyRuntime.instance != null:
			KeyRuntime.instance.tools.cancel_setup())

	%SourceOption.item_selected.connect(_on_source_selected)
	%RangeCheck.toggled.connect(func(_v : bool) -> void: _on_source_selected(%SourceOption.selected))
	for spin : SpinBox in [%StartFrameSpin, %EndFrameSpin]:
		spin.value_changed.connect(func(_v : float) -> void:
			if !_updating_frame_ui:
				_on_range_spins_changed())
	%SetStartBtn.pressed.connect(func() -> void:
		_updating_frame_ui = true
		%StartFrameSpin.value = _current_src_frame
		if %EndFrameSpin.value < _current_src_frame:
			%EndFrameSpin.value = _current_src_frame
		_updating_frame_ui = false
		_on_range_spins_changed())
	%SetEndBtn.pressed.connect(func() -> void:
		_updating_frame_ui = true
		%EndFrameSpin.value = _current_src_frame
		if %StartFrameSpin.value > _current_src_frame:
			%StartFrameSpin.value = _current_src_frame
		_updating_frame_ui = false
		_on_range_spins_changed())

	%SyncPlayheadBtn.pressed.connect(_on_sync_playhead)
	%ExpandBtn.pressed.connect(_on_toggle_fullscreen_painter)
	%PrevFrameBtn.pressed.connect(func() -> void: _go_to_frame(_current_src_frame - 1))
	%NextFrameBtn.pressed.connect(func() -> void: _go_to_frame(_current_src_frame + 1))
	for ctrl : Range in [_frame_slider, _frame_spin]:
		ctrl.value_changed.connect(func(v : float) -> void:
			if !_updating_frame_ui:
				_go_to_frame(int(v)))

	_paint_btn.pressed.connect(func() -> void: _set_erase_mode(false))
	_erase_btn.pressed.connect(func() -> void: _set_erase_mode(true))
	%UndoBtn.pressed.connect(_hint_canvas.undo)
	%CopyPrevBtn.pressed.connect(_on_copy_prev_hint)
	%ClearFrameBtn.pressed.connect(_hint_canvas.clear_mask)
	_brush_slider.value_changed.connect(func(v : float) -> void:
		_hint_canvas.brush_radius = v
		_hint_canvas.queue_redraw())
	%OnionCheck.toggled.connect(func(v : bool) -> void:
		_hint_canvas.show_onion_skin = v
		_hint_canvas.queue_redraw())
	_hint_canvas.hint_changed.connect(_on_canvas_hint_changed)
	_hint_canvas.brush_size_changed.connect(_brush_slider.set_value_no_signal)

	_prev_hint_btn.pressed.connect(func() -> void: _jump_hint(-1))
	_next_hint_btn.pressed.connect(func() -> void: _jump_hint(1))
	_clear_all_hints_btn.pressed.connect(_on_clear_all_hints)
	_preview_frame_btn.pressed.connect(_on_preview_frame_pressed)
	_preview_view_option.item_selected.connect(func(idx : int) -> void:
		_hint_canvas.preview_mode = idx
		_hint_canvas.queue_redraw())
	%DespillSlider.value_changed.connect(func(v : float) -> void: %DespillLabel.text = "Despill: %.2f" % v)
	%RunKeyBtn.pressed.connect(_on_run_key_pressed)
	%JobStatusLabel.mouse_filter = Control.MOUSE_FILTER_STOP
	%JobStatusLabel.gui_input.connect(func(event : InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb != null && mb.pressed && mb.button_index == MOUSE_BUTTON_LEFT && !_error_details.is_empty():
			DisplayServer.clipboard_set(_error_details)
			NotificationManager.info("GoZen Key: Copied full error to clipboard."))
	%CancelJobBtn.pressed.connect(func() -> void:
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
	rt.selection_changed.connect(func(c : ClipData) -> void: _refresh_sources(c != null))
	rt.tools.setup_started.connect(func(lbl : String) -> void:
		%SetupStatusLabel.text = lbl
		%SetupProgress.value = 0.0
		_refresh_setup_ui())
	rt.tools.setup_status.connect(func(msg : String) -> void: %SetupStatusLabel.text = msg)
	rt.tools.setup_progress.connect(func(pct : float) -> void: %SetupProgress.value = pct)
	rt.tools.setup_finished.connect(_on_setup_finished)
	rt.tools.status_changed.connect(_refresh_setup_ui)
	rt.runner.job_started.connect(func(lbl : String) -> void:
		%JobProgress.visible = true
		%JobProgress.value = 1.0
		_set_job_status(lbl)
		_update_action_buttons())
	rt.runner.job_progress.connect(func(pct : float, msg : String) -> void:
		%JobProgress.value = pct
		%JobStatusLabel.text = msg)
	rt.runner.job_finished.connect(_on_job_finished)
	_refresh_sources()
	_refresh_setup_ui()


func _refresh_setup_ui() -> void:
	if KeyRuntime.instance == null || !is_instance_valid(KeyRuntime.instance):
		return
	var tools : Node = KeyRuntime.instance.tools
	var installing : bool = tools.is_installing()
	var gpu_text : String = tools.gpu_name
	var backend_label : String = tools.get_gpu_backend_label()
	if tools.has_active_gpu_backend():
		if tools.gpu_vram_gb > 0.0:
			gpu_text = "%s (%.1f GB)" % [gpu_text, tools.gpu_vram_gb]
		gpu_text = "%s [%s]" % [gpu_text, backend_label]
	elif OS.get_name() != "macOS" && !gpu_text.begins_with("No ") && !gpu_text.begins_with("Detecting"):
		gpu_text = "%s (CUDA or ROCm GPU required)" % gpu_text

	%CancelSetupBtn.visible = installing
	%SetupProgress.visible = installing
	if installing:
		%SetupBtn.visible = true
		%SetupBtn.disabled = true
		return
	if tools.is_fully_ready():
		%SetupStatusLabel.text = "Ready | GPU: %s" % gpu_text
		%SetupBtn.visible = false
	else:
		var missing := PackedStringArray()
		if !tools.is_repo_ready():
			missing.append("CorridorKey 2.0")
		if !tools.is_venv_ready():
			missing.append("Python/PyTorch (%s) env" % backend_label)
		if !tools.are_weights_ready():
			missing.append("Model weights (~5.5 GB)")
		%SetupStatusLabel.text = "GPU: %s | Needs: %s" % [gpu_text, ", ".join(missing)]
		%SetupBtn.visible = true
		%SetupBtn.disabled = false
		%SetupBtn.text = "Install CorridorKey 2.0 & Weights"
	_update_action_buttons()


func _update_action_buttons() -> void:
	var has_src : bool = !_active_src.is_empty()
	var rt : Node = KeyRuntime.instance
	var ready : bool = rt != null && rt.tools.is_fully_ready()
	var busy : bool = rt != null && (rt.runner.is_busy() || rt.tools.is_installing())
	_preview_frame_btn.disabled = !has_src || !ready || busy
	%RunKeyBtn.disabled = !has_src || !ready || busy
	%CancelJobBtn.visible = rt != null && rt.runner.is_busy()


func _refresh_sources(prefer_selected : bool = false) -> void:
	if KeyRuntime.instance == null || !is_instance_valid(KeyRuntime.instance):
		return
	var prev_key : String = str(_active_src.get("entry_key", ""))
	var had_active : bool = !_active_src.is_empty()
	var prev_in : int = int(_active_src.get("start_frame", 0))
	var prev_out : int = int(_active_src.get("end_frame", 0))
	_source_entries.clear()
	%SourceOption.clear()

	var sel : ClipData = KeyRuntime.instance.get_selected_video_clip()
	if sel != null && FileLogic.has(sel.file):
		var cf : FileData = FileLogic.get_data(sel.file)
		_add_source_entry("clip_%d" % sel.id, "Selected Clip: %s (f%d, %df)" % [cf.nickname, sel.start, sel.duration], cf, sel.id, sel.start, sel.begin, sel.duration, sel.track, sel.speed)
	for f : FileData in KeyRuntime.instance.get_video_files():
		_add_source_entry("file_%d" % f.id, "File: %s" % f.nickname, f, -1, 0, 0, f.duration, 1, 1.0)

	if _source_entries.is_empty():
		_active_src = {}
		_close_video_reader()
		%SourceInfoLabel.text = "Import or select a video clip to begin."
		_hint_canvas.set_frame(null)
		_rebuild_hint_chips()
		_update_action_buttons()
		return

	var pick_idx : int = 0
	var same : bool = false
	if prefer_selected && sel != null:
		same = had_active && str(_source_entries[0]["entry_key"]) == prev_key
	else:
		for i : int in _source_entries.size():
			if str(_source_entries[i]["entry_key"]) == prev_key:
				pick_idx = i
				same = had_active
				break
	%SourceOption.selected = pick_idx
	_on_source_selected(pick_idx, same, prev_in, prev_out)


func _add_source_entry(key : String, lbl : String, f : FileData, clip_id : int, c_start : int, c_begin : int, c_dur : int, c_track : int, c_speed : float = 1.0) -> void:
	_source_entries.append({
		"entry_key": key, "label": lbl, "path": f.path, "base_name": f.nickname.get_basename(),
		"file_id": f.id, "clip_id": clip_id, "clip_start": c_start, "clip_begin": c_begin,
		"clip_duration": c_dur, "clip_track": c_track, "clip_speed": c_speed,
	})
	%SourceOption.add_item(lbl)


func _on_source_selected(index : int, preserve_range : bool = false, prev_in : int = 0, prev_out : int = 0) -> void:
	if index < 0 || index >= _source_entries.size():
		return
	var raw : Dictionary = _source_entries[index]
	var path : String = str(raw["path"])
	_open_video_reader(path)
	if _video_reader == null:
		_active_src = {}
		_hints.clear()
		_hint_canvas.set_frame(null)
		%SourceInfoLabel.text = "Could not open video: %s" % path.get_file()
		_rebuild_hint_chips()
		_update_action_buttons()
		return

	var use_clip : bool = %RangeCheck.button_pressed && int(raw["clip_id"]) != -1
	%RangeCheck.disabled = int(raw["clip_id"]) == -1
	var fps_ratio : float = _get_fps_ratio()
	var max_src : int = maxi(0, _video_total_frames - 1)
	var clip_begin_src : int = clampi(int(round(float(int(raw["clip_begin"])) * fps_ratio)), 0, max_src)
	var start_f : int = clampi(prev_in, 0, max_src) if preserve_range else (clip_begin_src if use_clip else 0)
	var clip_speed : float = maxf(0.01, float(raw.get("clip_speed", 1.0)))
	var clip_dur_src : int = clampi(int(round(float(int(raw["clip_duration"])) * clip_speed * fps_ratio)), 1, maxi(1, _video_total_frames - clip_begin_src))
	var end_f : int = clampi(prev_out, start_f, max_src) if preserve_range else (clampi(clip_begin_src + clip_dur_src - 1, start_f, max_src) if use_clip else max_src)

	_active_src = {
		"entry_key": str(raw["entry_key"]), "path": path, "base_name": str(raw["base_name"]),
		"file_id": int(raw["file_id"]), "clip_id": int(raw["clip_id"]), "clip_origin_start": int(raw["clip_start"]),
		"clip_begin_src": clip_begin_src, "clip_start_frame": int(raw["clip_start"]), "clip_track": int(raw["clip_track"]),
		"start_frame": start_f, "end_frame": end_f, "num_frames": maxi(1, end_f - start_f + 1),
		"trimmed": start_f > 0 || end_f < max_src, "output_stem": str(raw["base_name"]), "source_fps": _video_fps,
	}
	_updating_frame_ui = true
	for ctrl : Range in [%StartFrameSpin, %EndFrameSpin, _frame_slider, _frame_spin]:
		ctrl.min_value = 0
		ctrl.max_value = max_src
	%StartFrameSpin.value = start_f
	%EndFrameSpin.value = end_f
	_updating_frame_ui = false

	_sync_active_range_fields()
	_load_hints_from_disk()
	_go_to_frame(clampi(_current_src_frame, 0, max_src) if preserve_range else clampi(_current_src_frame, start_f, end_f))
	_rebuild_hint_chips()
	_update_action_buttons()


func _on_range_spins_changed() -> void:
	if _active_src.is_empty():
		return
	var s : int = int(%StartFrameSpin.value)
	var e : int = maxi(s, int(%EndFrameSpin.value))
	if e != int(%EndFrameSpin.value):
		_updating_frame_ui = true
		%EndFrameSpin.value = e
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
	var sub : bool = s > 0 || e < maxi(0, _video_total_frames - 1)
	_active_src["num_frames"] = count
	_active_src["trimmed"] = sub
	var fps_ratio : float = _get_fps_ratio()
	if int(_active_src["clip_id"]) != -1:
		var delta_tl : int = int(round(float(s - int(_active_src["clip_begin_src"])) / fps_ratio))
		_active_src["in_offset_tl"] = delta_tl
		_active_src["clip_start_frame"] = maxi(0, int(_active_src["clip_origin_start"]) + delta_tl)
	else:
		_active_src["clip_start_frame"] = maxi(0, int(round(float(s) / fps_ratio)))
	var base : String = str(_active_src["base_name"])
	_active_src["output_stem"] = "%s_f%d-%d" % [base, s, e] if sub else base
	%SourceInfoLabel.text = "%dx%d | %.2f fps | Keying %d frames (src %d-%d of %d)" % [_video_res.x, _video_res.y, _video_fps, count, s, e, _video_total_frames]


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
	_current_src_frame = clampi(src_frame, 0, maxi(0, _video_total_frames - 1))
	_updating_frame_ui = true
	_frame_slider.value = _current_src_frame
	_frame_spin.value = _current_src_frame
	_updating_frame_ui = false
	_preview_view_option.selected = 0
	_hint_canvas.set_frame(_video_reader.generate_thumbnail_at_frame(_current_src_frame), _hints.get(_current_src_frame, null) as Image, _get_nearest_prev_hint(_current_src_frame))


func _get_nearest_prev_hint(before_frame : int) -> Image:
	var best : int = -1
	for f_idx : int in _hints.keys():
		if f_idx < before_frame && f_idx > best:
			best = f_idx
	return _hints[best] as Image if best != -1 else null


func _set_erase_mode(erasing : bool) -> void:
	_hint_canvas.erase_mode = erasing
	_paint_btn.set_pressed_no_signal(!erasing)
	_erase_btn.set_pressed_no_signal(erasing)
	_hint_canvas.queue_redraw()


func _get_hints_folder() -> String:
	if _active_src.is_empty():
		return ""
	var src_path : String = str(_active_src["path"])
	var proj : String = Project.data.project_path if Project.data != null else ""
	var base : String = proj.get_base_dir().path_join("gozen_key_hints") if !proj.is_empty() else ProjectSettings.globalize_path("user://gozen_key/hints")
	var dir : String = base.path_join(src_path.md5_text().left(16))
	DirAccess.make_dir_recursive_absolute(dir)

	var pid : int = Project.data.get_instance_id() if Project.data != null else 0
	if pid != _hint_dirs_project_id:
		_hint_dirs.clear()
		_hint_dirs_project_id = pid
	var prev_dir : String = str(_hint_dirs.get(src_path, ""))
	if !prev_dir.is_empty() && prev_dir != dir:
		for fname : String in DirAccess.get_files_at(prev_dir):
			if fname.begins_with("hint_") && fname.ends_with(".png") && !FileAccess.file_exists(dir.path_join(fname)):
				DirAccess.copy_absolute(prev_dir.path_join(fname), dir.path_join(fname))
	_hint_dirs[src_path] = dir
	return dir


func _load_hints_from_disk() -> void:
	_hints.clear()
	var dir_path : String = _get_hints_folder()
	if dir_path.is_empty() || !DirAccess.dir_exists_absolute(dir_path):
		return
	for entry : String in DirAccess.get_files_at(dir_path):
		if entry.begins_with("hint_") && entry.ends_with(".png"):
			var num_str : String = entry.substr(5, entry.length() - 9)
			if num_str.is_valid_int():
				var img : Image = Image.load_from_file(dir_path.path_join(entry))
				if img != null && !img.is_empty():
					if img.get_format() != Image.FORMAT_L8:
						img.convert(Image.FORMAT_L8)
					_hints[int(num_str)] = img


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
	var result : Dictionary = {}
	if _active_src.is_empty():
		return result
	var s : int = int(_active_src["start_frame"])
	var e : int = int(_active_src["end_frame"])
	for f_idx : int in _hints.keys():
		if f_idx >= s && f_idx <= e && _hints[f_idx] != null:
			var p : String = _save_single_hint_to_disk(f_idx, _hints[f_idx] as Image)
			if !p.is_empty():
				result[str(f_idx - s)] = p
	return result


func _get_fps_ratio() -> float:
	return _video_fps / maxf(1.0, Project.data.framerate if Project.data != null else _video_fps)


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
	var empty : bool = frames.is_empty()
	_prev_hint_btn.disabled = empty
	_next_hint_btn.disabled = empty
	_clear_all_hints_btn.disabled = empty
	if empty:
		_hint_count_label.text = "Hints: 0 (auto-key mode)"
		return

	var s : int = int(_active_src.get("start_frame", 0))
	var e : int = int(_active_src.get("end_frame", maxi(0, _video_total_frames - 1)))
	var in_range : int = 0
	for f_idx : int in frames:
		var active : bool = f_idx >= s && f_idx <= e
		if active:
			in_range += 1
		var chip := Button.new()
		chip.text = "f%d" % f_idx if active else "(f%d)" % f_idx
		chip.tooltip_text = "Jump to hint frame %d" % f_idx if active else "Hint frame %d (outside In/Out range)" % f_idx
		chip.pressed.connect(func() -> void: _go_to_frame(f_idx))
		_hint_chips_box.add_child(chip)
	_hint_count_label.text = "Hints: %d in range (%d total)" % [in_range, frames.size()] if in_range != frames.size() else "Hints: %d frame(s)" % frames.size()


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


func _on_cleanup_selected(id : int) -> void:
	if KeyRuntime.instance == null:
		return
	var tools : Node = KeyRuntime.instance.tools
	if tools.is_installing() || KeyRuntime.instance.runner.is_busy():
		NotificationManager.warning("GoZen Key: Wait for the active job or install to finish first.")
		return
	if id == 0:
		NotificationManager.info("GoZen Key: Cleaned temp & job caches (freed %.1f MB)." % tools.clean_job_cache())
		return
	var dlg := ConfirmationDialog.new()
	dlg.title = "Delete CorridorKey Model Weights?" if id == 1 else "Uninstall GoZen Key Environment?"
	dlg.dialog_text = "Delete downloaded CorridorKey 2.0 & foundation weights?\nYour isolated Python env and saved project hints will be kept." if id == 1 else "Delete the entire isolated Python venv, CorridorKey 2.0 repo, models, and caches?\nYour saved project hints and keyed outputs will NOT be deleted."
	dlg.ok_button_text = "Delete"
	dlg.confirmed.connect(func() -> void:
		var mb : float = tools.delete_model_weights() if id == 1 else tools.uninstall_all_runtime()
		NotificationManager.info("GoZen Key: Freed %.2f GB." % (mb / 1024.0))
		_refresh_setup_ui()
		dlg.queue_free())
	dlg.canceled.connect(dlg.queue_free)
	add_child(dlg)
	dlg.popup_centered()


func _on_setup_finished(success : bool, message : String) -> void:
	%SetupStatusLabel.text = message
	if success:
		NotificationManager.info("GoZen Key: " + message)
	else:
		NotificationManager.warning("GoZen Key: " + message)
	_refresh_setup_ui()


func _on_sync_playhead() -> void:
	if KeyRuntime.instance == null:
		return
	var rt : Node = KeyRuntime.instance
	var f : int = EditorCore.frame_nr
	var clip : ClipData = null
	var cur_cid : int = int(_active_src.get("clip_id", -1))
	if cur_cid != -1 && ClipLogic.has(cur_cid):
		var cur : ClipData = ClipLogic.get_data(cur_cid)
		if cur != null && f >= cur.start && f < cur.end:
			clip = cur
	if clip == null && cur_cid == -1 && !_active_src.is_empty():
		clip = rt.get_video_clip_at_frame(f, int(_active_src.get("file_id", -1)))
	if clip == null:
		clip = rt.get_video_clip_at_frame(f)
		if clip == null:
			NotificationManager.info("GoZen Key: No video clip under the playhead.")
			return
		rt.selected_clip_id = clip.id
		_refresh_sources(true)
	if _active_src.is_empty() || _video_reader == null:
		return
	var rel_tl : int = int(float(f - clip.start) * clip.speed) + clip.begin
	_go_to_frame(roundi(float(rel_tl) * _get_fps_ratio()))


func _on_toggle_fullscreen_painter() -> void:
	if _painter_window != null && is_instance_valid(_painter_window):
		_close_fullscreen_painter()
		return
	var win := Window.new()
	win.title = "CorridorKey 2.0 - Hint Painter (Esc to close)"
	win.transient = true
	win.min_size = Vector2i(800, 560)
	var rw : Window = get_window()
	win.size = Vector2i(maxi(960, int(float(rw.size.x) * 0.9)), maxi(640, int(float(rw.size.y) * 0.9))) if rw != null else Vector2i(1280, 800)

	var bg := PanelContainer.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	win.add_child(bg)
	var margin := MarginContainer.new()
	for side : String in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		margin.add_theme_constant_override(side, 10)
	bg.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	margin.add_child(vbox)

	var top_bar := HBoxContainer.new()
	var help := Label.new()
	help.text = "Left: Paint | Right: Erase | Wheel: Brush | Ctrl+Wheel: Zoom | Mid-Drag: Pan | 0: Reset | Ctrl+Z: Undo | Esc: Close"
	help.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var done := Button.new()
	done.text = "Done"
	done.pressed.connect(_close_fullscreen_painter)
	top_bar.add_child(help)
	top_bar.add_child(done)
	vbox.add_child(top_bar)

	_painter_block.reparent(vbox, false)
	_painter_block.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_hint_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	win.close_requested.connect(_close_fullscreen_painter)
	win.window_input.connect(func(ev : InputEvent) -> void:
		if ev is InputEventKey && (ev as InputEventKey).pressed && (ev as InputEventKey).keycode == KEY_ESCAPE:
			_close_fullscreen_painter())
	_painter_window = win
	%ExpandBtn.text = "Dock"
	get_tree().root.add_child(win)
	win.popup_centered()
	_hint_canvas.queue_redraw()


func _close_fullscreen_painter() -> void:
	if _painter_window == null || !is_instance_valid(_painter_window):
		_painter_window = null
		return
	if is_instance_valid(_painter_block) && is_instance_valid(%PainterHost):
		_painter_block.reparent(%PainterHost, false)
		_painter_block.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_hint_canvas.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_hint_canvas.reset_view()
	_painter_window.queue_free()
	_painter_window = null
	if is_instance_valid(%ExpandBtn):
		%ExpandBtn.text = "Expand"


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


func _set_job_status(text : String, details : String = "") -> void:
	_error_details = details
	var copyable : bool = !details.is_empty()
	%JobStatusLabel.text = text + ("\n(Click to copy full error)" if copyable else "")
	%JobStatusLabel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if copyable else Control.CURSOR_ARROW


func _is_vram_blocked() -> bool:
	var err : String = KeyRuntime.instance.tools.get_vram_error(_video_res)
	if err.is_empty():
		return false
	_set_job_status(err)
	NotificationManager.warning("GoZen Key: " + err)
	return true


func _on_preview_frame_pressed() -> void:
	if _active_src.is_empty() || KeyRuntime.instance == null || _is_vram_blocked():
		return
	var tools : Node = KeyRuntime.instance.tools
	var trust : float = TRUST_VALUES[clampi(%TrustPresetOption.selected, 0, TRUST_VALUES.size() - 1)]
	var hint_png : String = _save_single_hint_to_disk(_current_src_frame, _hints[_current_src_frame] as Image) if _hints.has(_current_src_frame) else ""
	KeyRuntime.instance.runner.run_preview_frame(
			tools, str(_active_src["path"]), _current_src_frame, hint_png,
			trust, %DespillSlider.value, %LowVramCheck.button_pressed, _video_fps)


func _on_run_key_pressed() -> void:
	if _active_src.is_empty() || KeyRuntime.instance == null || _is_vram_blocked():
		return
	var outputs := PackedStringArray()
	for pair : Array in [[%OutCutoutCheck, "cutout"], [%OutAlphaCheck, "alpha"], [%OutFgCheck, "fg"], [%OutCheckerCheck, "checker"]]:
		if (pair[0] as CheckBox).button_pressed:
			outputs.append(str(pair[1]))
	if outputs.is_empty():
		NotificationManager.warning("GoZen Key: Select at least one output type.")
		return
	var trust : float = TRUST_VALUES[clampi(%TrustPresetOption.selected, 0, TRUST_VALUES.size() - 1)]
	KeyRuntime.instance.runner.run_key_clip(
			KeyRuntime.instance.tools, _active_src.duplicate(),
			KeyRuntime.instance.get_output_dir(str(_active_src["output_stem"])),
			_export_sparse_hints_map(), trust, %DespillSlider.value, outputs,
			%LowVramCheck.button_pressed, %ApplyOption.selected)


func _on_job_finished(job_type : String, success : bool, payload : Dictionary) -> void:
	%JobProgress.visible = false
	_update_action_buttons()
	if !success:
		var err : String = str(payload.get("error", "Unknown error"))
		_set_job_status(err, str(payload.get("details", "")))
		NotificationManager.error("GoZen Key: " + err)
		return
	if job_type == "preview":
		if _active_src.is_empty() || str(_active_src.get("path", "")) != str(payload.get("video_path", "")):
			%JobStatusLabel.text = "Frame preview discarded (source changed while it was running)."
			return
		var pf : int = int(payload.get("source_frame", _current_src_frame))
		if pf != _current_src_frame:
			_go_to_frame(pf)
		var wd : String = str(payload.get("work_dir", ""))
		_hint_canvas.set_preview_images(Image.load_from_file(wd.path_join("preview_checker.png")), Image.load_from_file(wd.path_join("preview_alpha.png")), Image.load_from_file(wd.path_join("preview_cutout.png")))
		_preview_view_option.selected = 1
		_hint_canvas.preview_mode = 1
		_hint_canvas.queue_redraw()
		%JobStatusLabel.text = "Frame preview ready (switch view above to inspect Checker / Alpha / Cutout)."
		NotificationManager.info("GoZen Key: Frame preview ready.")
		return
	if job_type == "key":
		var rt : Node = KeyRuntime.instance
		if rt != null:
			rt.ignore_selection = true
		var summary : String = KeyJobRunner.apply_keyed_outputs(payload.get("outputs", {}) as Dictionary, int(payload.get("apply_mode", 0)), payload.get("src", {}) as Dictionary)
		if rt != null:
			rt.ignore_selection = false
		%JobStatusLabel.text = summary
		NotificationManager.info("GoZen Key: " + summary)
