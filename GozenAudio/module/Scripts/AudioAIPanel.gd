extends PanelContainer


const AudioAIRuntime = preload("res://modules/gozen_audio/Scripts/AudioAIRuntime.gd")
const AudioToolManager = preload("res://modules/gozen_audio/Scripts/AudioToolManager.gd")
const AudioJobRunner = preload("res://modules/gozen_audio/Scripts/AudioJobRunner.gd")

const MODULE_FOLDER : String = "gozen_audio"
const DENOISE_MODE_DESCS : PackedStringArray = [
	"Recommended: Replaces the selected clip's audio non-destructively (re-running always uses the original audio).",
	"Adds the cleaned WAV as a new audio clip aligned on a free timeline track.",
	"Imports the cleaned WAV into the Media Pool without changing the timeline.",
]
const STEM_MODE_DESCS : PackedStringArray = [
	"Recommended: Splits original audio into Vocals + Instrumental (fastest, best for voice/music cleanup).",
	"Splits original audio into 4 tracks: Vocals, Drums, Bass, and Other (best for music/remixing).",
]

var _segments : Array[Dictionary] = []
var _last_clip_offset_sec : float = 0.0
var _last_source_clip_id : int = -1
var _last_clip_speed : float = 1.0


func _init() -> void:
	AudioAIRuntime.ensure_initialized()


func _ready() -> void:
	AudioAIRuntime.ensure_initialized()
	_populate_static_options()
	_wire_ui_signals()
	_connect_runtime.call_deferred()


func _populate_static_options() -> void:
	%ModelSelector.clear()
	%SetupModelSelector.clear()
	var keys : Array = AudioToolManager.WHISPER_MODELS.keys()
	var def_model : String = str(Settings.get_module_setting(MODULE_FOLDER, "default_whisper_model", "medium_en"))
	var def_idx : int = 0
	for i : int in keys.size():
		var k : String = str(keys[i])
		var lbl : String = str(AudioToolManager.WHISPER_MODELS[k]["label"])
		for opt : OptionButton in [%ModelSelector, %SetupModelSelector]:
			opt.add_item(lbl, i)
			opt.set_item_metadata(i, k)
		if k == def_model:
			def_idx = i
	%ModelSelector.select(def_idx)
	%SetupModelSelector.select(def_idx)
	%LanguageEdit.text = str(Settings.get_module_setting(MODULE_FOLDER, "default_language", "en"))

	%DenoiseModeSelector.clear()
	for lbl : String in ["Replace Clip Audio - ATO (Recommended)", "Add Synced Audio Track", "Import to Media Pool Only"]:
		%DenoiseModeSelector.add_item(lbl)
	%DenoiseModeSelector.select(clampi(int(Settings.get_module_setting(MODULE_FOLDER, "default_denoise_mode", 0)), 0, 2))

	%StemModeSelector.clear()
	for lbl : String in ["2 Stems: Vocals + Instrumental (Recommended)", "4 Stems: Vocals / Drums / Bass / Other"]:
		%StemModeSelector.add_item(lbl)
	%StemModeSelector.select(0)

	%SilenceDbSpin.value = float(Settings.get_module_setting(MODULE_FOLDER, "silence_threshold_db", -35.0))
	%SilenceMsSpin.value = float(Settings.get_module_setting(MODULE_FOLDER, "min_silence_ms", 400))
	%AttenValueLabel.text = "Max (100 dB)"
	_update_option_descriptions()
	_update_transcript_buttons()


