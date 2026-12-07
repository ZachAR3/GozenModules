extends Node


const AudioWavUtil = preload("res://modules/gozen_audio/Scripts/AudioWavUtil.gd")


# Signals

signal job_started(label : String)
signal job_status(message : String)
signal job_finished(job_type : String, success : bool, payload : Dictionary)


# Internal variables

var _thread : Thread = null
var _is_running : bool = false


# Godot functions

func _exit_tree() -> void:
	if _thread != null && _thread.is_started():
		_thread.wait_to_finish()
		_thread = null


# Public API

func is_busy() -> bool:
	return _is_running


func run_transcribe(
		whisper_bin : String,
		model_path : String,
		src : Dictionary,
		language : String) -> void:
	if !_can_start(): return

	var work_dir : String = _make_job_dir("whisper")
	var wav_path : String = work_dir.path_join("input_16k.wav")
	var out_prefix : String = work_dir.path_join("transcript")

	_start_thread("Transcribing audio...", func() -> void:
		_emit_status("Extracting 16 kHz mono WAV from original audio...")
		var err : Error = AudioWavUtil.write_wav_from_file(
				str(src["path"]), wav_path, 16000, true,
				int(src["stream_index"]), float(src["start_sec"]), float(src["duration_sec"]))
		if err != OK:
			_finish_job("transcribe", false, { "error": "Failed to extract audio (error %d)." % err })
			return

		_emit_status("Running whisper.cpp...")
		var args : PackedStringArray = PackedStringArray([
			"-m", model_path, "-f", wav_path, "-oj", "-osrt", "-of", out_prefix,
		])
		if !language.is_empty() && language != "auto":
			args.append("-l")
			args.append(language)

		var output : Array = []
		var exit_code : int = _exec_whisper(whisper_bin, args, output)
		if exit_code != 0:
			_finish_job("transcribe", false, { "error": _format_cli_error("whisper.cpp", output, exit_code) })
			return

		var segments : Array[Dictionary] = _parse_whisper_json(out_prefix + ".json")
		if segments.is_empty():
			segments = _parse_srt_file(out_prefix + ".srt")

		_finish_job("transcribe", true, {
			"segments": segments,
			"clip_offset_sec": float(src["clip_offset_sec"]),
			"clip_id": int(src.get("clip_id", -1)),
			"speed": float(src.get("speed", 1.0)),
		})
	)


func run_denoise(
		deepfilter_bin : String,
		src : Dictionary,
		output_dir : String,
		atten_limit_db : float,
		apply_mode : int) -> void:
	if !_can_start(): return

	var atten_int : int = int(round(atten_limit_db))
	var clip_id : int = int(src["clip_id"])
	var suffix : String = "_c%d_%ddB" % [clip_id, atten_int] if clip_id != -1 else "_%ddB" % atten_int
	var out_name : String = "%s_denoised%s.wav" % [str(src["base_name"]), suffix]
	var work_dir : String = _make_job_dir("denoise")
	var input_wav : String = work_dir.path_join(out_name)

	_start_thread("Denoising original audio (%d dB)..." % atten_int, func() -> void:
		_emit_status("Extracting 48 kHz WAV from original audio...")
		var err : Error = AudioWavUtil.write_wav_from_file(
				str(src["path"]), input_wav, 48000, false,
				int(src["stream_index"]), float(src["start_sec"]), float(src["duration_sec"]))
		if err != OK:
			_finish_job("denoise", false, { "error": "Failed to extract audio (error %d)." % err })
			return

		DirAccess.make_dir_recursive_absolute(output_dir)
		_emit_status("Running DeepFilterNet...")
		var args : PackedStringArray = PackedStringArray([input_wav, "-o", output_dir])
		if atten_limit_db < 99.5:
			args.append("-a")
			args.append(str(snappedf(atten_limit_db, 0.5)))

		var output : Array = []
		var exit_code : int = OS.execute(deepfilter_bin, args, output, true)
		var out_wav : String = output_dir.path_join(out_name)
		if exit_code != 0 || !FileAccess.file_exists(out_wav):
			_finish_job("denoise", false, { "error": _format_cli_error("DeepFilterNet", output, exit_code) })
			return

		_finish_job("denoise", true, {
			"output_wav": out_wav,
			"apply_mode": apply_mode,
			"src": src,
		})
	)


