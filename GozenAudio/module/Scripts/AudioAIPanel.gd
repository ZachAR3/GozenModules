extends PanelContainer


const AudioAIRuntime = preload("res://modules/gozen_audio/Scripts/AudioAIRuntime.gd")
const AudioToolManager = preload("res://modules/gozen_audio/Scripts/AudioToolManager.gd")
const AudioJobRunner = preload("res://modules/gozen_audio/Scripts/AudioJobRunner.gd")


# Constants

const MODULE_FOLDER : String = "gozen_audio"

const DENOISE_MODE_DESCRIPTIONS : Array[String] = [
	"Recommended: Replaces the selected clip's audio non-destructively (re-running always uses the original audio).",
	"Adds the cleaned WAV as a new audio clip aligned on a free timeline track.",
	"Imports the cleaned WAV into the Media Pool without changing the timeline.",
]

const STEM_MODE_DESCRIPTIONS : Array[String] = [
	"Recommended: Splits original audio into Vocals + Instrumental (fastest, best for voice/music cleanup).",
	"Splits original audio into 4 tracks: Vocals, Drums, Bass, and Other (best for music/remixing).",
]


# Internal variables

var _segments : Array[Dictionary] = []
var _last_clip_offset_sec : float = 0.0
var _last_source_clip_id : int = -1
var _last_clip_speed : float = 1.0

@onready var _source_selector : OptionButton = %SourceSelector
@onready var _refresh_button : Button = %RefreshButton

# Transcribe tab
@onready var _model_selector : OptionButton = %ModelSelector
@onready var _model_desc_label : Label = %ModelDescLabel
@onready var _language_edit : LineEdit = %LanguageEdit
@onready var _transcribe_button : Button = %TranscribeButton
@onready var _transcript_list : ItemList = %TranscriptList
@onready var _add_subs_button : Button = %AddSubsButton
@onready var _add_markers_button : Button = %AddMarkersButton
@onready var _export_srt_button : Button = %ExportSrtButton
@onready var _copy_text_button : Button = %CopyTextButton
@onready var _cut_segment_button : Button = %CutSegmentButton

# Denoise & Split tab
@onready var _denoise_mode_selector : OptionButton = %DenoiseModeSelector
@onready var _denoise_mode_desc : Label = %DenoiseModeDesc
@onready var _atten_slider : HSlider = %AttenSlider
@onready var _atten_value_label : Label = %AttenValueLabel
@onready var _denoise_button : Button = %DenoiseButton
@onready var _reset_audio_button : Button = %ResetAudioButton
@onready var _stem_mode_selector : OptionButton = %StemModeSelector
@onready var _stem_mode_desc : Label = %StemModeDesc
@onready var _split_stems_button : Button = %SplitStemsButton
@onready var _silence_db_spin : SpinBox = %SilenceDbSpin
@onready var _silence_ms_spin : SpinBox = %SilenceMsSpin
@onready var _silence_pad_spin : SpinBox = %SilencePadSpin
@onready var _mark_silence_button : Button = %MarkSilenceButton
@onready var _cut_silence_button : Button = %CutSilenceButton

# Setup tab
@onready var _use_system_bins_check : CheckButton = %UseSystemBinsCheck
@onready var _deepfilter_status : Label = %DeepFilterStatus
@onready var _download_deepfilter_button : Button = %DownloadDeepFilterButton
@onready var _whisper_bin_status : Label = %WhisperBinStatus
@onready var _download_whisper_bin_button : Button = %DownloadWhisperBinButton
@onready var _setup_model_selector : OptionButton = %SetupModelSelector
@onready var _setup_model_desc : Label = %SetupModelDesc
@onready var _whisper_model_status : Label = %WhisperModelStatus
@onready var _download_model_button : Button = %DownloadModelButton
@onready var _demucs_status : Label = %DemucsStatus
@onready var _download_demucs_button : Button = %DownloadDemucsButton
@onready var _open_folder_button : Button = %OpenFolderButton

# Footer
@onready var _status_label : Label = %StatusLabel
@onready var _progress_bar : ProgressBar = %ProgressBar
@onready var _cancel_button : Button = %CancelButton


# Godot functions

func _init() -> void:
	AudioAIRuntime.ensure_initialized()


func _ready() -> void:
	AudioAIRuntime.ensure_initialized()
	_populate_static_options()
	_wire_ui_signals()
	_connect_runtime.call_deferred()


