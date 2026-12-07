extends RefCounted


const GOZEN_SAMPLE_RATE : int = 44100
const GOZEN_FRAME_BYTES : int = 4


static func extract_pcm(file_path : String, stream_index : int = -1, start_sec : float = 0.0, duration_sec : float = -1.0) -> PackedByteArray:
	if file_path.is_empty() || !FileAccess.file_exists(file_path): return PackedByteArray()
	return Audio.get_audio_data(file_path, stream_index, start_sec, duration_sec)


static func write_wav_from_file(
		source_path : String, output_wav_path : String, target_rate : int = 44100,
		mono : bool = false, stream_index : int = -1, start_sec : float = 0.0, duration_sec : float = -1.0) -> Error:
	var pcm : PackedByteArray = extract_pcm(source_path, stream_index, start_sec, duration_sec)
	if pcm.is_empty(): return ERR_CANT_OPEN
	return write_wav_pcm(output_wav_path, _convert_pcm(pcm, target_rate, mono), target_rate, 1 if mono else 2)


static func write_wav_pcm(output_path : String, pcm : PackedByteArray, sample_rate : int, channels : int) -> Error:
	if !output_path.get_base_dir().is_empty():
		DirAccess.make_dir_recursive_absolute(output_path.get_base_dir())
	var f : FileAccess = FileAccess.open(output_path, FileAccess.WRITE)
	if f == null: return FileAccess.get_open_error()
	f.store_buffer("RIFF".to_ascii_buffer())
	f.store_32(36 + pcm.size())
	f.store_buffer("WAVEfmt ".to_ascii_buffer())
	f.store_32(16)
	f.store_16(1)
	f.store_16(channels)
	f.store_32(sample_rate)
	f.store_32(sample_rate * channels * 2)
	f.store_16(channels * 2)
	f.store_16(16)
	f.store_buffer("data".to_ascii_buffer())
	f.store_32(pcm.size())
	f.store_buffer(pcm)
	f.close()
	return OK


static func detect_silences(
		source_path : String, threshold_db : float = -35.0, min_silence_ms : int = 400,
		padding_ms : int = 80, stream_index : int = -1, start_sec : float = 0.0, duration_sec : float = -1.0) -> Array[Dictionary]:
	var pcm : PackedByteArray = extract_pcm(source_path, stream_index, start_sec, duration_sec)
	var total_frames : int = pcm.size() / GOZEN_FRAME_BYTES
	if total_frames <= 0: return []

	var win : int = maxi(1, int(GOZEN_SAMPLE_RATE * 0.02))
	var thresh : float = db_to_linear(threshold_db)
	var min_sec : float = float(min_silence_ms) / 1000.0
	var pad_sec : float = float(padding_ms) / 1000.0
	var silences : Array[Dictionary] = []
	var in_silence : bool = false
	var sil_start : float = 0.0

	var idx : int = 0
	while idx < total_frames:
		var end_i : int = mini(total_frames, idx + win)
		var sum_sq : float = 0.0
		for i : int in range(idx, end_i):
			var b : int = i * GOZEN_FRAME_BYTES
			var m : float = (float(pcm.decode_s16(b)) + float(pcm.decode_s16(b + 2))) / 65536.0
			sum_sq += m * m
		var cur_sec : float = float(idx) / float(GOZEN_SAMPLE_RATE)
		if sqrt(sum_sq / float(end_i - idx)) < thresh:
			if !in_silence:
				in_silence = true
				sil_start = cur_sec
		elif in_silence:
			in_silence = false
			if (cur_sec - pad_sec) - (sil_start + pad_sec) >= min_sec:
				silences.append({ "start_sec": sil_start + pad_sec, "end_sec": cur_sec - pad_sec })
		idx = end_i

	if in_silence:
		var end_sec : float = float(total_frames) / float(GOZEN_SAMPLE_RATE) - pad_sec
		if end_sec - (sil_start + pad_sec) >= min_sec:
			silences.append({ "start_sec": sil_start + pad_sec, "end_sec": end_sec })
	return silences


static func _convert_pcm(src_pcm : PackedByteArray, target_rate : int, mono : bool) -> PackedByteArray:
	var src_frames : int = src_pcm.size() / GOZEN_FRAME_BYTES
	if src_frames <= 0: return PackedByteArray()
	if target_rate == GOZEN_SAMPLE_RATE && !mono: return src_pcm

	var dst_frames : int = maxi(1, int(round(float(src_frames) * float(target_rate) / float(GOZEN_SAMPLE_RATE))))
	var out_pcm := PackedByteArray()
	out_pcm.resize(dst_frames * (2 if mono else 4))
	var ratio : float = float(GOZEN_SAMPLE_RATE) / float(target_rate)
	var max_src : int = src_frames - 1

	for dst_i : int in dst_frames:
		var pos : float = float(dst_i) * ratio
		var i0 : int = mini(int(pos), max_src)
		var i1 : int = mini(i0 + 1, max_src)
		var frac : float = pos - float(i0)
		var b0 : int = i0 * GOZEN_FRAME_BYTES
		var b1 : int = i1 * GOZEN_FRAME_BYTES
		var l : float = lerpf(float(src_pcm.decode_s16(b0)), float(src_pcm.decode_s16(b1)), frac)
		var r : float = lerpf(float(src_pcm.decode_s16(b0 + 2)), float(src_pcm.decode_s16(b1 + 2)), frac)
		if mono:
			out_pcm.encode_s16(dst_i * 2, clampi(int(round((l + r) * 0.5)), -32768, 32767))
		else:
			out_pcm.encode_s16(dst_i * 4, clampi(int(round(l)), -32768, 32767))
			out_pcm.encode_s16(dst_i * 4 + 2, clampi(int(round(r)), -32768, 32767))
	return out_pcm