func _wire_ui_signals() -> void:
	%RefreshButton.pressed.connect(func() -> void:
		_refresh_sources(true)
		_refresh_tool_status())
	%SourceSelector.item_selected.connect(func(_i : int) -> void: _update_reset_button())
	%ModelSelector.item_selected.connect(func(i : int) -> void:
		%SetupModelSelector.select(i)
		_update_option_descriptions()
		_refresh_tool_status())
	%SetupModelSelector.item_selected.connect(func(i : int) -> void:
		%ModelSelector.select(i)
		_update_option_descriptions()
		_refresh_tool_status())

	%TranscribeButton.pressed.connect(_on_transcribe_pressed)
	%AddSubsButton.pressed.connect(func() -> void:
		var fps : float = Project.data.framerate if Project.data != null else 30.0
		NotificationManager.info("GoZen Audio: Added %d subtitle clip(s)." % AudioJobRunner.add_subtitles_to_timeline(_segments, int(round(_last_clip_offset_sec * fps)), _last_clip_speed)))
	%AddMarkersButton.pressed.connect(func() -> void:
		var fps : float = Project.data.framerate if Project.data != null else 30.0
		NotificationManager.info("GoZen Audio: Added %d transcript marker(s)." % AudioJobRunner.add_segments_as_markers(_segments, int(round(_last_clip_offset_sec * fps)), 0, _last_clip_speed)))
	%ExportSrtButton.pressed.connect(_on_export_srt_pressed)
	%CopyTextButton.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(" ".join(_segments.map(func(s : Dictionary) -> String: return str(s["text"]))))
		NotificationManager.info("GoZen Audio: Transcript copied to clipboard."))
	%CutSegmentButton.pressed.connect(_on_cut_segment_pressed)
	%TranscriptList.item_selected.connect(func(_i : int) -> void: _update_transcript_buttons())
	%TranscriptList.item_activated.connect(_on_transcript_item_activated)

	%DenoiseModeSelector.item_selected.connect(func(_i : int) -> void: _update_option_descriptions())
	%StemModeSelector.item_selected.connect(func(_i : int) -> void: _update_option_descriptions())
	%AttenSlider.value_changed.connect(func(v : float) -> void: %AttenValueLabel.text = "Max (100 dB)" if v >= 99.5 else "%d dB" % int(round(v)))
	%DenoiseButton.pressed.connect(_on_denoise_pressed)
	%ResetAudioButton.pressed.connect(_on_reset_audio_pressed)
	%SplitStemsButton.pressed.connect(_on_split_stems_pressed)
	%MarkSilenceButton.pressed.connect(func() -> void: _on_silence_pressed(false))
	%CutSilenceButton.pressed.connect(func() -> void: _on_silence_pressed(true))

	%UseSystemBinsCheck.toggled.connect(func(p : bool) -> void:
		if AudioAIRuntime.instance != null:
			AudioAIRuntime.instance.tools.set_use_system_binaries(p))
	for pair : Array in [
		[%DownloadDeepFilterButton, "download_deepfilter"],
		[%DownloadWhisperBinButton, "download_whisper_cli"],
		[%DownloadDemucsButton, "download_demucs"],
		[%OpenFolderButton, "open_models_folder"],
		[%CancelButton, "cancel_download"],
	]:
		(pair[0] as Button).pressed.connect(func() -> void:
			if AudioAIRuntime.instance != null:
				AudioAIRuntime.instance.tools.call(str(pair[1])))
	%DownloadModelButton.pressed.connect(func() -> void:
		if AudioAIRuntime.instance != null:
			AudioAIRuntime.instance.tools.download_whisper_model(_get_selected_model_id()))


func _connect_runtime() -> void:
	if AudioAIRuntime.instance == null:
		return
	var rt : Node = AudioAIRuntime.instance
	rt.sources_changed.connect(func() -> void: _refresh_sources(false))
	rt.selection_changed.connect(func(_c : ClipData) -> void: _refresh_sources(true))
	rt.tools.download_started.connect(func(n : String) -> void:
		_set_busy(true, true)
		%ProgressBar.indeterminate = true
		%StatusLabel.text = "Downloading %s..." % n)
	rt.tools.download_progress.connect(_on_download_progress)
	rt.tools.download_status.connect(func(m : String) -> void: %StatusLabel.text = m)
	rt.tools.download_finished.connect(_on_download_finished)
	rt.tools.status_changed.connect(_refresh_tool_status)
	rt.runner.job_started.connect(func(lbl : String) -> void:
		_set_busy(true, false)
		%ProgressBar.indeterminate = true
		%StatusLabel.text = lbl)
	rt.runner.job_status.connect(func(m : String) -> void: %StatusLabel.text = m)
	rt.runner.job_finished.connect(_on_job_finished)
	_refresh_sources(true)
	_refresh_tool_status()