# Internal functions

func _populate_static_options() -> void:
	_model_selector.clear()
	_setup_model_selector.clear()

	var model_keys : Array = AudioToolManager.WHISPER_MODELS.keys()
	var default_model : String = str(Settings.get_module_setting(MODULE_FOLDER, "default_whisper_model", "medium_en"))
	var default_idx : int = 0

	for i : int in model_keys.size():
		var key : String = str(model_keys[i])
		var label : String = str(AudioToolManager.WHISPER_MODELS[key]["label"])
		_model_selector.add_item(label, i)
		_model_selector.set_item_metadata(i, key)
		_setup_model_selector.add_item(label, i)
		_setup_model_selector.set_item_metadata(i, key)
		if key == default_model:
			default_idx = i

	_model_selector.select(default_idx)
	_setup_model_selector.select(default_idx)
	_language_edit.text = str(Settings.get_module_setting(MODULE_FOLDER, "default_language", "en"))

	_denoise_mode_selector.clear()
	_denoise_mode_selector.add_item("Replace Clip Audio - ATO (Recommended)", 0)
	_denoise_mode_selector.add_item("Add Synced Audio Track", 1)
	_denoise_mode_selector.add_item("Import to Media Pool Only", 2)
	_denoise_mode_selector.select(clampi(int(Settings.get_module_setting(MODULE_FOLDER, "default_denoise_mode", 0)), 0, 2))

	_stem_mode_selector.clear()
	_stem_mode_selector.add_item("2 Stems: Vocals + Instrumental (Recommended)", 0)
	_stem_mode_selector.add_item("4 Stems: Vocals / Drums / Bass / Other", 1)
	_stem_mode_selector.select(0)

	_silence_db_spin.value = float(Settings.get_module_setting(MODULE_FOLDER, "silence_threshold_db", -35.0))
	_silence_ms_spin.value = float(Settings.get_module_setting(MODULE_FOLDER, "min_silence_ms", 400))
	_atten_value_label.text = "Max (100 dB)"

	_update_option_descriptions()
	_update_transcript_buttons()


func _wire_ui_signals() -> void:
	_refresh_button.pressed.connect(_refresh_all)
	_source_selector.item_selected.connect(func(_idx : int) -> void: _update_reset_button())

	_model_selector.item_selected.connect(func(idx : int) -> void:
		_setup_model_selector.select(idx)
		_update_option_descriptions()
		_refresh_tool_status())
	_setup_model_selector.item_selected.connect(func(idx : int) -> void:
		_model_selector.select(idx)
		_update_option_descriptions()
		_refresh_tool_status())

	_transcribe_button.pressed.connect(_on_transcribe_pressed)
	_add_subs_button.pressed.connect(_on_add_subtitles_pressed)
	_add_markers_button.pressed.connect(_on_add_markers_pressed)
	_export_srt_button.pressed.connect(_on_export_srt_pressed)
	_copy_text_button.pressed.connect(_on_copy_text_pressed)
	_cut_segment_button.pressed.connect(_on_cut_segment_pressed)
	_transcript_list.item_selected.connect(func(_idx : int) -> void: _update_transcript_buttons())
	_transcript_list.item_activated.connect(_on_transcript_item_activated)

	_denoise_mode_selector.item_selected.connect(func(_idx : int) -> void: _update_option_descriptions())
	_stem_mode_selector.item_selected.connect(func(_idx : int) -> void: _update_option_descriptions())
	_atten_slider.value_changed.connect(func(v : float) -> void:
		_atten_value_label.text = "Max (100 dB)" if v >= 99.5 else "%d dB" % int(round(v)))
	_denoise_button.pressed.connect(_on_denoise_pressed)
	_reset_audio_button.pressed.connect(_on_reset_audio_pressed)
	_split_stems_button.pressed.connect(_on_split_stems_pressed)
	_mark_silence_button.pressed.connect(func() -> void: _on_silence_pressed(false))
	_cut_silence_button.pressed.connect(func() -> void: _on_silence_pressed(true))

	_use_system_bins_check.toggled.connect(func(pressed : bool) -> void:
		if AudioAIRuntime.instance != null:
			AudioAIRuntime.instance.tools.call("set_use_system_binaries", pressed))
	_download_deepfilter_button.pressed.connect(func() -> void:
		if AudioAIRuntime.instance != null: AudioAIRuntime.instance.tools.call("download_deepfilter"))
	_download_whisper_bin_button.pressed.connect(func() -> void:
		if AudioAIRuntime.instance != null: AudioAIRuntime.instance.tools.call("download_whisper_cli"))
	_download_model_button.pressed.connect(func() -> void:
		if AudioAIRuntime.instance != null: AudioAIRuntime.instance.tools.call("download_whisper_model", _get_selected_model_id()))
	_download_demucs_button.pressed.connect(func() -> void:
		if AudioAIRuntime.instance != null: AudioAIRuntime.instance.tools.call("download_demucs"))
	_open_folder_button.pressed.connect(func() -> void:
		if AudioAIRuntime.instance != null: AudioAIRuntime.instance.tools.call("open_models_folder"))
	_cancel_button.pressed.connect(func() -> void:
		if AudioAIRuntime.instance != null: AudioAIRuntime.instance.tools.call("cancel_download"))


