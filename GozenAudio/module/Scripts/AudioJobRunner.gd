extends Node


const AudioWavUtil = preload("res://modules/gozen_audio/Scripts/AudioWavUtil.gd")

signal job_started(label : String)
signal job_status(message : String)
signal job_finished(job_type : String, success : bool, payload : Dictionary)

var _thread : Thread = null
var _is_running : bool = false


func _exit_tree() -> void:
	if _thread != null && _thread.is_started():
		_thread.wait_to_finish()
		_thread = null


func is_busy() -> bool:
	return _is_running


func run_transcribe(whisper_bin : String, model_path : String, src : Dictionary, language : String) -> void:
	if !_can_start():
		return
	var work : String = _make_job_dir("whisper")
	var wav : String = work.path_join("input_16k.wav")
	var prefix : String = work.path_join("transcript")

	_start_thread("Transcribing audio...", func() -> void:
		if !_extract_or_fail("transcribe", src, wav, 16000, true, "Extracting 16 kHz mono WAV from original audio..."):
			return
		job_status.emit.call_deferred("Running whisper.cpp...")
		var args := PackedStringArray(["-m", model_path, "-f", wav, "-oj", "-osrt", "-of", prefix])
		if !language.is_empty() && language != "auto":
			args.append_array(PackedStringArray(["-l", language]))
		var out : Array = []
		var code : int = _exec_env(whisper_bin, args, "LD_LIBRARY_PATH=" + whisper_bin.get_base_dir() if OS.get_name() == "Linux" else "", out)
		if code != 0:
			_finish_job("transcribe", false, { "error": _format_cli_error("whisper.cpp", out, code) })
			return
		var segs : Array[Dictionary] = _parse_whisper_json(prefix + ".json")
		if segs.is_empty():
			segs = _parse_srt_file(prefix + ".srt")
		_finish_job("transcribe", true, { "segments": segs, "clip_offset_sec": float(src["clip_offset_sec"]), "clip_id": int(src.get("clip_id", -1)), "speed": float(src.get("speed", 1.0)) })
	)


func run_denoise(deepfilter_bin : String, src : Dictionary, output_dir : String, atten_limit_db : float, apply_mode : int) -> void:
	if !_can_start():
		return
	var atten_int : int = int(round(atten_limit_db))
	var clip_id : int = int(src["clip_id"])
	var out_name : String = "%s_denoised%s.wav" % [str(src["base_name"]), ("_c%d_%ddB" % [clip_id, atten_int]) if clip_id != -1 else ("_%ddB" % atten_int)]
	var input_wav : String = _make_job_dir("denoise").path_join(out_name)

	_start_thread("Denoising original audio (%d dB)..." % atten_int, func() -> void:
		if !_extract_or_fail("denoise", src, input_wav, 48000, false, "Extracting 48 kHz WAV from original audio..."):
			return
		DirAccess.make_dir_recursive_absolute(output_dir)
		job_status.emit.call_deferred("Running DeepFilterNet...")
		var args := PackedStringArray([input_wav, "-o", output_dir])
		if atten_limit_db < 99.5:
			args.append_array(PackedStringArray(["-a", str(snappedf(atten_limit_db, 0.5))]))
		var out : Array = []
		var code : int = OS.execute(deepfilter_bin, args, out, true)
		var out_wav : String = output_dir.path_join(out_name)
		if code != 0 || !FileAccess.file_exists(out_wav):
			_finish_job("denoise", false, { "error": _format_cli_error("DeepFilterNet", out, code) })
			return
		_finish_job("denoise", true, { "output_wav": out_wav, "apply_mode": apply_mode, "src": src })
	)


