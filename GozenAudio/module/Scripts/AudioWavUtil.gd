extends RefCounted


# Constants

const GOZEN_SAMPLE_RATE : int = 44100
const GOZEN_CHANNELS : int = 2
const GOZEN_BITS : int = 16
const GOZEN_FRAME_BYTES : int = 4 # 2 channels * 2 bytes (S16LE)


# Public functions

static func extract_pcm(file_path : String, stream_index : int = -1, start_sec : float = 0.0, duration_sec : float = -1.0) -> PackedByteArray:
	if file_path.is_empty() || !FileAccess.file_exists(file_path):
		return PackedByteArray()
	return Audio.get_audio_data(file_path, stream_index, start_sec, duration_sec)


static func write_wav_from_file(
		source_path : String,
		output_wav_path : String,
		target_rate : int = 44100,
		mono : bool = false,
		stream_index : int = -1,
		start_sec : float = 0.0,
		duration_sec : float = -1.0) -> Error:
	var pcm : PackedByteArray = extract_pcm(source_path, stream_index, start_sec, duration_sec)
	if pcm.is_empty():
		return ERR_CANT_OPEN

	var out_pcm : PackedByteArray = _convert_pcm(pcm, target_rate, mono)
	var channels : int = 1 if mono else 2
	return write_wav_pcm(output_wav_path, out_pcm, target_rate, channels)