func _connect_runtime() -> void:
	if AudioAIRuntime.instance == null:
		return

	AudioAIRuntime.instance.sources_changed.connect(func() -> void: _refresh_sources(false))
	AudioAIRuntime.instance.selection_changed.connect(func(_c : ClipData) -> void: _refresh_sources(true))

	var tools : Node = AudioAIRuntime.instance.tools
	tools.download_started.connect(_on_download_started)
	tools.download_progress.connect(_on_download_progress)
	tools.download_status.connect(_on_job_status)
	tools.download_finished.connect(_on_download_finished)
	tools.status_changed.connect(_refresh_tool_status)

	var runner : Node = AudioAIRuntime.instance.runner
	runner.job_started.connect(_on_job_started)
	runner.job_status.connect(_on_job_status)
	runner.job_finished.connect(_on_job_finished)

	_refresh_all()


func _refresh_all() -> void:
	_refresh_sources(true)
	_refresh_tool_status()


func _refresh_sources(prefer_selected_clip : bool) -> void:
	if AudioAIRuntime.instance == null:
		return

	var prev_meta : Variant = _source_selector.get_item_metadata(_source_selector.selected) if (!prefer_selected_clip && _source_selector.selected >= 0) else null
	_source_selector.clear()

	var selected_clip : ClipData = AudioAIRuntime.instance.call("get_selected_audio_clip")
	if selected_clip != null && FileLogic.has(selected_clip.file):
		var clip_file : FileData = FileLogic.get_data(selected_clip.file)
		var fps : float = Project.data.framerate if Project.data != null else 30.0
		var s_str : String = _format_short_ms(int(round((float(selected_clip.start) / fps) * 1000.0)))
		var e_str : String = _format_short_ms(int(round((float(selected_clip.end) / fps) * 1000.0)))
		_source_selector.add_item("Selected Clip: %s [%s - %s]" % [clip_file.nickname, s_str, e_str])
		_source_selector.set_item_metadata(0, { "kind": "clip", "clip_id": selected_clip.id, "file_id": clip_file.id })

	for f : FileData in AudioAIRuntime.instance.call("get_audio_capable_files"):
		var idx : int = _source_selector.item_count
		_source_selector.add_item("Whole File: %s" % f.nickname)
		_source_selector.set_item_metadata(idx, { "kind": "file", "clip_id": -1, "file_id": f.id })

	if _source_selector.item_count == 0:
		_source_selector.add_item("No audio/video files in project")
		_source_selector.disabled = true
		_update_reset_button()
		return

	_source_selector.disabled = false
	var pick : int = 0
	if !prefer_selected_clip && prev_meta is Dictionary:
		var pm : Dictionary = prev_meta as Dictionary
		for i : int in _source_selector.item_count:
			var m : Variant = _source_selector.get_item_metadata(i)
			if m is Dictionary && (m as Dictionary).get("kind") == pm.get("kind") && (m as Dictionary).get("clip_id") == pm.get("clip_id") && (m as Dictionary).get("file_id") == pm.get("file_id"):
				pick = i
				break
	_source_selector.select(pick)
	_update_reset_button()