func run_stem_split(demucs_bin : String, src : Dictionary, output_dir : String, two_stems_vocals : bool) -> void:
	if !_can_start():
		return
	var clip_id : int = int(src["clip_id"])
	var stem_base : String = ("%s_c%d" % [str(src["base_name"]), clip_id]) if clip_id != -1 else str(src["base_name"])
	var input_wav : String = _make_job_dir("stems").path_join(stem_base + ".wav")
	var rocm_gfx : String = str(Settings.get_module_setting("gozen_audio", "rocm_gfx_override", "")).strip_edges()

	_start_thread("Splitting original audio stems...", func() -> void:
		if !_extract_or_fail("stems", src, input_wav, 44100, false, "Extracting 44.1 kHz stereo WAV from original audio..."):
			return
		DirAccess.make_dir_recursive_absolute(output_dir)
		job_status.emit.call_deferred("Running Demucs stem separation (first run downloads Demucs weights)...")
		var args := PackedStringArray(["-o", output_dir])
		if two_stems_vocals:
			args.append_array(PackedStringArray(["--two-stems", "vocals"]))
		args.append(input_wav)
		var started : int = int(Time.get_unix_time_from_system())
		var out : Array = []
		var code : int = _exec_env(demucs_bin, args, "HSA_OVERRIDE_GFX_VERSION=" + rocm_gfx if (OS.get_name() == "Linux" && !rocm_gfx.is_empty()) else "", out)
		if code != 0:
			_finish_job("stems", false, { "error": _format_cli_error("Demucs", out, code) })
			return
		var stems : Array[String] = _collect_stem_wavs(output_dir, stem_base, started)
		if stems.is_empty():
			_finish_job("stems", false, { "error": "Demucs finished but no output WAV stems were found." })
			return
		_finish_job("stems", true, { "stem_files": stems, "src": src })
	)


func run_silence_detect(src : Dictionary, threshold_db : float, min_silence_ms : int, padding_ms : int, cut_immediately : bool) -> void:
	if !_can_start():
		return
	_start_thread("Scanning original audio for silences...", func() -> void:
		job_status.emit.call_deferred("Analyzing waveform...")
		var silences : Array[Dictionary] = AudioWavUtil.detect_silences(str(src["path"]), threshold_db, min_silence_ms, padding_ms, int(src["stream_index"]), float(src["start_sec"]), float(src["duration_sec"]))
		_finish_job("silence", true, { "silences": silences, "src": src, "cut_immediately": cut_immediately })
	)


static func format_srt(segments : Array[Dictionary]) -> String:
	var lines := PackedStringArray()
	for i : int in segments.size():
		var seg : Dictionary = segments[i]
		lines.append("%d\n%s --> %s\n%s\n" % [i + 1, _ms_to_srt_time(int(seg["start_ms"])), _ms_to_srt_time(int(seg["end_ms"])), str(seg["text"]).strip_edges()])
	return "\n".join(lines)


static func source_sec_to_frames(sec : float, speed : float, fps : float) -> int:
	return int(round((sec / (speed if speed > 0.0 else 1.0)) * fps))


static func add_subtitles_to_timeline(segments : Array[Dictionary], base_frame : int, speed : float = 1.0, font_size : int = 56) -> int:
	if segments.is_empty():
		return 0
	var fps : float = Project.data.framerate
	var target_track : int = TrackLogic.tracks.size()
	for i : int in TrackLogic.track_clips.size():
		if TrackLogic.track_clips[i].clips.is_empty():
			target_track = i
			break
	var reqs : Array[RequestClipAdd] = []
	for seg : Dictionary in segments:
		var text_str : String = str(seg.get("text", "")).strip_edges()
		if text_str.is_empty():
			continue
		var sf : int = base_frame + source_sec_to_frames(float(seg["start_ms"]) / 1000.0, speed, fps)
		var dur : int = maxi(1, base_frame + source_sec_to_frames(float(seg["end_ms"]) / 1000.0, speed, fps) - sf)
		var fd : FileData = FileLogic._create_file("temp://text")
		if fd == null:
			continue
		fd.duration = dur
		fd.nickname = "Sub: " + text_str.left(28)
		if fd.text_effect != null:
			fd.text_effect.keyframes["text_data"] = { 0: text_str }
			fd.text_effect.keyframes["text_h_align"] = { 0: 1 }
			fd.text_effect.keyframes["text_v_align"] = { 0: 2 }
			fd.text_effect.keyframes["font_size"] = { 0: font_size }
			fd.text_effect._cache_dirty = true
		FileLogic.files[fd.id] = fd
		FileLogic.load_data(fd)
		FileLogic.added.emit(fd)
		var req := RequestClipAdd.new()
		req.file = fd
		req.type = Type.TEXT
		req.track = target_track
		req.frame = sf
		req.duration = dur
		reqs.append(req)
	if !reqs.is_empty():
		ClipLogic.add(reqs)
	return reqs.size()