func _refresh_sources(prefer_selected : bool) -> void:
	if AudioAIRuntime.instance == null:
		return
	var prev : Variant = %SourceSelector.get_item_metadata(%SourceSelector.selected) if (!prefer_selected && %SourceSelector.selected >= 0) else null
	%SourceSelector.clear()

	var sel : ClipData = AudioAIRuntime.instance.get_selected_audio_clip()
	if sel != null && FileLogic.has(sel.file):
		var cf : FileData = FileLogic.get_data(sel.file)
		var fps : float = Project.data.framerate if Project.data != null else 30.0
		%SourceSelector.add_item("Selected Clip: %s [%s - %s]" % [cf.nickname, _format_short_ms(int(round(float(sel.start) / fps * 1000.0))), _format_short_ms(int(round(float(sel.end) / fps * 1000.0)))])
		%SourceSelector.set_item_metadata(0, { "kind": "clip", "clip_id": sel.id, "file_id": cf.id })
	for f : FileData in AudioAIRuntime.instance.get_audio_capable_files():
		var idx : int = %SourceSelector.item_count
		%SourceSelector.add_item("Whole File: %s" % f.nickname)
		%SourceSelector.set_item_metadata(idx, { "kind": "file", "clip_id": -1, "file_id": f.id })

	if %SourceSelector.item_count == 0:
		%SourceSelector.add_item("No audio/video files in project")
		%SourceSelector.disabled = true
		_update_reset_button()
		return
	%SourceSelector.disabled = false
	var pick : int = 0
	if !prefer_selected && prev is Dictionary:
		for i : int in %SourceSelector.item_count:
			if %SourceSelector.get_item_metadata(i) == prev:
				pick = i
				break
	%SourceSelector.select(pick)
	_update_reset_button()


func _refresh_tool_status() -> void:
	if AudioAIRuntime.instance == null:
		return
	var tools : Node = AudioAIRuntime.instance.tools
	var base : String = ProjectSettings.globalize_path(AudioToolManager.BASE_USER_DIR)
	%UseSystemBinsCheck.set_pressed_no_signal(tools.get_use_system_binaries())

	var df : String = tools.get_deepfilter_path()
	%DeepFilterStatus.text = _format_bin_status(df, base, "Not installed (~20 MB)")
	%DownloadDeepFilterButton.text = "Re-download" if !df.is_empty() else "Download"

	var wh : String = tools.get_whisper_cli_path()
	%WhisperBinStatus.text = _format_bin_status(wh, base, "Not installed (~15 MB)")
	%DownloadWhisperBinButton.text = "Re-download" if !wh.is_empty() else "Download"

	var has_m : bool = tools.has_whisper_model(_get_selected_model_id())
	%WhisperModelStatus.text = "Installed" if has_m else "Not downloaded"
	%DownloadModelButton.text = "Re-download" if has_m else "Download Model"

	var demucs : String = tools.get_demucs_path()
	if !demucs.is_empty() && tools.is_demucs_backend_mismatch():
		var is_rocm : bool = tools.get_demucs_installed_backend() == "rocm"
		%DemucsStatus.text = "Installed (%s) - click Reinstall for %s" % ["ROCm" if is_rocm else "CUDA/CPU", "CUDA/CPU" if is_rocm else "ROCm"]
	else:
		%DemucsStatus.text = _format_bin_status(demucs, base, "Not installed (isolated install)")
	%DownloadDemucsButton.text = "Reinstall" if !demucs.is_empty() else "Download"


func _format_bin_status(bin_path : String, isolated_root : String, missing : String) -> String:
	if bin_path.is_empty():
		return missing
	return "Installed (plugin-isolated)" if bin_path.begins_with(isolated_root) else "Installed (system: %s)" % bin_path


func _update_option_descriptions() -> void:
	var id : String = _get_selected_model_id()
	if AudioToolManager.WHISPER_MODELS.has(id):
		var d : String = str(AudioToolManager.WHISPER_MODELS[id]["description"])
		%ModelDescLabel.text = d
		%SetupModelDesc.text = d
	%DenoiseModeDesc.text = DENOISE_MODE_DESCS[clampi(%DenoiseModeSelector.selected, 0, DENOISE_MODE_DESCS.size() - 1)]
	%StemModeDesc.text = STEM_MODE_DESCS[clampi(%StemModeSelector.selected, 0, STEM_MODE_DESCS.size() - 1)]