func _refresh_tool_status() -> void:
	if AudioAIRuntime.instance == null:
		return
	var tools : Node = AudioAIRuntime.instance.tools
	var base_abs : String = ProjectSettings.globalize_path(AudioToolManager.BASE_USER_DIR)

	_use_system_bins_check.set_pressed_no_signal(bool(tools.call("get_use_system_binaries")))

	var df_path : String = str(tools.call("get_deepfilter_path"))
	_deepfilter_status.text = _format_bin_status(df_path, base_abs, "Not installed (~20 MB)")
	_download_deepfilter_button.text = "Re-download" if !df_path.is_empty() else "Download"

	var wh_path : String = str(tools.call("get_whisper_cli_path"))
	_whisper_bin_status.text = _format_bin_status(wh_path, base_abs, "Not installed (~15 MB)")
	_download_whisper_bin_button.text = "Re-download" if !wh_path.is_empty() else "Download"

	var sel_model : String = _get_selected_model_id()
	var has_model : bool = bool(tools.call("has_whisper_model", sel_model))
	_whisper_model_status.text = "Installed" if has_model else "Not downloaded"
	_download_model_button.text = "Re-download" if has_model else "Download Model"

	var demucs_path : String = str(tools.call("get_demucs_path"))
	if !demucs_path.is_empty() && bool(tools.call("is_demucs_backend_mismatch")):
		var installed_b : String = "ROCm" if str(tools.call("get_demucs_installed_backend")) == "rocm" else "CUDA/CPU"
		var wanted_b : String = "ROCm" if bool(tools.call("use_rocm_for_demucs")) else "CUDA/CPU"
		_demucs_status.text = "Installed (%s) - click Reinstall for %s" % [installed_b, wanted_b]
	else:
		_demucs_status.text = _format_bin_status(demucs_path, base_abs, "Not installed (isolated install)")
	_download_demucs_button.text = "Reinstall" if !demucs_path.is_empty() else "Download"


func _format_bin_status(bin_path : String, isolated_root : String, missing_text : String) -> String:
	if bin_path.is_empty():
		return missing_text
	return "Installed (plugin-isolated)" if bin_path.begins_with(isolated_root) else "Installed (system: %s)" % bin_path


func _update_option_descriptions() -> void:
	var model_id : String = _get_selected_model_id()
	if AudioToolManager.WHISPER_MODELS.has(model_id):
		var desc : String = str(AudioToolManager.WHISPER_MODELS[model_id]["description"])
		_model_desc_label.text = desc
		_setup_model_desc.text = desc

	_denoise_mode_desc.text = DENOISE_MODE_DESCRIPTIONS[clampi(_denoise_mode_selector.selected, 0, DENOISE_MODE_DESCRIPTIONS.size() - 1)]
	_stem_mode_desc.text = STEM_MODE_DESCRIPTIONS[clampi(_stem_mode_selector.selected, 0, STEM_MODE_DESCRIPTIONS.size() - 1)]


func _update_reset_button() -> void:
	var src : Dictionary = _resolve_active_source(false)
	var clip_id : int = int(src.get("clip_id", -1))
	var has_ato : bool = false
	if clip_id != -1 && ClipLogic.has(clip_id):
		var clip : ClipData = ClipLogic.get_data(clip_id)
		has_ato = clip != null && clip.effects != null && clip.effects.ato_active
	_reset_audio_button.disabled = !has_ato


func _resolve_active_source(trace_to_original : bool = true) -> Dictionary:
	if _source_selector.disabled || _source_selector.selected < 0:
		return {}
	var meta : Variant = _source_selector.get_item_metadata(_source_selector.selected)
	if !(meta is Dictionary):
		return {}

	var m : Dictionary = meta as Dictionary
	var file_id : int = int(m.get("file_id", -1))
	var clip_id : int = int(m.get("clip_id", -1))
	if !FileLogic.has(file_id):
		return {}

	var file : FileData = FileLogic.get_data(file_id)
	var fps : float = Project.data.framerate if Project.data != null else 30.0
	var stream_index : int = -1
	var start_sec : float = 0.0
	var duration_sec : float = -1.0
	var clip_start_frame : int = 0
	var speed : float = 1.0

	if clip_id != -1 && ClipLogic.has(clip_id):
		var clip : ClipData = ClipLogic.get_data(clip_id)
		if clip != null:
			speed = clip.speed if clip.speed > 0.0 else 1.0
			start_sec = float(clip.begin) / fps
			duration_sec = float(clip.duration) * speed / fps
			clip_start_frame = clip.start
			if clip.effects != null:
				stream_index = clip.effects.audio_stream_index

	# Note: file.path is ALWAYS the clip's raw original file (never clip.effects.ato_file).
	var src : Dictionary = {
		"path": file.path,
		"stream_index": stream_index,
		"start_sec": start_sec,
		"duration_sec": duration_sec,
		"clip_offset_sec": float(clip_start_frame) / fps,
		"clip_start_frame": clip_start_frame,
		"speed": speed,
		"file_id": file_id,
		"clip_id": clip_id,
		"base_name": file.nickname.get_basename().validate_filename(),
	}

	if trace_to_original && AudioAIRuntime.instance != null:
		return AudioAIRuntime.instance.call("resolve_original_source", src)
	return src