func run_stem_split(
		demucs_bin : String,
		src : Dictionary,
		output_dir : String,
		two_stems_vocals : bool) -> void:
	if !_can_start(): return

	var clip_id : int = int(src["clip_id"])
	var stem_base : String = "%s_c%d" % [str(src["base_name"]), clip_id] if clip_id != -1 else str(src["base_name"])
	var work_dir : String = _make_job_dir("stems")
	var input_wav : String = work_dir.path_join(stem_base + ".wav")
	var rocm_gfx : String = str(Settings.get_module_setting("gozen_audio", "rocm_gfx_override", "")).strip_edges()

	_start_thread("Splitting original audio stems...", func() -> void:
		_emit_status("Extracting 44.1 kHz stereo WAV from original audio...")
		var err : Error = AudioWavUtil.write_wav_from_file(
				str(src["path"]), input_wav, 44100, false,
				int(src["stream_index"]), float(src["start_sec"]), float(src["duration_sec"]))
		if err != OK:
			_finish_job("stems", false, { "error": "Failed to extract audio (error %d)." % err })
			return

		DirAccess.make_dir_recursive_absolute(output_dir)
		_emit_status("Running Demucs stem separation (first run downloads Demucs weights)...")
		var args : PackedStringArray = PackedStringArray(["-o", output_dir])
		if two_stems_vocals:
			args.append("--two-stems")
			args.append("vocals")
		args.append(input_wav)

		var run_started : int = int(Time.get_unix_time_from_system())
		var output : Array = []
		var exit_code : int = _exec_demucs(demucs_bin, args, rocm_gfx, output)
		if exit_code != 0:
			_finish_job("stems", false, { "error": _format_cli_error("Demucs", output, exit_code) })
			return

		var stem_files : Array[String] = _collect_stem_wavs(output_dir, stem_base, run_started)
		if stem_files.is_empty():
			_finish_job("stems", false, { "error": "Demucs finished but no output WAV stems were found." })
			return

		_finish_job("stems", true, {
			"stem_files": stem_files,
			"src": src,
		})
	)


func run_silence_detect(
		src : Dictionary,
		threshold_db : float,
		min_silence_ms : int,
		padding_ms : int,
		cut_immediately : bool) -> void:
	if !_can_start(): return

	_start_thread("Scanning original audio for silences...", func() -> void:
		_emit_status("Analyzing waveform...")
		var silences : Array[Dictionary] = AudioWavUtil.detect_silences(
				str(src["path"]), threshold_db, min_silence_ms, padding_ms,
				int(src["stream_index"]), float(src["start_sec"]), float(src["duration_sec"]))

		_finish_job("silence", true, {
			"silences": silences,
			"src": src,
			"cut_immediately": cut_immediately,
		})
	)


# Timeline integration helpers (main thread)

static func format_srt(segments : Array[Dictionary]) -> String:
	var lines := PackedStringArray()
	for i : int in segments.size():
		var seg : Dictionary = segments[i]
		lines.append(str(i + 1))
		lines.append("%s --> %s" % [_ms_to_srt_time(int(seg["start_ms"])), _ms_to_srt_time(int(seg["end_ms"]))])
		lines.append(str(seg["text"]).strip_edges())
		lines.append("")
	return "\n".join(lines)


static func source_sec_to_frames(sec : float, speed : float, fps : float) -> int:
	return int(round((sec / (speed if speed > 0.0 else 1.0)) * fps))