func _update_reset_button() -> void:
	var cid : int = int(_resolve_active_source(false).get("clip_id", -1))
	var clip : ClipData = ClipLogic.get_data(cid) if (cid != -1 && ClipLogic.has(cid)) else null
	%ResetAudioButton.disabled = !(clip != null && clip.effects != null && clip.effects.ato_active)


func _resolve_active_source(trace_to_original : bool = true) -> Dictionary:
	if %SourceSelector.disabled || %SourceSelector.selected < 0:
		return {}
	var meta : Variant = %SourceSelector.get_item_metadata(%SourceSelector.selected)
	if !(meta is Dictionary):
		return {}
	var file_id : int = int((meta as Dictionary).get("file_id", -1))
	var clip_id : int = int((meta as Dictionary).get("clip_id", -1))
	if !FileLogic.has(file_id):
		return {}

	var file : FileData = FileLogic.get_data(file_id)
	var fps : float = Project.data.framerate if Project.data != null else 30.0
	var stream_idx : int = -1
	var start_sec : float = 0.0
	var dur_sec : float = -1.0
	var clip_start : int = 0
	var speed : float = 1.0
	if clip_id != -1 && ClipLogic.has(clip_id):
		var clip : ClipData = ClipLogic.get_data(clip_id)
		if clip != null:
			speed = clip.speed if clip.speed > 0.0 else 1.0
			start_sec = float(clip.begin) / fps
			dur_sec = float(clip.duration) * speed / fps
			clip_start = clip.start
			if clip.effects != null:
				stream_idx = clip.effects.audio_stream_index

	var src : Dictionary = {
		"path": file.path, "stream_index": stream_idx, "start_sec": start_sec, "duration_sec": dur_sec,
		"clip_offset_sec": float(clip_start) / fps, "clip_start_frame": clip_start, "speed": speed,
		"file_id": file_id, "clip_id": clip_id, "base_name": file.nickname.get_basename().validate_filename(),
	}
	return AudioAIRuntime.instance.resolve_original_source(src) if (trace_to_original && AudioAIRuntime.instance != null) else src


func _get_selected_model_id() -> String:
	return str(%ModelSelector.get_item_metadata(%ModelSelector.selected)) if %ModelSelector.selected >= 0 else "medium_en"


func _set_busy(busy : bool, show_cancel : bool = false) -> void:
	for btn : Button in [%TranscribeButton, %DenoiseButton, %SplitStemsButton, %MarkSilenceButton, %CutSilenceButton, %DownloadDeepFilterButton, %DownloadWhisperBinButton, %DownloadModelButton, %DownloadDemucsButton]:
		btn.disabled = busy
	%ProgressBar.visible = busy
	%CancelButton.visible = busy && show_cancel


func _update_transcript_buttons() -> void:
	var has : bool = !_segments.is_empty()
	for btn : Button in [%AddSubsButton, %AddMarkersButton, %ExportSrtButton, %CopyTextButton]:
		btn.disabled = !has
	%CutSegmentButton.disabled = !(has && %TranscriptList.get_selected_items().size() > 0 && ClipLogic.has(_last_source_clip_id))


func _populate_transcript_list() -> void:
	%TranscriptList.clear()
	for seg : Dictionary in _segments:
		%TranscriptList.add_item("[%s] %s" % [_format_short_ms(int(seg["start_ms"])), str(seg["text"])])
	_update_transcript_buttons()


static func _format_short_ms(total_ms : int) -> String:
	var s : int = maxi(0, total_ms / 1000)
	return "%02d:%02d" % [s / 60, s % 60]


func _require_source() -> Dictionary:
	if AudioAIRuntime.instance == null:
		return {}
	var src : Dictionary = _resolve_active_source(true)
	if src.is_empty():
		NotificationManager.warning("GoZen Audio: Select a clip or audio/video file first.")
	return src