func _get_selected_model_id() -> String:
	return str(_model_selector.get_item_metadata(_model_selector.selected)) if _model_selector.selected >= 0 else "medium_en"


func _set_busy(busy : bool, show_cancel : bool = false) -> void:
	for btn : Button in [
		_transcribe_button, _denoise_button, _split_stems_button,
		_mark_silence_button, _cut_silence_button, _download_deepfilter_button,
		_download_whisper_bin_button, _download_model_button, _download_demucs_button,
	]:
		btn.disabled = busy
	_progress_bar.visible = busy
	_cancel_button.visible = busy && show_cancel


func _update_transcript_buttons() -> void:
	var has_segs : bool = !_segments.is_empty()
	_add_subs_button.disabled = !has_segs
	_add_markers_button.disabled = !has_segs
	_export_srt_button.disabled = !has_segs
	_copy_text_button.disabled = !has_segs
	_cut_segment_button.disabled = !(has_segs && _transcript_list.get_selected_items().size() > 0 && ClipLogic.has(_last_source_clip_id))


func _populate_transcript_list() -> void:
	_transcript_list.clear()
	for seg : Dictionary in _segments:
		_transcript_list.add_item("[%s] %s" % [_format_short_ms(int(seg["start_ms"])), str(seg["text"])])
	_update_transcript_buttons()


static func _format_short_ms(total_ms : int) -> String:
	var total_sec : int = maxi(0, total_ms / 1000)
	return "%02d:%02d" % [total_sec / 60, total_sec % 60]


# Signal functions

func _on_transcribe_pressed() -> void:
	if AudioAIRuntime.instance == null: return
	var src : Dictionary = _resolve_active_source(true)
	if src.is_empty():
		NotificationManager.warning("GoZen Audio: Select a clip or audio/video file first.")
		return

	var tools : Node = AudioAIRuntime.instance.tools
	var whisper_bin : String = str(tools.call("get_whisper_cli_path"))
	if whisper_bin.is_empty():
		NotificationManager.warning("GoZen Audio: whisper.cpp CLI not installed. Open the Setup tab to download it.")
		return

	var model_id : String = _get_selected_model_id()
	if !bool(tools.call("has_whisper_model", model_id)):
		NotificationManager.warning("GoZen Audio: Whisper model not downloaded yet. Open the Setup tab to download it.")
		return

	AudioAIRuntime.instance.runner.call(
			"run_transcribe", whisper_bin, str(tools.call("get_whisper_model_path", model_id)),
			src, _language_edit.text.strip_edges())


func _on_denoise_pressed() -> void:
	if AudioAIRuntime.instance == null: return
	var src : Dictionary = _resolve_active_source(true)
	if src.is_empty():
		NotificationManager.warning("GoZen Audio: Select a clip or audio/video file first.")
		return

	var df_bin : String = str(AudioAIRuntime.instance.tools.call("get_deepfilter_path"))
	if df_bin.is_empty():
		NotificationManager.warning("GoZen Audio: DeepFilterNet not installed. Open the Setup tab to download it.")
		return

	AudioAIRuntime.instance.runner.call(
			"run_denoise", df_bin, src,
			str(AudioAIRuntime.instance.call("get_output_dir", "denoised")),
			_atten_slider.value, _denoise_mode_selector.selected)


func _on_reset_audio_pressed() -> void:
	var src : Dictionary = _resolve_active_source(false)
	if AudioJobRunner.reset_clip_audio(int(src.get("clip_id", -1))):
		_update_reset_button()
		_status_label.text = "Restored original clip audio."
		NotificationManager.info("GoZen Audio: Restored original clip audio.")