static func add_segments_as_markers(segments : Array[Dictionary], base_frame : int, marker_type : int = 0, speed : float = 1.0) -> int:
	var fps : float = Project.data.framerate
	var count : int = 0
	for seg : Dictionary in segments:
		var text_str : String = str(seg.get("text", "")).strip_edges()
		if text_str.is_empty():
			continue
		MarkerLogic.add(base_frame + source_sec_to_frames(float(seg["start_ms"]) / 1000.0, speed, fps), text_str.left(60), marker_type)
		count += 1
	return count


static func cut_time_ranges_from_clip(clip : ClipData, ranges_sec : Array[Dictionary], ripple : bool = true) -> int:
	if clip == null || ranges_sec.is_empty():
		return 0
	var fps : float = Project.data.framerate
	var local : Array[Vector2i] = []
	for r : Dictionary in ranges_sec:
		var sf : int = clampi(source_sec_to_frames(float(r["start_sec"]), clip.speed, fps), 0, clip.duration)
		var ef : int = clampi(source_sec_to_frames(float(r["end_sec"]), clip.speed, fps), 0, clip.duration)
		if ef - sf >= 2:
			local.append(Vector2i(sf, ef))
	if local.is_empty():
		return 0
	local.sort_custom(func(a : Vector2i, b : Vector2i) -> bool: return a.x < b.x)
	ClipLogic.auto_cut_silence(clip, local, false, ripple)
	return local.size()


static func import_or_reload_audio(wav_paths : Array[String]) -> Array[FileData]:
	var result : Array[FileData] = []
	var to_add : Array[String] = []
	var by_path : Dictionary = {}
	for f : FileData in FileLogic.files.values():
		by_path[f.path] = f
	for p : String in wav_paths:
		if by_path.has(p):
			FileLogic.reload(by_path[p] as FileData)
			result.append(by_path[p] as FileData)
		else:
			to_add.append(p)
	if !to_add.is_empty():
		FileLogic.add(to_add)
		for f : FileData in FileLogic.files.values():
			if f.path in to_add:
				result.append(f)
	return result


static func apply_generated_audio(wav_paths : Array[String], apply_mode : int, src : Dictionary) -> void:
	if wav_paths.is_empty():
		return
	var files : Array[FileData] = import_or_reload_audio(wav_paths)
	if files.is_empty() || apply_mode == 2:
		return
	var fps : float = Project.data.framerate if Project.data != null else 30.0
	var clip_id : int = int(src.get("clip_id", -1))
	var file_id : int = int(src.get("file_id", -1))
	if apply_mode == 0 && files.size() == 1:
		if clip_id != -1 && ClipLogic.has(clip_id):
			var clip : ClipData = ClipLogic.get_data(clip_id)
			ClipLogic.apply_replace_audio(clip, files[0].id, float(clip.begin) / fps)
			return
		if file_id != -1 && FileLogic.has(file_id) && FileLogic.get_data(file_id) != null:
			FileLogic.apply_replace_audio(FileLogic.get_data(file_id), files[0], 0.0)
			return

	var sf : int = int(src.get("clip_start_frame", 0))
	var fallback : int = maxi(1, int(round(float(src.get("duration_sec", 0.0)) * fps)))
	var used : Array[int] = []
	var reqs : Array[RequestClipAdd] = []
	for f : FileData in files:
		var dur : int = f.duration if f.duration > 0 else fallback
		var t : int = 0
		while t in used || (t < TrackLogic.track_clips.size() && !TrackLogic.get_clips_in_range(t, sf, sf + maxi(1, dur)).is_empty()):
			t += 1
		used.append(t)
		var req := RequestClipAdd.new()
		req.file = f
		req.type = Type.AUDIO
		req.track = t
		req.frame = sf
		reqs.append(req)
	if !reqs.is_empty():
		ClipLogic.add(reqs)


