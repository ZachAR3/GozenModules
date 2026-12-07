extends Node


const WORKER_SCRIPT_PATH : String = "user://gozen_key/worker.py"
const JOBS_CACHE_DIR : String = "user://gozen_key/jobs"

signal job_started(label : String)
signal job_progress(percent : float, message : String)
signal job_finished(job_type : String, success : bool, payload : Dictionary)

var _thread : Thread = null
var _poll_timer : Timer = null
var _is_running : bool = false
var _active_pid : int = -1
var _progress_file : String = ""
var _cancel_requested : bool = false


func _ready() -> void:
	_poll_timer = Timer.new()
	_poll_timer.wait_time = 0.25
	_poll_timer.timeout.connect(_on_poll_progress)
	add_child(_poll_timer)


func _exit_tree() -> void:
	cancel_job()
	if _thread != null && _thread.is_started():
		_thread.wait_to_finish()
		_thread = null


func is_busy() -> bool:
	return _is_running


func cancel_job() -> void:
	if !_is_running:
		return
	_cancel_requested = true
	if _active_pid > 0:
		OS.kill(_active_pid)
		_active_pid = -1


func run_preview_frame(tools : Node, video_path : String, source_frame : int, hint_png_path : String, hint_quality : float, despill_strength : float, low_vram : bool, source_fps : float = 0.0) -> void:
	if _is_running:
		NotificationManager.warning("GoZen Key: A job is already running.")
		return
	var work_dir : String = _make_job_dir("preview")
	var args : PackedStringArray = _base_worker_args(tools, video_path, work_dir, work_dir, hint_quality, despill_strength, low_vram, source_fps)
	args.append_array(PackedStringArray(["--preview_frame", str(source_frame)]))
	if !hint_png_path.is_empty() && FileAccess.file_exists(hint_png_path):
		args.append_array(PackedStringArray(["--preview_hint", hint_png_path]))
	_start_job("Previewing frame %d..." % source_frame, "preview", tools.get_python_path(), args, {
		"work_dir": work_dir, "source_frame": source_frame, "video_path": video_path,
	})


func run_key_clip(tools : Node, src : Dictionary, output_dir : String, sparse_hints : Dictionary, hint_quality : float, despill_strength : float, outputs : PackedStringArray, low_vram : bool, apply_mode : int) -> void:
	if _is_running:
		NotificationManager.warning("GoZen Key: A job is already running.")
		return
	var work_dir : String = _make_job_dir("key")
	DirAccess.make_dir_recursive_absolute(output_dir)

	var hints_json : String = work_dir.path_join("hints.json")
	var hf : FileAccess = FileAccess.open(hints_json, FileAccess.WRITE)
	if hf != null:
		hf.store_string(JSON.stringify(sparse_hints))
		hf.close()

	var result_json : String = work_dir.path_join("result.json")
	var args : PackedStringArray = _base_worker_args(tools, str(src["path"]), output_dir, work_dir, hint_quality, despill_strength, low_vram, float(src.get("source_fps", 0.0)))
	args.append_array(PackedStringArray([
		"--work_dir", work_dir, "--result_json", result_json, "--sparse_hints_json", hints_json,
		"--outputs", ",".join(outputs), "--start_frame", str(int(src.get("start_frame", 0))),
		"--num_frames", str(int(src.get("num_frames", -1))),
		"--clip_stem", str(src.get("output_stem", "keyed")),
	]))
	if tools.use_bidirectional_hints():
		args.append("--bidirectional_hints")
	_start_job("Keying clip with CorridorKey 2.0...", "key", tools.get_python_path(), args, {
		"result_json": result_json, "src": src, "apply_mode": apply_mode,
	})


static func import_or_reload_media(paths : Array[String]) -> Array[FileData]:
	var result : Array[FileData] = []
	var to_add : Array[String] = []
	var by_path : Dictionary = {}
	for f : FileData in FileLogic.files.values():
		by_path[f.path] = f
	for p : String in paths:
		if p.is_empty() || !FileAccess.file_exists(p):
			continue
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