static func add_subtitles_to_timeline(segments : Array[Dictionary], base_frame : int, speed : float = 1.0, font_size : int = 56) -> int:
	if segments.is_empty():
		return 0

	var fps : float = Project.data.framerate
	var target_track : int = _find_empty_track()
	var requests : Array[RequestClipAdd] = []

	for seg : Dictionary in segments:
		var text_str : String = str(seg.get("text", "")).strip_edges()
		if text_str.is_empty(): continue

		var start_frame : int = base_frame + source_sec_to_frames(float(seg["start_ms"]) / 1000.0, speed, fps)
		var end_frame : int = base_frame + source_sec_to_frames(float(seg["end_ms"]) / 1000.0, speed, fps)
		var dur_frames : int = maxi(1, end_frame - start_frame)

		var file_data : FileData = FileLogic._create_file("temp://text")
		if file_data == null: continue

		file_data.duration = dur_frames
		file_data.nickname = "Sub: " + text_str.left(28)
		if file_data.text_effect != null:
			file_data.text_effect.keyframes["text_data"] = { 0: text_str }
			file_data.text_effect.keyframes["text_h_align"] = { 0: 1 }
			file_data.text_effect.keyframes["text_v_align"] = { 0: 2 }
			file_data.text_effect.keyframes["font_size"] = { 0: font_size }
			file_data.text_effect._cache_dirty = true

		FileLogic.files[file_data.id] = file_data
		FileLogic.load_data(file_data)
		FileLogic.added.emit(file_data)

		var req := RequestClipAdd.new()
		req.file = file_data
		req.type = Type.TEXT
		req.track = target_track
		req.frame = start_frame
		req.duration = dur_frames
		requests.append(req)

	if !requests.is_empty():
		ClipLogic.add(requests)
	return requests.size()


static func add_segments_as_markers(segments : Array[Dictionary], base_frame : int, marker_type : int = 0, speed : float = 1.0) -> int:
	var fps : float = Project.data.framerate
	var count : int = 0
	for seg : Dictionary in segments:
		var text_str : String = str(seg.get("text", "")).strip_edges()
		if text_str.is_empty(): continue
		var frame_nr : int = base_frame + source_sec_to_frames(float(seg["start_ms"]) / 1000.0, speed, fps)
		MarkerLogic.add(frame_nr, text_str.left(60), marker_type)
		count += 1
	return count


static func cut_time_ranges_from_clip(clip : ClipData, ranges_sec : Array[Dictionary], ripple : bool = true) -> int:
	if clip == null || ranges_sec.is_empty():
		return 0

	var fps : float = Project.data.framerate
	var local_ranges : Array[Vector2i] = []
	for r : Dictionary in ranges_sec:
		var start_f : int = clampi(source_sec_to_frames(float(r["start_sec"]), clip.speed, fps), 0, clip.duration)
		var end_f : int = clampi(source_sec_to_frames(float(r["end_sec"]), clip.speed, fps), 0, clip.duration)
		if end_f - start_f >= 2:
			local_ranges.append(Vector2i(start_f, end_f))

	if local_ranges.is_empty():
		return 0

	local_ranges.sort_custom(func(a : Vector2i, b : Vector2i) -> bool: return a.x < b.x)
	ClipLogic.auto_cut_silence(clip, local_ranges, false, ripple)
	return local_ranges.size()


static func import_or_reload_audio(wav_paths : Array[String]) -> Array[FileData]:
	var result : Array[FileData] = []
	var to_add : Array[String] = []
	var existing_by_path : Dictionary = {}

	for f : FileData in FileLogic.files.values():
		existing_by_path[f.path] = f

	for p : String in wav_paths:
		if existing_by_path.has(p):
			var existing : FileData = existing_by_path[p] as FileData
			FileLogic.reload(existing)
			result.append(existing)
		else:
			to_add.append(p)

	if !to_add.is_empty():
		FileLogic.add(to_add)
		for f : FileData in FileLogic.files.values():
			if f.path in to_add:
				result.append(f)

	return result