static func write_wav_pcm(output_path : String, pcm_s16le : PackedByteArray, sample_rate : int, channels : int) -> Error:
	var dir_path : String = output_path.get_base_dir()
	if !dir_path.is_empty():
		DirAccess.make_dir_recursive_absolute(dir_path)

	var file : FileAccess = FileAccess.open(output_path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()

	var data_size : int = pcm_s16le.size()
	var byte_rate : int = sample_rate * channels * 2
	var block_align : int = channels * 2

	file.store_buffer("RIFF".to_ascii_buffer())
	file.store_32(36 + data_size)
	file.store_buffer("WAVE".to_ascii_buffer())

	file.store_buffer("fmt ".to_ascii_buffer())
	file.store_32(16)
	file.store_16(1) # PCM
	file.store_16(channels)
	file.store_32(sample_rate)
	file.store_32(byte_rate)
	file.store_16(block_align)
	file.store_16(16) # Bits per sample

	file.store_buffer("data".to_ascii_buffer())
	file.store_32(data_size)
	file.store_buffer(pcm_s16le)
	file.close()
	return OK


static func detect_silences(
		source_path : String,
		threshold_db : float = -35.0,
		min_silence_ms : int = 400,
		padding_ms : int = 80,
		stream_index : int = -1,
		start_sec : float = 0.0,
		duration_sec : float = -1.0) -> Array[Dictionary]:
	# Returns Array of { "start_sec": float, "end_sec": float } relative to extracted audio start
	var pcm : PackedByteArray = extract_pcm(source_path, stream_index, start_sec, duration_sec)
	if pcm.is_empty():
		return []

	var total_frames : int = pcm.size() / GOZEN_FRAME_BYTES
	if total_frames <= 0:
		return []

	var window_frames : int = maxi(1, int(GOZEN_SAMPLE_RATE * 0.02)) # 20 ms analysis windows
	var threshold_linear : float = db_to_linear(threshold_db)
	var min_silence_sec : float = float(min_silence_ms) / 1000.0
	var pad_sec : float = float(padding_ms) / 1000.0

	var silences : Array[Dictionary] = []
	var in_silence : bool = false
	var silence_start_sec : float = 0.0

	var frame_idx : int = 0
	while frame_idx < total_frames:
		var end_idx : int = mini(total_frames, frame_idx + window_frames)
		var count : int = end_idx - frame_idx
		var sum_sq : float = 0.0

		var i : int = frame_idx
		while i < end_idx:
			var byte_off : int = i * GOZEN_FRAME_BYTES
			var left : float = float(pcm.decode_s16(byte_off)) / 32768.0
			var right : float = float(pcm.decode_s16(byte_off + 2)) / 32768.0
			var mono_sample : float = (left + right) * 0.5
			sum_sq += mono_sample * mono_sample
			i += 1

		var rms : float = sqrt(sum_sq / float(count))
		var cur_sec : float = float(frame_idx) / float(GOZEN_SAMPLE_RATE)

		if rms < threshold_linear:
			if !in_silence:
				in_silence = true
				silence_start_sec = cur_sec
		else:
			if in_silence:
				in_silence = false
				var trimmed_start : float = silence_start_sec + pad_sec
				var trimmed_end : float = cur_sec - pad_sec
				if trimmed_end - trimmed_start >= min_silence_sec:
					silences.append({ "start_sec": trimmed_start, "end_sec": trimmed_end })

		frame_idx = end_idx

	if in_silence:
		var total_sec : float = float(total_frames) / float(GOZEN_SAMPLE_RATE)
		var trimmed_start : float = silence_start_sec + pad_sec
		var trimmed_end : float = total_sec - pad_sec
		if trimmed_end - trimmed_start >= min_silence_sec:
			silences.append({ "start_sec": trimmed_start, "end_sec": trimmed_end })

	return silences


# Internal functions

static func _convert_pcm(src_pcm : PackedByteArray, target_rate : int, mono : bool) -> PackedByteArray:
	var src_frames : int = src_pcm.size() / GOZEN_FRAME_BYTES
	if src_frames <= 0:
		return PackedByteArray()

	if target_rate == GOZEN_SAMPLE_RATE && !mono:
		return src_pcm

	var dst_frames : int = maxi(1, int(round(float(src_frames) * float(target_rate) / float(GOZEN_SAMPLE_RATE))))
	var out_channels : int = 1 if mono else 2
	var out_pcm := PackedByteArray()
	out_pcm.resize(dst_frames * out_channels * 2)

	var ratio : float = float(GOZEN_SAMPLE_RATE) / float(target_rate)
	var max_src : int = src_frames - 1

	if mono:
		for dst_i : int in dst_frames:
			var src_pos : float = float(dst_i) * ratio
			var i0 : int = mini(int(src_pos), max_src)
			var i1 : int = mini(i0 + 1, max_src)
			var frac : float = src_pos - float(i0)

			var b0 : int = i0 * GOZEN_FRAME_BYTES
			var b1 : int = i1 * GOZEN_FRAME_BYTES
			var s0 : float = (float(src_pcm.decode_s16(b0)) + float(src_pcm.decode_s16(b0 + 2))) * 0.5
			var s1 : float = (float(src_pcm.decode_s16(b1)) + float(src_pcm.decode_s16(b1 + 2))) * 0.5
			var sample : int = clampi(int(round(lerpf(s0, s1, frac))), -32768, 32767)
			out_pcm.encode_s16(dst_i * 2, sample)
	else:
		for dst_i : int in dst_frames:
			var src_pos : float = float(dst_i) * ratio
			var i0 : int = mini(int(src_pos), max_src)
			var i1 : int = mini(i0 + 1, max_src)
			var frac : float = src_pos - float(i0)

			var b0 : int = i0 * GOZEN_FRAME_BYTES
			var b1 : int = i1 * GOZEN_FRAME_BYTES
			var l0 : float = float(src_pcm.decode_s16(b0))
			var l1 : float = float(src_pcm.decode_s16(b1))
			var r0 : float = float(src_pcm.decode_s16(b0 + 2))
			var r1 : float = float(src_pcm.decode_s16(b1 + 2))

			var out_off : int = dst_i * 4
			out_pcm.encode_s16(out_off, clampi(int(round(lerpf(l0, l1, frac))), -32768, 32767))
			out_pcm.encode_s16(out_off + 2, clampi(int(round(lerpf(r0, r1, frac))), -32768, 32767))

	return out_pcm