static func apply_keyed_outputs(output_map : Dictionary, apply_mode : int, src : Dictionary) -> String:
	var all_paths : Array[String] = []
	var primary_path : String = ""
	for key : String in ["cutout", "checker", "alpha", "fg"]:
		var p : String = str(output_map.get(key, ""))
		if !p.is_empty() && FileAccess.file_exists(p):
			all_paths.append(p)
			if primary_path.is_empty():
				primary_path = p
	if all_paths.is_empty():
		return "No output files were produced."

	var imported : Array[FileData] = import_or_reload_media(all_paths)
	if imported.is_empty() || apply_mode == 2:
		return "Imported %d output file(s) into Media Pool." % imported.size()

	var primary : FileData = imported[0]
	for f : FileData in imported:
		if f.path == primary_path:
			primary = f
			break

	var clip_id : int = int(src.get("clip_id", -1))
	var clip_start : int = int(src.get("clip_start_frame", 0))
	var clip_track : int = int(src.get("clip_track", 1))
	var has_clip : bool = clip_id != -1 && ClipLogic.has(clip_id)

	if apply_mode == 1 && has_clip:
		var clip : ClipData = ClipLogic.get_data(clip_id)
		clip.file = primary.id
		if bool(src.get("trimmed", false)):
			var in_off : int = int(src.get("in_offset_tl", 0))
			if in_off > 0:
				TrackLogic.remove_clip_from_track(clip.track, clip)
				clip.start += in_off
				clip.duration = maxi(1, clip.duration - in_off)
				TrackLogic.add_clip_to_track(clip.track, clip)
				clip.begin = 0
			else:
				clip.begin = -in_off
			if primary.duration > 0:
				clip.duration = clampi(clip.duration, 1, maxi(1, primary.duration - clip.begin))
		Project.unsaved_changes = true
		Project.update_timeline_end.call_deferred()
		ClipLogic.updated.emit()
		return "Replaced clip with '%s'." % primary.nickname

	if has_clip:
		clip_track = ClipLogic.get_data(clip_id).track
	var dur : int = primary.duration if primary.duration > 0 else maxi(1, int(src.get("num_frames", 60)))
	var target_track : int = _find_free_track_above(clip_start, dur, clip_track, has_clip)
	var req := RequestClipAdd.new()
	req.file = primary
	req.type = primary.type
	req.track = target_track
	req.frame = clip_start
	ClipLogic.add([req])
	return "Added '%s' on Track %d." % [primary.nickname, target_track]


static func _find_free_track_above(start_f : int, dur : int, preferred_below : int, has_clip : bool) -> int:
	var count : int = TrackLogic.tracks.size() if TrackLogic.tracks != null else 0
	var end_f : int = start_f + dur
	var upper : int = clampi(preferred_below, 0, count)
	for t : int in range(upper - 1, -1, -1):
		if _is_track_free(t, start_f, end_f):
			return t
	if has_clip:
		TrackLogic.add_track(upper)
		return upper
	for t : int in range(count):
		if _is_track_free(t, start_f, end_f):
			return t
	return count


static func _is_track_free(track_idx : int, start_f : int, end_f : int) -> bool:
	if track_idx < 0 || track_idx >= TrackLogic.tracks.size():
		return false
	for c : ClipData in ClipLogic.clips.values():
		if c != null && c.track == track_idx && c.start < end_f && (c.start + c.duration) > start_f:
			return false
	return true


func _base_worker_args(tools : Node, video_path : String, output_dir : String, work_dir : String, hint_quality : float, despill : float, low_vram : bool, source_fps : float = 0.0) -> PackedStringArray:
	_progress_file = work_dir.path_join("progress.txt")
	var args := PackedStringArray([
		_ensure_worker_script(), "--repo", tools.get_repo_dir(), "--input", video_path,
		"--output_dir", output_dir, "--progress_file", _progress_file, "--ffmpeg_bin", tools.get_ffmpeg_path(),
		"--hint_quality", str(snappedf(hint_quality, 0.01)), "--despill", str(snappedf(despill, 0.01)),
		"--gpu_backend", tools.get_gpu_backend(),
	])
	if source_fps > 0.0:
		args.append_array(PackedStringArray(["--source_fps", "%.6f" % source_fps]))
	var gfx : String = tools.get_rocm_gfx_override()
	if !gfx.is_empty():
		args.append_array(PackedStringArray(["--rocm_gfx_override", gfx]))
	if low_vram:
		args.append("--low_vram")
	return args


func _make_job_dir(prefix : String) -> String:
	var dir : String = ProjectSettings.globalize_path(JOBS_CACHE_DIR).path_join("%s_%d" % [prefix, Time.get_ticks_msec()])
	DirAccess.make_dir_recursive_absolute(dir)
	return dir


func _start_job(label : String, job_type : String, python_bin : String, args : PackedStringArray, extra : Dictionary) -> void:
	if _thread != null && _thread.is_started():
		_thread.wait_to_finish()
	_is_running = true
	_cancel_requested = false
	_active_pid = -1
	job_started.emit(label)
	job_progress.emit(1.0, label)
	_poll_timer.start()

	_thread = Thread.new()
	_thread.start(func() -> void:
		var out_log : String = _progress_file.get_base_dir().path_join("stdout.log")
		var full_args := PackedStringArray(args)
		full_args.append_array(PackedStringArray(["--log_file", out_log]))
		var pid : int = OS.create_process(python_bin, full_args, false)
		var code : int = -1
		if pid > 0:
			_active_pid = pid
			while OS.is_process_running(pid):
				OS.delay_msec(150)
			code = OS.get_process_exit_code(pid)
			_active_pid = -1

		if _cancel_requested:
			_finish_job.call_deferred(job_type, false, { "error": "Job cancelled." })
			return
		if code != 0:
			var lines : PackedStringArray = FileAccess.get_file_as_string(out_log).strip_edges().split("\n", false) if FileAccess.file_exists(out_log) else PackedStringArray()
			var msg : String = ("CorridorKey error (%d): %s" % [code, lines[lines.size() - 1].left(260)]) if !lines.is_empty() else "CorridorKey exited with code %d." % code
			_finish_job.call_deferred(job_type, false, { "error": msg, "details": "\n".join(lines.slice(-40)) })
			return

		var payload : Dictionary = extra.duplicate()
		if job_type == "key":
			var res_path : String = str(extra.get("result_json", ""))
			if FileAccess.file_exists(res_path):
				var parsed : Variant = JSON.parse_string(FileAccess.get_file_as_string(res_path))
				if parsed is Dictionary:
					payload["outputs"] = (parsed as Dictionary).get("outputs", {})
		_finish_job.call_deferred(job_type, true, payload)
	)