static func apply_generated_audio(wav_paths : Array[String], apply_mode : int, src : Dictionary) -> void:
	# apply_mode: 0 = Replace Clip/File Audio (ATO), 1 = Add Synced Audio Track(s), 2 = Media Pool Only
	if wav_paths.is_empty():
		return

	var files : Array[FileData] = import_or_reload_audio(wav_paths)
	if files.is_empty() || apply_mode == 2:
		return

	var clip_id : int = int(src.get("clip_id", -1))
	var file_id : int = int(src.get("file_id", -1))

	if apply_mode == 0 && files.size() == 1:
		if clip_id != -1 && ClipLogic.has(clip_id):
			var clip : ClipData = ClipLogic.get_data(clip_id)
			var fps : float = Project.data.framerate if Project.data != null else 30.0
			ClipLogic.apply_replace_audio(clip, files[0].id, float(clip.begin) / fps)
			return
		if file_id != -1 && FileLogic.has(file_id):
			var src_file : FileData = FileLogic.get_data(file_id)
			if src_file != null:
				FileLogic.apply_replace_audio(src_file, files[0], 0.0)
				return

	# Place each audio file on its own free track aligned to source clip start
	var start_frame : int = int(src.get("clip_start_frame", 0))
	var fps_place : float = Project.data.framerate if Project.data != null else 30.0
	var fallback_frames : int = maxi(1, int(round(float(src.get("duration_sec", 0.0)) * fps_place)))
	var used_tracks : Array[int] = []
	var requests : Array[RequestClipAdd] = []
	for i : int in files.size():
		var dur : int = files[i].duration if files[i].duration > 0 else fallback_frames
		var track : int = _find_free_track(start_frame, dur, used_tracks)
		used_tracks.append(track)
		var req := RequestClipAdd.new()
		req.file = files[i]
		req.type = Type.AUDIO
		req.track = track
		req.frame = start_frame
		requests.append(req)

	if !requests.is_empty():
		ClipLogic.add(requests)


static func reset_clip_audio(clip_id : int) -> bool:
	if clip_id == -1 || !ClipLogic.has(clip_id):
		return false
	var clip : ClipData = ClipLogic.get_data(clip_id)
	if clip == null || clip.effects == null || !clip.effects.ato_active:
		return false
	ClipLogic.apply_replace_audio(clip, -1, 0.0)
	return true


# Internal functions

func _can_start() -> bool:
	if _is_running:
		NotificationManager.warning("GoZen Audio: Another audio job is already running.")
		return false
	return true


func _start_thread(label : String, task : Callable) -> void:
	if _thread != null && _thread.is_started():
		_thread.wait_to_finish()
	_is_running = true
	job_started.emit(label)
	_thread = Thread.new()
	_thread.start(task)


func _emit_status(message : String) -> void:
	job_status.emit.call_deferred(message)


func _finish_job(job_type : String, success : bool, payload : Dictionary) -> void:
	_on_thread_done.call_deferred(job_type, success, payload)


func _on_thread_done(job_type : String, success : bool, payload : Dictionary) -> void:
	if _thread != null && _thread.is_started():
		_thread.wait_to_finish()
	_thread = null
	_is_running = false
	job_finished.emit(job_type, success, payload)


func _exec_whisper(whisper_bin : String, args : PackedStringArray, output : Array) -> int:
	if OS.get_name() == "Linux":
		var env_args : PackedStringArray = PackedStringArray([
			"LD_LIBRARY_PATH=" + whisper_bin.get_base_dir(),
			whisper_bin,
		])
		env_args.append_array(args)
		return OS.execute("env", env_args, output, true)
	return OS.execute(whisper_bin, args, output, true)


func _exec_demucs(demucs_bin : String, args : PackedStringArray, rocm_gfx : String, output : Array) -> int:
	if OS.get_name() == "Linux" && !rocm_gfx.is_empty():
		var env_args : PackedStringArray = PackedStringArray([
			"HSA_OVERRIDE_GFX_VERSION=" + rocm_gfx,
			demucs_bin,
		])
		env_args.append_array(args)
		return OS.execute("env", env_args, output, true)
	return OS.execute(demucs_bin, args, output, true)


static func _format_cli_error(tool_name : String, output : Array, exit_code : int) -> String:
	var detail : String = str(output[0]).strip_edges() if !output.is_empty() else "exit code %d" % exit_code
	detail = detail.replace("\r", " ").replace("\n", " ").replace("\"", "'")
	return "%s failed: %s" % [tool_name, detail.right(240)]