func _on_transcribe_pressed() -> void:
	var src : Dictionary = _require_source()
	if src.is_empty():
		return
	var tools : Node = AudioAIRuntime.instance.tools
	var wh : String = tools.get_whisper_cli_path()
	if wh.is_empty():
		NotificationManager.warning("GoZen Audio: whisper.cpp CLI not installed. Open the Setup tab to download it.")
		return
	var mid : String = _get_selected_model_id()
	if !tools.has_whisper_model(mid):
		NotificationManager.warning("GoZen Audio: Whisper model not downloaded yet. Open the Setup tab to download it.")
		return
	AudioAIRuntime.instance.runner.run_transcribe(wh, tools.get_whisper_model_path(mid), src, %LanguageEdit.text.strip_edges())


func _on_denoise_pressed() -> void:
	var src : Dictionary = _require_source()
	if src.is_empty():
		return
	var df : String = AudioAIRuntime.instance.tools.get_deepfilter_path()
	if df.is_empty():
		NotificationManager.warning("GoZen Audio: DeepFilterNet not installed. Open the Setup tab to download it.")
		return
	AudioAIRuntime.instance.runner.run_denoise(df, src, AudioAIRuntime.instance.get_output_dir("denoised"), %AttenSlider.value, %DenoiseModeSelector.selected)


func _on_reset_audio_pressed() -> void:
	if AudioJobRunner.reset_clip_audio(int(_resolve_active_source(false).get("clip_id", -1))):
		_update_reset_button()
		%StatusLabel.text = "Restored original clip audio."
		NotificationManager.info("GoZen Audio: Restored original clip audio.")


func _on_split_stems_pressed() -> void:
	var src : Dictionary = _require_source()
	if src.is_empty():
		return
	var demucs : String = AudioAIRuntime.instance.tools.get_demucs_path()
	if demucs.is_empty():
		NotificationManager.warning("GoZen Audio: Demucs not installed. Open the Setup tab and click Download.")
		return
	AudioAIRuntime.instance.runner.run_stem_split(demucs, src, AudioAIRuntime.instance.get_output_dir("stems"), %StemModeSelector.selected == 0)


func _on_silence_pressed(cut : bool) -> void:
	var src : Dictionary = _require_source()
	if src.is_empty():
		return
	if cut && !ClipLogic.has(int(src["clip_id"])):
		NotificationManager.warning("GoZen Audio: Select a clip on the timeline to cut silences.")
		return
	AudioAIRuntime.instance.runner.run_silence_detect(src, %SilenceDbSpin.value, int(%SilenceMsSpin.value), int(%SilencePadSpin.value), cut)


func _on_export_srt_pressed() -> void:
	var dlg := FileDialog.new()
	dlg.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.filters = PackedStringArray(["*.srt ; SubRip Subtitles"])
	dlg.current_file = "subtitles.srt"
	dlg.file_selected.connect(func(path : String) -> void:
		var f : FileAccess = FileAccess.open(path, FileAccess.WRITE)
		if f != null:
			f.store_string(AudioJobRunner.format_srt(_segments))
			f.close()
			NotificationManager.info("GoZen Audio: Saved %s" % path.get_file())
		else:
			NotificationManager.error("GoZen Audio: Could not write %s" % path)
		dlg.queue_free())
	dlg.canceled.connect(dlg.queue_free)
	add_child(dlg)
	dlg.popup_centered_ratio(0.55)


func _on_cut_segment_pressed() -> void:
	var sel : PackedInt32Array = %TranscriptList.get_selected_items()
	if sel.is_empty() || !ClipLogic.has(_last_source_clip_id) || sel[0] < 0 || sel[0] >= _segments.size():
		return
	var seg : Dictionary = _segments[sel[0]]
	var ranges : Array[Dictionary] = [{ "start_sec": float(seg["start_ms"]) / 1000.0, "end_sec": float(seg["end_ms"]) / 1000.0 }]
	if AudioJobRunner.cut_time_ranges_from_clip(ClipLogic.get_data(_last_source_clip_id), ranges, true) > 0:
		_segments.remove_at(sel[0])
		_populate_transcript_list()
		NotificationManager.info("GoZen Audio: Cut selected segment from clip.")


func _on_transcript_item_activated(index : int) -> void:
	if index < 0 || index >= _segments.size():
		return
	var fps : float = Project.data.framerate if Project.data != null else 30.0
	EditorCore.scrub_to_frame(int(round(_last_clip_offset_sec * fps)) + AudioJobRunner.source_sec_to_frames(float(_segments[index]["start_ms"]) / 1000.0, _last_clip_speed, fps))