func _finish_job(job_type : String, success : bool, payload : Dictionary) -> void:
	_poll_timer.stop()
	if _thread != null && _thread.is_started():
		_thread.wait_to_finish()
	_thread = null
	_is_running = false
	_active_pid = -1
	job_finished.emit(job_type, success, payload)


func _ensure_worker_script() -> String:
	var abs_path : String = ProjectSettings.globalize_path(WORKER_SCRIPT_PATH)
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var f : FileAccess = FileAccess.open(abs_path, FileAccess.WRITE)
	if f != null:
		f.store_string(_get_worker_python_source())
		f.close()
	return abs_path


func _get_worker_python_source() -> String:
	return """#!/usr/bin/env python3
from __future__ import annotations

import argparse, gc, json, os, subprocess, sys, tempfile
from pathlib import Path

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["TRANSFORMERS_OFFLINE"] = "1"


def patch_rmsnorm_for_rocm() -> None:
    from corridorkey import blocks
    for name in ("LayerNorm2d", "RMSNorm"):
        cls = getattr(blocks, name, None)
        if cls is not None and hasattr(cls, "forward"):
            orig = cls.forward
            cls.forward = lambda self, x, _orig=orig: _orig(self, x).to(x.dtype)


def report(pf: str | None, pct: float, msg: str) -> None:
    print(f"[{pct:5.1f}%] {msg}", flush=True)
    if pf:
        try:
            Path(pf).write_text(f"{pct:.1f}|{msg}", encoding="utf-8")
        except Exception:
            pass


def resolve_ffmpeg(ffmpeg_bin: str) -> str:
    try:
        import imageio_ffmpeg
        exe = imageio_ffmpeg.get_ffmpeg_exe()
        if exe and os.path.isfile(exe):
            return exe
    except Exception:
        pass
    return ffmpeg_bin if (ffmpeg_bin and ffmpeg_bin != "auto") else "ffmpeg"


def load_hint_native(rt, png_path: str, meta, tmp_dir: Path):
    import cv2
    img = cv2.imread(str(png_path), cv2.IMREAD_UNCHANGED)
    if img is None:
        raise FileNotFoundError(png_path)
    h, w = meta["native_hw"]
    if tuple(img.shape[:2]) != (int(h), int(w)):
        tmp_dir.mkdir(parents=True, exist_ok=True)
        resized = tmp_dir / ("native_" + Path(png_path).name)
        cv2.imwrite(str(resized), cv2.resize(img, (int(w), int(h)), interpolation=cv2.INTER_LINEAR))
        png_path = str(resized)
    return rt.load_initial_hint_frame(str(png_path), meta)


def extract_media(ffmpeg_bin: str, video_path: str, start_frame: int, num_frames: int, out_path: Path, is_video: bool, source_fps: float = 0.0) -> None:
    fps = float(source_fps)
    if fps <= 0.0:
        import cv2
        cap = cv2.VideoCapture(video_path)
        fps = float(cap.get(cv2.CAP_PROP_FPS) or 30.0)
        cap.release()
    if fps <= 0.0:
        fps = 30.0
    out_path.parent.mkdir(parents=True, exist_ok=True)
    start_t = max(0.0, float(start_frame) / fps)
    coarse = max(0.0, start_t - 2.0)
    vf = f"fps={fps:.6f}:start_time={start_t:.6f}:round=down,setpts=PTS-STARTPTS"
    cmd = [ffmpeg_bin, "-y", "-v", "error"]
    if coarse > 0.0:
        cmd += ["-noaccurate_seek", "-ss", f"{coarse:.6f}"]
    cmd += ["-copyts", "-start_at_zero", "-i", video_path, "-vf", vf]
    if num_frames > 0:
        cmd += ["-frames:v", str(num_frames)]
    if is_video:
        cmd += ["-an", "-c:v", "libx264", "-crf", "10", "-preset", "ultrafast", "-pix_fmt", "yuv444p"]
    cmd.append(str(out_path))
    subprocess.run(cmd, check=True)
    if not out_path.is_file():
        raise RuntimeError(f"Could not extract frame(s) from {video_path}")


def run_sparse_hann_stage1(rt, model, source, meta, *, chunk, stride, baton_path, sparse_hints, user_hq, rvm_path, found_paths, carry_hint, carry_hq, bidirectional, on_baton, progress_file):
    import numpy as np, torch, torch.nn.functional as F
    device = next(model.stage1.parameters()).device
    T_all, (H, W) = int(meta["num_frames"]), meta["shape_hw"]
    starts, overlap = rt.window_starts(T_all, chunk, stride), max(0, chunk - stride)
    baton_fp16 = np.memmap(baton_path, dtype=np.float16, mode="w+", shape=(T_all, model.stage1.d_16, H // 16, W // 16)) if on_baton is None else None
    rvm_map = np.memmap(rvm_path, dtype=np.float16, mode="r", shape=(T_all, model.foundations.rvm.embed_dim, H // 64, W // 64)) if rvm_path else None
    moge_map = np.memmap(found_paths["moge"], dtype=np.float32, mode="r", shape=tuple(found_paths["moge_shape"])) if found_paths else None
    cradio_map = np.memmap(found_paths["cradio"], dtype=np.float32, mode="r", shape=tuple(found_paths["cradio_shape"])) if (found_paths and model.stage1.cradio_dim > 0) else None
    # Carried predictions are kept at the model's low aux resolution and upsampled only when used as hints.
    live_acc, live_w, carry_cache, back_hints, stage2_cache = {}, {}, {}, {}, {}
    first_hint = min(sparse_hints) if (bidirectional and carry_hint and sparse_hints) else 0
    back_starts = sorted((s for s in starts if s < first_hint), reverse=True)
    total_windows = len(back_starts) + len(starts)
    reader = rt.SequentialVideoWindowReader(str(source), meta)

    def stage1_window(n, t0, t1, model_chunk, display_chunk, carried):
        Tc = t1 - t0
        report(progress_file, 25.0 + (float(n) / max(1, total_windows)) * 60.0, f"Keying window {n + 1}/{total_windows} (frames {t0}-{t1 - 1})...")
        # With bidirectional hints, a window containing any painted hint ignores carried predictions
        # so high-trust carried drift can never overpower a corrective hint.
        skip_carry = bidirectional and any(t in sparse_hints for t in range(t0, t1))
        hint_cpu = torch.zeros(1, Tc, 1, H, W, dtype=torch.bfloat16)
        hq_cpu = torch.zeros(1, Tc, dtype=torch.bfloat16)
        has_hint = False
        for j, t_abs in enumerate(range(t0, t1)):
            if t_abs in carried and not skip_carry:
                hint_cpu[0, j] = F.interpolate(carried[t_abs][None], size=(H, W), mode="bilinear", align_corners=False)[0].clamp(0.0, 1.0)
                hq_cpu[0, j], has_hint = float(carry_hq), True
            if t_abs in sparse_hints:
                hint_cpu[0, j], hq_cpu[0, j], has_hint = sparse_hints[t_abs].to(dtype=hint_cpu.dtype), float(user_hq), True
        if not has_hint:
            hq_cpu.fill_(-1.0)

        rgb_c = model_chunk.unsqueeze(0).to(device, non_blocking=True)
        hint_c = hint_cpu.to(device, non_blocking=True)
        hq_c = hq_cpu.to(device, non_blocking=True)
        del hint_cpu, hq_cpu
        if found_paths is None:
            rgb_found = display_chunk.unsqueeze(0).to(device, non_blocking=True)
            rgb_r, rgb_m = rt._build_foundation_inputs(rgb_found)
            with torch.autocast("cuda", dtype=torch.bfloat16):
                ff = model.foundations(rgb_cradio=rgb_r.reshape(Tc, 3, *rgb_r.shape[-2:]), rgb_moge=rgb_m.reshape(Tc, 3, *rgb_m.shape[-2:]))
            cradio_feat = ff["cradio"].reshape(1, Tc, -1, H // 64, W // 64)
            moge_feat = ff["moge"].reshape(1, Tc, -1, H // 64, W // 64)
            del ff, rgb_found, rgb_r, rgb_m
        else:
            moge_feat = torch.from_numpy(np.asarray(moge_map[t0:t1]).copy()).unsqueeze(0).to(device, non_blocking=True).float()
            cradio_feat = torch.from_numpy(np.asarray(cradio_map[t0:t1]).copy()).unsqueeze(0).to(device, non_blocking=True).float()
        rvm_feat = torch.from_numpy(np.asarray(rvm_map[t0:t1]).copy()).unsqueeze(0).to(device, non_blocking=True).float() if rvm_map is not None else None

        with torch.no_grad(), torch.autocast("cuda", dtype=torch.bfloat16):
            s1 = model.stage1(rgb_c, hint_c, moge_feat, cradio_feat=cradio_feat, rvm_feat=rvm_feat, t_stride=1.0, hint_quality=hq_c)
        baton_gpu = s1["baton"][0].float()
        aux_cpu = s1["aux"][0, :, 0:1].float().cpu() if carry_hint else None
        del s1, rgb_c, hint_c, hq_c, cradio_feat, moge_feat, rvm_feat
        return baton_gpu, aux_cpu

    def flush_before(t_limit: int):
        ready = []
        for k in sorted(k for k in live_acc if k < t_limit):
            frame = (live_acc.pop(k) / max(live_w.pop(k), 1e-6)).astype(np.float16)
            if on_baton is None:
                baton_fp16[k] = frame
            else:
                ready.append((k, frame, stage2_cache.pop(k)))
        if ready:
            on_baton(ready)

    try:
        # Backward pass: walk windows from the first painted hint down to frame 0, carrying predictions
        # backwards so frames before the first hint start hinted instead of blind.
        for n, t0 in enumerate(back_starts):
            t1 = min(t0 + chunk, T_all)
            back_reader = rt.SequentialVideoWindowReader(str(source), {**meta, "start_frame": int(meta["start_frame"]) + t0})
            try:
                model_chunk, display_chunk, _ = back_reader.window(0, t1 - t0)
            finally:
                back_reader.close()
            baton_gpu, aux_cpu = stage1_window(n, t0, t1, model_chunk, display_chunk, back_hints)
            for j, t_abs in enumerate(range(t0, min(t1, first_hint))):
                back_hints[t_abs] = aux_cpu[j].clone()
            del baton_gpu, aux_cpu, model_chunk, display_chunk

        for i, t0 in enumerate(starts):
            t1 = min(t0 + chunk, T_all)
            Tc = t1 - t0
            model_chunk, display_chunk, _ = reader.window(t0, t1)
            if on_baton is not None:
                for j, t_abs in enumerate(range(t0, t1)):
                    stage2_cache[t_abs] = model_chunk[j]
            # Before the first hint, the backward-propagated predictions take priority over forward carry.
            baton_gpu, aux_cpu = stage1_window(len(back_starts) + i, t0, t1, model_chunk, display_chunk, {**carry_cache, **back_hints})
            next_start = starts[i + 1] if i + 1 < len(starts) else T_all
            if carry_hint:
                for j, t_abs in enumerate(range(t0, t1)):
                    carry_cache[t_abs] = aux_cpu[j].clone()
                for cache in (carry_cache, back_hints):
                    for old_t in [k for k in cache if k < next_start]:
                        del cache[old_t]

            w = rt.taper_weights(Tc, overlap, is_first=(i == 0), is_last=(i == len(starts) - 1), device="cpu", dtype=torch.float32)
            weighted, w_np = (baton_gpu * w.to(device).view(Tc, 1, 1, 1)).to("cpu").numpy(), w.numpy()
            for j, t_abs in enumerate(range(t0, t1)):
                live_acc[t_abs] = weighted[j].copy() if t_abs not in live_acc else (live_acc[t_abs] + weighted[j])
                live_w[t_abs] = float(w_np[j]) + live_w.get(t_abs, 0.0)
            del baton_gpu, aux_cpu, weighted, w, w_np, model_chunk, display_chunk
            flush_before(next_start)

        torch.cuda.synchronize()
        flush_before(T_all + 1)
    finally:
        reader.close()
    if baton_fp16 is not None:
        baton_fp16.flush()
    del baton_fp16, live_acc, live_w, carry_cache, back_hints, rvm_map, cradio_map, moge_map
    torch.cuda.empty_cache()


def run_preview(args, rt) -> None:
    import cv2, numpy as np, torch
    out_dir, frame_dir = Path(args.output_dir), Path(args.output_dir) / "frame_in"
    report(args.progress_file, 10.0, f"Extracting frame {args.preview_frame}...")
    extract_media(args.ffmpeg_bin, args.input, args.preview_frame, 1, frame_dir / "frame_0000.png", False, args.source_fps)

    report(args.progress_file, 25.0, "Loading CorridorKey 2.0 model...")
    model = rt.load_model(rt.RuntimePaths.from_package(args.repo, None), device="cpu")
    meta = rt.probe_frame_dir_meta(str(frame_dir), num_frames=1, shape_quantum=128, fps=24.0, exr_linear=False, model_scale=1.0)
    (H, W), (H_out, W_out) = meta["shape_hw"], meta["output_hw"]
    meta["cutout_linear"], meta["despill_strength"] = False, float(args.despill)
    rt.configure_low_vram_inference(model, rt.InferenceConfig(hann_chunk=1, hann_stride=1, auto_vram=False, low_vram=True, hint_quality=float(args.hint_quality), despill_strength=float(args.despill), outputs={"alpha", "checker", "cutout"}, temp_dir=out_dir / "tmp"))

    reader = rt.SequentialFrameDirWindowReader(str(frame_dir), meta)
    try:
        model_chunk, display_chunk, _ = reader.window(0, 1)
    finally:
        reader.close()

    hint_cpu, hq_cpu = torch.zeros(1, 1, 1, H, W, dtype=torch.bfloat16), torch.full((1, 1), -1.0, dtype=torch.bfloat16)
    if args.preview_hint and os.path.isfile(args.preview_hint):
        hint_cpu[0, 0] = load_hint_native(rt, args.preview_hint, meta, out_dir / "hints_native").to(dtype=torch.bfloat16)
        hq_cpu[0, 0] = float(args.hint_quality)

    report(args.progress_file, 45.0, "Running foundation encoders on preview frame...")
    model.foundations.cuda()
    torch.cuda.empty_cache()
    rgb_found = display_chunk.unsqueeze(0).cuda()
    rgb_r, rgb_m = rt._build_foundation_inputs(rgb_found)
    with torch.inference_mode(), torch.autocast("cuda", dtype=torch.bfloat16):
        ff = model.foundations(rgb_cradio=rgb_r.reshape(1, 3, *rgb_r.shape[-2:]), rgb_moge=rgb_m.reshape(1, 3, *rgb_m.shape[-2:]))
        cradio_cpu = ff["cradio"].reshape(1, 1, -1, H // 64, W // 64).float().cpu()
        moge_cpu = ff["moge"].reshape(1, 1, -1, H // 64, W // 64).float().cpu()
        rvm_cpu = None
        if model.foundations.rvm is not None:
            rgb_rvm = torch.nn.functional.interpolate(rgb_found.reshape(1, 3, H, W).float(), size=(H // 4, W // 4), mode="bilinear", align_corners=False).reshape(1, 1, 3, H // 4, W // 4).clamp(0.0, 1.0)
            feats, _ = model.foundations.rvm(rgb_rvm, state=None)
            rvm_cpu = ((feats.float() - model.foundations.rvm_mean.view(1, 1, -1, 1, 1).cuda()) / model.foundations.rvm_std.view(1, 1, -1, 1, 1).cuda().clamp(min=1e-6)).cpu()
    del rgb_found, rgb_r, rgb_m, ff
    model.foundations.cpu()
    torch.cuda.empty_cache()

    report(args.progress_file, 65.0, "Running Stage 1 matte prediction...")
    model.stage1.cuda()
    with torch.inference_mode(), torch.autocast("cuda", dtype=torch.bfloat16):
        baton_cpu = model.stage1(model_chunk.unsqueeze(0).cuda(), hint_cpu.cuda(), moge_cpu.cuda(), cradio_feat=cradio_cpu.cuda(), rvm_feat=rvm_cpu.cuda() if rvm_cpu is not None else None, t_stride=1.0, hint_quality=hq_cpu.cuda())["baton"].float().cpu()
    del cradio_cpu, moge_cpu, rvm_cpu
    model.stage1.cpu()
    torch.cuda.empty_cache()

    report(args.progress_file, 80.0, "Running Stage 2 refinement...")
    model.stage2.cuda().eval()
    with torch.inference_mode(), torch.autocast("cuda", dtype=torch.bfloat16):
        logits = model.stage2(model_chunk.unsqueeze(0).cuda(), baton_cpu.cuda())
        logits = logits[0] if isinstance(logits, tuple) else logits
    rendered = rt._render_predictions_torch(meta, {"alpha", "checker", "cutout"}, torch.from_numpy(rt.make_checker(H_out, W_out)), logits[0])
    for name in ("alpha", "checker", "cutout"):
        cv2.imwrite(str(out_dir / f"preview_{name}.png"), (rendered[name][0] >> 8).astype(np.uint8))
    del logits, baton_cpu, rendered
    model.stage2.cpu()
    torch.cuda.empty_cache()
    report(args.progress_file, 100.0, "Preview ready.")


def run_full_key(args, rt) -> None:
    import numpy as np, torch
    out_dir, work_dir = Path(args.output_dir), Path(args.work_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    work_dir.mkdir(parents=True, exist_ok=True)

    # Always conform the clip slice to constant frame rate matching GoZen's timeline fps
    # so VFR recordings keep every hint frame and output frame locked in sync.
    report(args.progress_file, 5.0, "Preparing constant-framerate clip...")
    sliced = work_dir / "clip_slice.mp4"
    extract_media(args.ffmpeg_bin, args.input, max(0, args.start_frame), args.num_frames, sliced, True, args.source_fps)
    input_path = str(sliced)

    report(args.progress_file, 12.0, "Loading CorridorKey 2.0 model...")
    model = rt.load_model(rt.RuntimePaths.from_package(args.repo, None), device="cpu")
    outputs = {p.strip().lower() for p in args.outputs.split(",") if p.strip()} or {"cutout"}
    meta = rt.probe_video_meta(input_path, num_frames=-1, shape_quantum=128, native_resolution=True, start_mode="begin", seed=0, model_scale=1.0, linear_brightness=1.0, linear_contrast=1.0, linear_contrast_pivot=0.18)
    T_all, (H, W), (H_out, W_out), fps = int(meta["num_frames"]), meta["shape_hw"], meta["output_hw"], float(meta["native_fps"])
    meta["cutout_linear"], meta["despill_strength"] = False, float(args.despill)

    cfg = rt.InferenceConfig(hann_chunk=16, hann_stride=8, auto_vram=True, low_vram=args.low_vram, carry_hint=True, hint_quality=float(args.hint_quality), carry_hint_quality=0.95, despill_strength=float(args.despill), outputs=outputs, temp_dir=work_dir / "tmp")
    cfg.temp_dir.mkdir(parents=True, exist_ok=True)
    rt.apply_auto_vram(cfg, (H, W), T_all)
    if args.low_vram:
        cfg.low_vram, cfg.hann_chunk = True, min(cfg.hann_chunk, 24)
        cfg.hann_stride = max(1, cfg.hann_chunk // 2)

    free_gb, mp = torch.cuda.mem_get_info()[0] / (1024 ** 3), (H * W) / 1e6
    if cfg.low_vram and free_gb >= 3.5:
        cfg.low_vram_foundation_chunk, cfg.low_vram_enc_frame_chunk = (12, 8) if mp <= 1.2 else (6, 4)
        cfg.low_vram_swin_window_batch, cfg.low_vram_mlp_chunk_tokens = (64 if mp <= 1.2 else 32), 131072
    stage2_batch = 4 if (mp <= 1.2 and free_gb >= 3.5) else (2 if (mp <= 2.5 and free_gb >= 4.0) else 1)

    sparse_hints = {}
    if args.sparse_hints_json and os.path.isfile(args.sparse_hints_json):
        for k_str, png_path in json.loads(Path(args.sparse_hints_json).read_text(encoding="utf-8")).items():
            f_idx = int(k_str)
            if 0 <= f_idx < T_all and os.path.isfile(png_path):
                sparse_hints[f_idx] = load_hint_native(rt, png_path, meta, work_dir / "hints_native")

    writer_cfg = rt.WriterConfig(ffmpeg_bin=args.ffmpeg_bin, codec="libx264", crf=12, preset="fast", pix_fmt="yuv444p10le", threads=4)
    checker_t = torch.from_numpy(rt.make_checker(H_out, W_out))
    writers, output_paths = {}, {}
    try:
        for name in sorted(outputs):
            dest = str(out_dir / f"{args.clip_stem}_{name}{'.mov' if name == 'cutout' else '.mp4'}")
            output_paths[name] = dest
            writers[name] = rt.ThreadedVideoWriter(dest, fps, (W_out, H_out), writer_cfg, channels=(4 if name == "cutout" else 3), color_trc="iec61966-2-1")

        rt._phase1_setup(model, stage1_on_gpu=not cfg.low_vram)
        if cfg.low_vram:
            rt.configure_low_vram_inference(model, cfg)

        rvm_path, baton_path = cfg.temp_dir / "rvm_feat.f16", cfg.temp_dir / "baton.f16"
        rvm_feat_path = None
        if model.foundations.rvm is not None:
            report(args.progress_file, 18.0, "Running temporal motion prepass...")
            rt.precompute_rvm_to_memmap(model, input_path, meta, rvm_path, chunk=max(1, min(int(cfg.hann_chunk), 8)), reader_kind="video")
            rvm_feat_path = rvm_path

        foundation_paths = None
        if cfg.low_vram:
            report(args.progress_file, 22.0, "Precomputing foundation features (GPU)...")
            foundation_paths = rt.precompute_foundations_to_memmap(model, input_path, meta, cfg.temp_dir / "foundation", chunk=int(cfg.low_vram_foundation_chunk), reader_kind="video")
            model.foundations.cpu()
            model.stage2.cpu()
            # Stage 1 already runs under bf16 autocast, so bf16 weights save ~0.9 GB for 4 GB cards
            model.stage1.to("cuda", dtype=torch.bfloat16)
        else:
            model.stage2.cuda().eval()
        torch.cuda.empty_cache()

        def write_batches(items):
            device = next(model.stage2.parameters()).device
            for offset in range(0, len(items), stage2_batch):
                sub = items[offset:offset + stage2_batch]
                rgb_t = torch.stack([x[2] for x in sub], dim=0).unsqueeze(0).to(device, non_blocking=True)
                baton_t = torch.from_numpy(np.stack([x[1] for x in sub], axis=0)).unsqueeze(0).to(device, non_blocking=True).float()
                with torch.inference_mode(), torch.autocast("cuda", dtype=torch.bfloat16):
                    logits = model.stage2(rgb_t, baton_t)
                    logits = logits[0] if isinstance(logits, tuple) else logits
                for name, frames in rt._render_predictions_torch(meta, outputs, checker_t, logits[0]).items():
                    writers[name].write_many(frames)
                del logits, baton_t, rgb_t

        run_sparse_hann_stage1(rt, model, input_path, meta, chunk=cfg.hann_chunk, stride=cfg.hann_stride, baton_path=baton_path, sparse_hints=sparse_hints, user_hq=cfg.hint_quality, rvm_path=rvm_feat_path, found_paths=foundation_paths, carry_hint=cfg.carry_hint, carry_hq=cfg.carry_hint_quality, bidirectional=args.bidirectional_hints, on_baton=None if cfg.low_vram else write_batches, progress_file=args.progress_file)

        if cfg.low_vram:
            report(args.progress_file, 86.0, "Rendering final frames (Stage 2)...")
            gc.collect()
            rt._phase2_setup(model)
            baton = np.memmap(baton_path, dtype=np.float16, mode="r", shape=(T_all, model.stage1.d_16, H // 16, W // 16))
            reader, read_chunk = rt.SequentialVideoWindowReader(input_path, meta), max(stage2_batch * 4, 16)
            try:
                for t0 in range(0, T_all, read_chunk):
                    t1 = min(T_all, t0 + read_chunk)
                    report(args.progress_file, 86.0 + (float(t0) / max(1, T_all)) * 12.0, f"Rendering frames {t0 + 1}-{t1}/{T_all}...")
                    mc, _, _ = reader.window(t0, t1)
                    write_batches([(t, np.asarray(baton[t]).copy(), mc[t - t0]) for t in range(t0, t1)])
            finally:
                reader.close()
                del baton
    finally:
        for w in writers.values():
            w.release()
        for f in (cfg.temp_dir / "rvm_feat.f16", cfg.temp_dir / "baton.f16", cfg.temp_dir / "foundation_cradio.f32", cfg.temp_dir / "foundation_moge.f32", work_dir / "clip_slice.mp4"):
            rt.safe_remove(f)
        torch.cuda.empty_cache()

    if args.result_json:
        Path(args.result_json).write_text(json.dumps({"outputs": output_paths, "num_frames": T_all}), encoding="utf-8")
    report(args.progress_file, 100.0, "Done!")


def main() -> None:
    ap = argparse.ArgumentParser()
    for flag, kw in [
        ("--repo", {"required": True}), ("--input", {"required": True}), ("--output_dir", {"required": True}),
        ("--work_dir", {"default": str(Path(tempfile.gettempdir()) / "gozen_key")}),
        ("--progress_file", {}), ("--result_json", {}), ("--log_file", {}), ("--ffmpeg_bin", {"default": "ffmpeg"}),
        ("--sparse_hints_json", {}), ("--preview_frame", {"type": int, "default": -1}), ("--preview_hint", {}),
        ("--hint_quality", {"type": float, "default": 0.65}), ("--despill", {"type": float, "default": 0.5}),
        ("--outputs", {"default": "cutout"}), ("--low_vram", {"action": "store_true"}), ("--bidirectional_hints", {"action": "store_true"}),
        ("--start_frame", {"type": int, "default": 0}), ("--num_frames", {"type": int, "default": -1}),
        ("--source_fps", {"type": float, "default": 0.0}),
        ("--clip_stem", {"default": "keyed"}), ("--gpu_backend", {"default": "cuda"}), ("--rocm_gfx_override", {"default": ""}),
    ]:
        ap.add_argument(flag, **kw)
    args = ap.parse_args()
    if args.log_file:
        sys.stdout = sys.stderr = open(args.log_file, "w", encoding="utf-8")
    if args.gpu_backend == "cuda" and sys.platform != "win32":
        os.environ.setdefault("PYTORCH_CUDA_ALLOC_CONF", "expandable_segments:True")
    if args.rocm_gfx_override:
        os.environ["HSA_OVERRIDE_GFX_VERSION"] = args.rocm_gfx_override

    sys.path.insert(0, str(Path(args.repo).resolve()))
    import torch
    if not torch.cuda.is_available():
        raise RuntimeError("CorridorKey 2.0 requires an NVIDIA CUDA or AMD ROCm GPU.")
    if torch.version.hip:
        patch_rmsnorm_for_rocm()
    else:
        torch.set_float32_matmul_precision("high")
    args.ffmpeg_bin = resolve_ffmpeg(args.ffmpeg_bin)
    from corridorkey import runtime as rt
    run_preview(args, rt) if args.preview_frame >= 0 else run_full_key(args, rt)


if __name__ == "__main__":
    main()
"""


func _on_poll_progress() -> void:
	if !_is_running || _progress_file.is_empty() || !FileAccess.file_exists(_progress_file):
		return
	var content : String = FileAccess.get_file_as_string(_progress_file).strip_edges()
	var sep : int = content.find("|")
	if sep != -1:
		job_progress.emit(float(content.left(sep)), content.substr(sep + 1))