func _make_job_dir(prefix : String) -> String:
	var path : String = ProjectSettings.globalize_path("user://gozen_audio/cache/%s_%d" % [prefix, Time.get_ticks_msec()])
	DirAccess.make_dir_recursive_absolute(path)
	return path


static func _find_free_track(start_frame : int, duration : int, reserved : Array[int] = []) -> int:
	var end_frame : int = start_frame + maxi(1, duration)
	var t : int = 0
	while t in reserved || (t < TrackLogic.track_clips.size() && !TrackLogic.get_clips_in_range(t, start_frame, end_frame).is_empty()):
		t += 1
	return t


static func _find_empty_track() -> int:
	for i : int in TrackLogic.track_clips.size():
		if TrackLogic.track_clips[i].clips.is_empty():
			return i
	return TrackLogic.tracks.size()


static func _parse_whisper_json(json_path : String) -> Array[Dictionary]:
	var result : Array[Dictionary] = []
	if !FileAccess.file_exists(json_path): return result
	var parsed : Variant = JSON.parse_string(FileAccess.get_file_as_string(json_path))
	if !(parsed is Dictionary): return result

	var transcription : Variant = (parsed as Dictionary).get("transcription", [])
	if !(transcription is Array): return result

	for item : Variant in (transcription as Array):
		if !(item is Dictionary): continue
		var entry : Dictionary = item as Dictionary
		var text_str : String = str(entry.get("text", "")).strip_edges()
		if text_str.is_empty(): continue
		var offsets : Variant = entry.get("offsets", {})
		result.append({
			"start_ms": int((offsets as Dictionary).get("from", 0)) if offsets is Dictionary else 0,
			"end_ms": int((offsets as Dictionary).get("to", 0)) if offsets is Dictionary else 0,
			"text": text_str,
		})
	return result


static func _parse_srt_file(srt_path : String) -> Array[Dictionary]:
	var result : Array[Dictionary] = []
	if !FileAccess.file_exists(srt_path): return result

	for block : String in FileAccess.get_file_as_string(srt_path).replace("\r\n", "\n").split("\n\n", false):
		var lines : PackedStringArray = block.strip_edges().split("\n")
		if lines.size() < 3: continue
		var times : PackedStringArray = lines[1].split("-->")
		if times.size() != 2: continue
		var text_lines := PackedStringArray()
		for i : int in range(2, lines.size()):
			text_lines.append(lines[i])
		result.append({
			"start_ms": _srt_time_to_ms(times[0].strip_edges()),
			"end_ms": _srt_time_to_ms(times[1].strip_edges()),
			"text": " ".join(text_lines).strip_edges(),
		})
	return result


static func _srt_time_to_ms(ts : String) -> int:
	var parts : PackedStringArray = ts.replace(".", ",").split(",")
	var hms : PackedStringArray = parts[0].split(":")
	if hms.size() != 3: return 0
	var ms : int = int(parts[1]) if parts.size() > 1 else 0
	return ((int(hms[0]) * 3600) + (int(hms[1]) * 60) + int(hms[2])) * 1000 + ms


static func _ms_to_srt_time(total_ms : int) -> String:
	var clamped : int = maxi(0, total_ms)
	var total_sec : int = clamped / 1000
	return "%02d:%02d:%02d,%03d" % [total_sec / 3600, (total_sec / 60) % 60, total_sec % 60, clamped % 1000]


# Only this run's WAVs from Demucs' <model>/<stem_base>/ folder
static func _collect_stem_wavs(root_dir : String, stem_base : String, min_mtime : int) -> Array[String]:
	var found : Array[String] = []
	for model_dir : String in DirAccess.get_directories_at(root_dir):
		var stem_dir : String = root_dir.path_join(model_dir).path_join(stem_base)
		if !DirAccess.dir_exists_absolute(stem_dir):
			continue
		for fname : String in DirAccess.get_files_at(stem_dir):
			var full : String = stem_dir.path_join(fname)
			if fname.to_lower().ends_with(".wav") && FileAccess.get_modified_time(full) >= min_mtime:
				found.append(full)
	found.sort()
	return found