func _on_split_stems_pressed() -> void:
	if AudioAIRuntime.instance == null: return
	var src : Dictionary = _resolve_active_source(true)
	if src.is_empty():
		NotificationManager.warning("GoZen Audio: Select a clip or audio/video file first.")
		return

	var demucs_bin : String = str(AudioAIRuntime.instance.tools.call("get_demucs_path"))
	if demucs_bin.is_empty():
		NotificationManager.warning("GoZen Audio: Demucs not installed. Open the Setup tab and click Download.")
		return

	AudioAIRuntime.instance.runner.call(
			"run_stem_split", demucs_bin, src,
			str(AudioAIRuntime.instance.call("get_output_dir", "stems")),
			_stem_mode_selector.selected == 0)


func _on_silence_pressed(cut_immediately : bool) -> void:
	if AudioAIRuntime.instance == null: return
	var src : Dictionary = _resolve_active_source(true)
	if src.is_empty():
		NotificationManager.warning("GoZen Audio: Select a clip or audio/video file first.")
		return
	if cut_immediately && !ClipLogic.has(int(src["clip_id"])):
		NotificationManager.warning("GoZen Audio: Select a clip on the timeline to cut silences.")
		return

	AudioAIRuntime.instance.runner.call(
			"run_silence_detect", src,
			_silence_db_spin.value, int(_silence_ms_spin.value), int(_silence_pad_spin.value), cut_immediately)


func _on_add_subtitles_pressed() -> void:
	var fps : float = Project.data.framerate if Project.data != null else 30.0
	var count : int = AudioJobRunner.add_subtitles_to_timeline(_segments, int(round(_last_clip_offset_sec * fps)), _last_clip_speed)
	NotificationManager.info("GoZen Audio: Added %d subtitle clip(s)." % count)


func _on_add_markers_pressed() -> void:
	var fps : float = Project.data.framerate if Project.data != null else 30.0
	var count : int = AudioJobRunner.add_segments_as_markers(_segments, int(round(_last_clip_offset_sec * fps)), 0, _last_clip_speed)
	NotificationManager.info("GoZen Audio: Added %d transcript marker(s)." % count)


func _on_export_srt_pressed() -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.srt ; SubRip Subtitles"])
	dialog.current_file = "subtitles.srt"
	dialog.file_selected.connect(func(path : String) -> void:
		var f : FileAccess = FileAccess.open(path, FileAccess.WRITE)
		if f != null:
			f.store_string(AudioJobRunner.format_srt(_segments))
			f.close()
			NotificationManager.info("GoZen Audio: Saved %s" % path.get_file())
		else:
			NotificationManager.error("GoZen Audio: Could not write %s" % path)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.55)


func _on_copy_text_pressed() -> void:
	var lines := PackedStringArray()
	for seg : Dictionary in _segments:
		lines.append(str(seg["text"]))
	DisplayServer.clipboard_set(" ".join(lines))
	NotificationManager.info("GoZen Audio: Transcript copied to clipboard.")


func _on_cut_segment_pressed() -> void:
	var selected : PackedInt32Array = _transcript_list.get_selected_items()
	if selected.is_empty() || !ClipLogic.has(_last_source_clip_id):
		return
	var idx : int = selected[0]
	if idx < 0 || idx >= _segments.size():
		return

	var seg : Dictionary = _segments[idx]
	var clip : ClipData = ClipLogic.get_data(_last_source_clip_id)
	var ranges : Array[Dictionary] = [{
		"start_sec": float(seg["start_ms"]) / 1000.0,
		"end_sec": float(seg["end_ms"]) / 1000.0,
	}]
	if AudioJobRunner.cut_time_ranges_from_clip(clip, ranges, true) > 0:
		_segments.remove_at(idx)
		_populate_transcript_list()
		NotificationManager.info("GoZen Audio: Cut selected segment from clip.")


func _on_transcript_item_activated(index : int) -> void:
	if index < 0 || index >= _segments.size():
		return
	var fps : float = Project.data.framerate if Project.data != null else 30.0
	EditorCore.scrub_to_frame(int(round(_last_clip_offset_sec * fps)) + AudioJobRunner.source_sec_to_frames(float(_segments[index]["start_ms"]) / 1000.0, _last_clip_speed, fps))


func _on_download_started(item_name : String) -> void:
	_set_busy(true, true)
	_progress_bar.indeterminate = true
	_status_label.text = "Downloading %s..." % item_name