static func reset_clip_audio(clip_id : int) -> bool:
	if clip_id == -1 || !ClipLogic.has(clip_id):
		return false
	var clip : ClipData = ClipLogic.get_data(clip_id)
	if clip == null || clip.effects == null || !clip.effects.ato_active:
		return false
	ClipLogic.apply_replace_audio(clip, -1, 0.0)
	return true


func _extract_or_fail(job_type : String, src : Dictionary, out_wav : String, rate : int, mono : bool, msg : String) -> bool:
	job_status.emit.call_deferred(msg)
	var err : Error = AudioWavUtil.write_wav_from_file(str(src["path"]), out_wav, rate, mono, int(src["stream_index"]), float(src["start_sec"]), float(src["duration_sec"]))
	if err != OK:
		_finish_job(job_type, false, { "error": "Failed to extract audio (error %d)." % err })
		return false
	return true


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


func _finish_job(job_type : String, success : bool, payload : Dictionary) -> void:
	_on_thread_done.call_deferred(job_type, success, payload)


func _on_thread_done(job_type : String, success : bool, payload : Dictionary) -> void:
	if _thread != null && _thread.is_started():
		_thread.wait_to_finish()
	_thread = null
	_is_running = false
	job_finished.emit(job_type, success, payload)


func _exec_env(bin : String, args : PackedStringArray, env_kv : String, out : Array) -> int:
	if !env_kv.is_empty():
		var full := PackedStringArray([env_kv, bin])
		full.append_array(args)
		return OS.execute("env", full, out, true)
	return OS.execute(bin, args, out, true)


static func _format_cli_error(tool_name : String, out : Array, code : int) -> String:
	var detail : String = (str(out[0]).strip_edges() if !out.is_empty() else "exit code %d" % code).replace("\r", " ").replace("\n", " ").replace("\"", "'")
	return "%s failed: %s" % [tool_name, detail.right(240)]


func _make_job_dir(prefix : String) -> String:
	var p : String = ProjectSettings.globalize_path("user://gozen_audio/cache/%s_%d" % [prefix, Time.get_ticks_msec()])
	DirAccess.make_dir_recursive_absolute(p)
	return p


static func _parse_whisper_json(path : String) -> Array[Dictionary]:
	var result : Array[Dictionary] = []
	if !FileAccess.file_exists(path):
		return result
	var parsed : Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if !(parsed is Dictionary) || !((parsed as Dictionary).get("transcription", null) is Array):
		return result
	for item : Variant in (parsed as Dictionary)["transcription"] as Array:
		if !(item is Dictionary):
			continue
		var e : Dictionary = item as Dictionary
		var txt : String = str(e.get("text", "")).strip_edges()
		if txt.is_empty():
			continue
		var off_v : Variant = e.get("offsets", {})
		var off : Dictionary = off_v as Dictionary if off_v is Dictionary else {}
		result.append({ "start_ms": int(off.get("from", 0)), "end_ms": int(off.get("to", 0)), "text": txt })
	return result


static func _parse_srt_file(path : String) -> Array[Dictionary]:
	var result : Array[Dictionary] = []
	if !FileAccess.file_exists(path):
		return result
	for block : String in FileAccess.get_file_as_string(path).replace("\r\n", "\n").split("\n\n", false):
		var lines : PackedStringArray = block.strip_edges().split("\n")
		if lines.size() < 3:
			continue
		var times : PackedStringArray = lines[1].split("-->")
		if times.size() != 2:
			continue
		result.append({ "start_ms": _srt_time_to_ms(times[0].strip_edges()), "end_ms": _srt_time_to_ms(times[1].strip_edges()), "text": " ".join(lines.slice(2)).strip_edges() })
	return result


static func _srt_time_to_ms(ts : String) -> int:
	var parts : PackedStringArray = ts.replace(".", ",").split(",")
	var hms : PackedStringArray = parts[0].split(":")
	if hms.size() != 3:
		return 0
	return ((int(hms[0]) * 3600) + (int(hms[1]) * 60) + int(hms[2])) * 1000 + (int(parts[1]) if parts.size() > 1 else 0)


static func _ms_to_srt_time(total_ms : int) -> String:
	var c : int = maxi(0, total_ms)
	var s : int = c / 1000
	return "%02d:%02d:%02d,%03d" % [s / 3600, (s / 60) % 60, s % 60, c % 1000]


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