func _on_download_progress(item_name : String, dl : int, total : int) -> void:
	var mb : float = float(dl) / 1048576.0
	%ProgressBar.indeterminate = total <= 0
	if total > 0:
		%ProgressBar.max_value = float(total)
		%ProgressBar.value = float(dl)
		%StatusLabel.text = "Downloading %s: %.1f / %.1f MB" % [item_name, mb, float(total) / 1048576.0]
	else:
		%StatusLabel.text = "Downloading %s: %.1f MB..." % [item_name, mb]


func _on_download_finished(_item : String, ok : bool, msg : String) -> void:
	_set_busy(false)
	%StatusLabel.text = msg
	if ok:
		NotificationManager.info("GoZen Audio: %s" % msg)
	else:
		NotificationManager.error("GoZen Audio: %s" % msg)


func _on_job_finished(job_type : String, ok : bool, payload : Dictionary) -> void:
	_set_busy(false)
	if !ok:
		var err : String = str(payload.get("error", "Audio job failed."))
		%StatusLabel.text = err
		NotificationManager.error("GoZen Audio: %s" % err)
		return
	match job_type:
		"transcribe":
			_segments.assign(payload.get("segments", []))
			_last_clip_offset_sec = float(payload.get("clip_offset_sec", 0.0))
			_last_source_clip_id = int(payload.get("clip_id", -1))
			_last_clip_speed = float(payload.get("speed", 1.0))
			_populate_transcript_list()
			%StatusLabel.text = "Transcribed %d segment(s)." % _segments.size()
			NotificationManager.info("GoZen Audio: %s" % %StatusLabel.text)
		"denoise":
			var wav : String = str(payload.get("output_wav", ""))
			var src : Dictionary = payload.get("src", {}) as Dictionary
			AudioAIRuntime.instance.register_generated_file(wav, src)
			AudioJobRunner.apply_generated_audio([wav], int(payload.get("apply_mode", 0)), src)
			_update_reset_button()
			%StatusLabel.text = "Denoised from original audio: %s" % wav.get_file()
			NotificationManager.info("GoZen Audio: Denoise complete.")
		"stems":
			var stems : Array[String] = []
			stems.assign(payload.get("stem_files", []))
			var src : Dictionary = payload.get("src", {}) as Dictionary
			for s : String in stems:
				AudioAIRuntime.instance.register_generated_file(s, src)
			AudioJobRunner.apply_generated_audio(stems, 1, src)
			%StatusLabel.text = "Split original audio into %d stem track(s)." % stems.size()
			NotificationManager.info("GoZen Audio: %s" % %StatusLabel.text)
		"silence":
			var sils : Array[Dictionary] = []
			sils.assign(payload.get("silences", []))
			var src : Dictionary = payload.get("src", {}) as Dictionary
			if sils.is_empty():
				%StatusLabel.text = "No silent gaps found matching threshold."
				NotificationManager.info("GoZen Audio: No silent gaps found.")
				return
			var cid : int = int(src.get("clip_id", -1))
			if bool(payload.get("cut_immediately", false)) && ClipLogic.has(cid):
				%StatusLabel.text = "Removed %d silent gap(s) from clip." % AudioJobRunner.cut_time_ranges_from_clip(ClipLogic.get_data(cid), sils, true)
			else:
				var fps : float = Project.data.framerate if Project.data != null else 30.0
				var speed : float = float(src.get("speed", 1.0))
				if speed <= 0.0:
					speed = 1.0
				for s : Dictionary in sils:
					var f_nr : int = int(src.get("clip_start_frame", 0)) + AudioJobRunner.source_sec_to_frames(float(s["start_sec"]), speed, fps)
					MarkerLogic.add(f_nr, "Silence (%d ms)" % int(round((float(s["end_sec"]) - float(s["start_sec"])) / speed * 1000.0)), 1)
				%StatusLabel.text = "Marked %d silent gap(s) on timeline." % sils.size()
			NotificationManager.info("GoZen Audio: %s" % %StatusLabel.text)