func _on_download_progress(item_name : String, downloaded_bytes : int, total_bytes : int) -> void:
	var mb_done : float = float(downloaded_bytes) / 1048576.0
	if total_bytes > 0:
		_progress_bar.indeterminate = false
		_progress_bar.max_value = float(total_bytes)
		_progress_bar.value = float(downloaded_bytes)
		_status_label.text = "Downloading %s: %.1f / %.1f MB" % [item_name, mb_done, float(total_bytes) / 1048576.0]
	else:
		_progress_bar.indeterminate = true
		_status_label.text = "Downloading %s: %.1f MB..." % [item_name, mb_done]


func _on_download_finished(_item_name : String, success : bool, message : String) -> void:
	_set_busy(false)
	_status_label.text = message
	if success: NotificationManager.info("GoZen Audio: %s" % message)
	else: NotificationManager.error("GoZen Audio: %s" % message)


func _on_job_started(label : String) -> void:
	_set_busy(true, false)
	_progress_bar.indeterminate = true
	_status_label.text = label


func _on_job_status(message : String) -> void:
	_status_label.text = message


func _on_job_finished(job_type : String, success : bool, payload : Dictionary) -> void:
	_set_busy(false)
	if !success:
		var err_msg : String = str(payload.get("error", "Audio job failed."))
		_status_label.text = err_msg
		NotificationManager.error("GoZen Audio: %s" % err_msg)
		return

	match job_type:
		"transcribe":
			_segments.assign(payload.get("segments", []))
			_last_clip_offset_sec = float(payload.get("clip_offset_sec", 0.0))
			_last_source_clip_id = int(payload.get("clip_id", -1))
			_last_clip_speed = float(payload.get("speed", 1.0))
			_populate_transcript_list()
			_status_label.text = "Transcribed %d segment(s)." % _segments.size()
			NotificationManager.info("GoZen Audio: %s" % _status_label.text)

		"denoise":
			var out_wav : String = str(payload.get("output_wav", ""))
			var src : Dictionary = payload.get("src", {}) as Dictionary
			AudioAIRuntime.instance.call("register_generated_file", out_wav, src)
			AudioJobRunner.apply_generated_audio([out_wav], int(payload.get("apply_mode", 0)), src)
			_update_reset_button()
			_status_label.text = "Denoised from original audio: %s" % out_wav.get_file()
			NotificationManager.info("GoZen Audio: Denoise complete.")

		"stems":
			var stems : Array[String] = []
			stems.assign(payload.get("stem_files", []))
			var src : Dictionary = payload.get("src", {}) as Dictionary
			for stem_path : String in stems:
				AudioAIRuntime.instance.call("register_generated_file", stem_path, src)
			AudioJobRunner.apply_generated_audio(stems, 1, src)
			_status_label.text = "Split original audio into %d stem track(s)." % stems.size()
			NotificationManager.info("GoZen Audio: %s" % _status_label.text)

		"silence":
			var silences : Array[Dictionary] = []
			silences.assign(payload.get("silences", []))
			var src : Dictionary = payload.get("src", {}) as Dictionary
			var clip_id : int = int(src.get("clip_id", -1))
			var clip_start : int = int(src.get("clip_start_frame", 0))

			if silences.is_empty():
				_status_label.text = "No silent gaps found matching threshold."
				NotificationManager.info("GoZen Audio: No silent gaps found.")
				return

			if bool(payload.get("cut_immediately", false)) && ClipLogic.has(clip_id):
				var cuts : int = AudioJobRunner.cut_time_ranges_from_clip(ClipLogic.get_data(clip_id), silences, true)
				_status_label.text = "Removed %d silent gap(s) from clip." % cuts
			else:
				var fps : float = Project.data.framerate if Project.data != null else 30.0
				var speed : float = float(src.get("speed", 1.0))
				if speed <= 0.0: speed = 1.0
				for s : Dictionary in silences:
					var frame_nr : int = clip_start + AudioJobRunner.source_sec_to_frames(float(s["start_sec"]), speed, fps)
					var dur_ms : int = int(round((float(s["end_sec"]) - float(s["start_sec"])) / speed * 1000.0))
					MarkerLogic.add(frame_nr, "Silence (%d ms)" % dur_ms, 1)
				_status_label.text = "Marked %d silent gap(s) on timeline." % silences.size()
			NotificationManager.info("GoZen Audio: %s" % _status_label.text)
