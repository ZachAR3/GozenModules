extends Node


# Constants

const WORKER_SCRIPT_PATH : String = "user://gozen_key/worker.py"
const JOBS_CACHE_DIR : String = "user://gozen_key/jobs"


# Signals

signal job_started(label : String)
signal job_progress(percent : float, message : String)
signal job_finished(job_type : String, success : bool, payload : Dictionary)


# Internal variables

var _thread : Thread = null
var _poll_timer : Timer = null
var _is_running : bool = false
var _active_pid : int = -1
var _progress_file : String = ""
var _cancel_requested : bool = false


# Godot functions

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


# Public API

func is_busy() -> bool:
	return _is_running


func cancel_job() -> void:
	if !_is_running:
		return
	_cancel_requested = true
	if _active_pid > 0:
		OS.kill(_active_pid)
		_active_pid = -1


func run_preview_frame(
		python_bin : String,
		repo_dir : String,
		ffmpeg_bin : String,
		video_path : String,
		source_frame : int,
		hint_png_path : String,
		hint_quality : float,
		despill_strength : float,
		low_vram : bool,
		gpu_backend : String = "cuda",
		rocm_gfx_override : String = "") -> void:
	if !_can_start(): return

	var worker_path : String = _ensure_worker_script()
	var work_dir : String = _make_job_dir("preview")
	var progress_path : String = work_dir.path_join("progress.txt")
	_progress_file = progress_path

	var args := PackedStringArray([
		worker_path,
		"--repo", repo_dir,
		"--input", video_path,
		"--output_dir", work_dir,
		"--progress_file", progress_path,
		"--ffmpeg_bin", ffmpeg_bin,
		"--preview_frame", str(source_frame),
		"--hint_quality", str(snappedf(hint_quality, 0.01)),
		"--despill", str(snappedf(despill_strength, 0.01)),
		"--gpu_backend", gpu_backend,
	])
	if !rocm_gfx_override.is_empty():
		args.append("--rocm_gfx_override")
		args.append(rocm_gfx_override)
	if !hint_png_path.is_empty() && FileAccess.file_exists(hint_png_path):
		args.append("--preview_hint")
		args.append(hint_png_path)
	if low_vram:
		args.append("--low_vram")

	_start_job("Previewing frame %d..." % source_frame, "preview", python_bin, args, {
		"work_dir": work_dir,
		"source_frame": source_frame,
		"video_path": video_path,
	})


func run_key_clip(
		python_bin : String,
		repo_dir : String,
		ffmpeg_bin : String,
		src : Dictionary,
		output_dir : String,
		sparse_hints : Dictionary,
		hint_quality : float,
		despill_strength : float,
		outputs : PackedStringArray,
		low_vram : bool,
		apply_mode : int,
		gpu_backend : String = "cuda",
		rocm_gfx_override : String = "") -> void:
	if !_can_start(): return

	var worker_path : String = _ensure_worker_script()
	var work_dir : String = _make_job_dir("key")
	var progress_path : String = work_dir.path_join("progress.txt")
	_progress_file = progress_path
	DirAccess.make_dir_recursive_absolute(output_dir)

	var hints_json_path : String = work_dir.path_join("hints.json")
	var hf : FileAccess = FileAccess.open(hints_json_path, FileAccess.WRITE)
	if hf != null:
		hf.store_string(JSON.stringify(sparse_hints))
		hf.close()

	var result_json_path : String = work_dir.path_join("result.json")
	var is_trimmed : bool = bool(src.get("trimmed", false))
	var args := PackedStringArray([
		worker_path,
		"--repo", repo_dir,
		"--input", str(src["path"]),
		"--output_dir", output_dir,
		"--work_dir", work_dir,
		"--progress_file", progress_path,
		"--result_json", result_json_path,
		"--ffmpeg_bin", ffmpeg_bin,
		"--sparse_hints_json", hints_json_path,
		"--hint_quality", str(snappedf(hint_quality, 0.01)),
		"--despill", str(snappedf(despill_strength, 0.01)),
		"--outputs", ",".join(outputs),
		"--start_frame", str(int(src.get("start_frame", 0)) if is_trimmed else 0),
		"--num_frames", str(int(src.get("num_frames", -1)) if is_trimmed else -1),
		"--clip_stem", str(src.get("output_stem", "keyed")),
		"--gpu_backend", gpu_backend,
	])
	if !rocm_gfx_override.is_empty():
		args.append("--rocm_gfx_override")
		args.append(rocm_gfx_override)
	if low_vram:
		args.append("--low_vram")

	_start_job("Keying clip with CorridorKey 2.0...", "key", python_bin, args, {
		"result_json": result_json_path,
		"src": src,
		"apply_mode": apply_mode,
	})


# Timeline integration helpers (main thread)

static func import_or_reload_media(paths : Array[String]) -> Array[FileData]:
	var result : Array[FileData] = []
	var to_add : Array[String] = []
	var existing_by_path : Dictionary = {}

	for f : FileData in FileLogic.files.values():
		existing_by_path[f.path] = f

	for p : String in paths:
		if p.is_empty() || !FileAccess.file_exists(p): continue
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


static func apply_keyed_outputs(output_map : Dictionary, apply_mode : int, src : Dictionary) -> String:
	# apply_mode: 0 = Add Cutout Above Clip, 1 = Replace Source Clip, 2 = Media Pool Only
	var all_paths : Array[String] = []
	var primary_path : String = ""

	for key : String in ["cutout", "checker", "alpha", "fg"]:
		if output_map.has(key):
			var p : String = str(output_map[key])
			if !p.is_empty() && FileAccess.file_exists(p):
				all_paths.append(p)
				if primary_path.is_empty():
					primary_path = p

	if all_paths.is_empty():
		return "No output files were produced."

	var imported : Array[FileData] = import_or_reload_media(all_paths)
	if imported.is_empty() || apply_mode == 2:
		return "Imported %d output file(s) into Media Pool." % imported.size()

	var primary_file : FileData = null
	for f : FileData in imported:
		if f.path == primary_path:
			primary_file = f
			break
	if primary_file == null:
		primary_file = imported[0]

	var clip_id : int = int(src.get("clip_id", -1))
	var clip_start : int = int(src.get("clip_start_frame", 0))
	var clip_track : int = int(src.get("clip_track", 1))
	var trimmed : bool = bool(src.get("trimmed", false))

	if apply_mode == 1 && clip_id != -1 && ClipLogic.has(clip_id):
		var clip : ClipData = ClipLogic.get_data(clip_id)
		clip.file = primary_file.id
		if trimmed:
			# Output frame 0 is the source In frame: keep it at the timeline frame where the clip showed that frame
			var in_offset : int = int(src.get("in_offset_tl", 0))
			if in_offset > 0:
				TrackLogic.remove_clip_from_track(clip.track, clip)
				clip.start += in_offset
				clip.duration = maxi(1, clip.duration - in_offset)
				TrackLogic.add_clip_to_track(clip.track, clip)
				clip.begin = 0
			else:
				clip.begin = -in_offset
			if primary_file.duration > 0:
				clip.duration = clampi(clip.duration, 1, maxi(1, primary_file.duration - clip.begin))
		Project.unsaved_changes = true
		Project.update_timeline_end.call_deferred()
		ClipLogic.updated.emit()
		return "Replaced clip with '%s'." % primary_file.nickname

	# Track 0 is topmost in GoZen, so prefer placing above the source clip
	if clip_id != -1 && ClipLogic.has(clip_id):
		clip_track = ClipLogic.get_data(clip_id).track
	var dur : int = primary_file.duration if primary_file.duration > 0 else maxi(1, int(src.get("num_frames", 60)))
	var target_track : int = _find_free_track_above(clip_start, dur, clip_track, clip_id != -1 && ClipLogic.has(clip_id))

	var req := RequestClipAdd.new()
	req.file = primary_file
	req.type = primary_file.type
	req.track = target_track
	req.frame = clip_start
	ClipLogic.add([req])
	return "Added '%s' on Track %d." % [primary_file.nickname, target_track]


static func _find_free_track_above(start_frame : int, duration : int, preferred_below : int, has_source_clip : bool) -> int:
	var track_count : int = TrackLogic.tracks.size() if TrackLogic.tracks != null else 0
	var end_frame : int = start_frame + duration

	# Check tracks above the source clip first (lower index = higher visual layer in GoZen)
	var upper_limit : int = clampi(preferred_below, 0, track_count)
	for t : int in range(upper_limit - 1, -1, -1):
		if _is_track_free(t, start_frame, end_frame):
			return t

	if has_source_clip:
		# No free track above: insert an empty track directly above the source so the cutout stays on top of it
		TrackLogic.add_track(upper_limit)
		return upper_limit

	# Media-pool source: any free track, otherwise a new track at the end (ClipLogic.add creates it)
	for t : int in range(track_count):
		if _is_track_free(t, start_frame, end_frame):
			return t

	return track_count


static func _is_track_free(track_idx : int, start_frame : int, end_frame : int) -> bool:
	if track_idx < 0 || track_idx >= TrackLogic.tracks.size():
		return false
	for c : ClipData in ClipLogic.clips.values():
		if c != null && c.track == track_idx && c.start < end_frame && (c.start + c.duration) > start_frame:
			return false
	return true


# Internal functions

func _can_start() -> bool:
	if _is_running:
		NotificationManager.warning("GoZen Key: A job is already running.")
		return false
	return true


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
		var exit_code : int = _run_subprocess(python_bin, args, out_log)

		if _cancel_requested:
			_finish_job.call_deferred(job_type, false, { "error": "Job cancelled." })
			return

		if exit_code != 0:
			var err_msg : String = _read_error_tail(out_log, exit_code)
			_finish_job.call_deferred(job_type, false, { "error": err_msg })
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


func _run_subprocess(python_bin : String, args : PackedStringArray, log_path : String) -> int:
	# Run with OS.create_process + polling so Cancel can cleanly kill the PID
	var full_args := PackedStringArray(args)
	full_args.append("--log_file")
	full_args.append(log_path)
	var pid : int = OS.create_process(python_bin, full_args, false)
	if pid <= 0:
		return -1
	_active_pid = pid
	while OS.is_process_running(pid):
		OS.delay_msec(150)
	var exit_code : int = OS.get_process_exit_code(pid)
	_active_pid = -1
	return exit_code


func _read_error_tail(log_path : String, exit_code : int) -> String:
	if !FileAccess.file_exists(log_path):
		return "CorridorKey exited with code %d." % exit_code
	var text : String = FileAccess.get_file_as_string(log_path).strip_edges()
	var lines : PackedStringArray = text.split("\n", false)
	if lines.is_empty():
		return "CorridorKey exited with code %d." % exit_code
	var tail : String = lines[lines.size() - 1]
	return "CorridorKey error (%d): %s" % [exit_code, tail.left(260)]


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

import argparse
import gc
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["TRANSFORMERS_OFFLINE"] = "1"


def patch_rmsnorm_for_rocm() -> None:
    # ROCm autocast can return fp32 from F.rms_norm; wrap forward to keep input dtype
    from corridorkey import blocks

    for cls_name in ("LayerNorm2d", "RMSNorm"):
        cls = getattr(blocks, cls_name, None)
        if cls is None or not hasattr(cls, "forward"):
            continue
        orig_forward = cls.forward

        def _wrapped(self, x, _orig=orig_forward):
            return _orig(self, x).to(x.dtype)

        cls.forward = _wrapped


def report(progress_file: str | None, pct: float, msg: str) -> None:
    print(f"[{pct:5.1f}%] {msg}", flush=True)
    if progress_file:
        try:
            with open(progress_file, "w", encoding="utf-8") as f:
                f.write(f"{pct:.1f}|{msg}")
        except Exception:
            pass


def resolve_ffmpeg(ffmpeg_bin: str) -> str:
    # Prefer imageio-ffmpeg's bundled static binary so Steam Runtime / sandboxes always work
    try:
        import imageio_ffmpeg
        exe = imageio_ffmpeg.get_ffmpeg_exe()
        if exe and os.path.isfile(exe):
            return exe
    except Exception:
        pass
    if ffmpeg_bin and ffmpeg_bin != "auto":
        return ffmpeg_bin
    return "ffmpeg"


def load_hint_native(rt, png_path: str, meta, tmp_dir: Path):
    # Painted hints are stored at mask resolution (max 1024 wide); CorridorKey requires native-size hints
    import cv2
    img = cv2.imread(str(png_path), cv2.IMREAD_UNCHANGED)
    if img is None:
        raise FileNotFoundError(png_path)
    h, w = meta["native_hw"]
    if tuple(img.shape[:2]) != (int(h), int(w)):
        img = cv2.resize(img, (int(w), int(h)), interpolation=cv2.INTER_LINEAR)
        tmp_dir.mkdir(parents=True, exist_ok=True)
        resized = tmp_dir / ("native_" + Path(png_path).name)
        cv2.imwrite(str(resized), img)
        png_path = str(resized)
    return rt.load_initial_hint_frame(str(png_path), meta)


def _probe_fps(video_path: str) -> float:
    import cv2
    cap = cv2.VideoCapture(video_path)
    fps = float(cap.get(cv2.CAP_PROP_FPS) or 30.0)
    cap.release()
    return fps if fps > 0.0 else 30.0


def extract_single_frame(ffmpeg_bin: str, video_path: str, frame_idx: int, out_png: Path) -> None:
    out_png.parent.mkdir(parents=True, exist_ok=True)
    fps = _probe_fps(video_path)
    seek_sec = max(0.0, float(frame_idx) / fps)
    # Fast input seek avoids decoding the entire video on CPU before reaching frame_idx
    cmd = [
        ffmpeg_bin, "-y", "-v", "error",
        "-ss", f"{seek_sec:.6f}",
        "-i", video_path,
        "-frames:v", "1",
        str(out_png),
    ]
    subprocess.run(cmd, check=True)
    if not out_png.is_file():
        raise RuntimeError(f"Could not extract frame {frame_idx} from {video_path}")


def extract_clip_slice(ffmpeg_bin: str, video_path: str, start_frame: int, num_frames: int, out_mp4: Path) -> None:
    fps = _probe_fps(video_path)
    seek_sec = max(0.0, float(start_frame) / fps)
    cmd = [
        ffmpeg_bin, "-y", "-v", "error",
        "-ss", f"{seek_sec:.6f}",
        "-i", video_path,
        "-frames:v", str(max(1, num_frames)),
        "-an",
        "-c:v", "libx264", "-crf", "10", "-preset", "ultrafast", "-pix_fmt", "yuv444p",
        str(out_mp4),
    ]
    subprocess.run(cmd, check=True)


def run_sparse_hann_stage1(
    rt, model, source, meta, *, reader_cls, reader_kind, chunk, stride, baton_path,
    sparse_hints, user_hint_quality, rvm_path, foundation_paths,
    carry_hint_from_aux, carry_hint_quality, on_baton_frames, progress_file
):
    import numpy as np
    import torch
    import torch.nn.functional as F

    device = next(model.stage1.parameters()).device
    T_all = int(meta["num_frames"])
    H, W = meta["shape_hw"]
    d_16 = model.stage1.d_16
    h16, w16 = H // 16, W // 16
    starts = rt.window_starts(T_all, chunk, stride)
    overlap = max(0, chunk - stride)

    baton_fp16 = None
    if on_baton_frames is None:
        baton_fp16 = np.memmap(baton_path, dtype=np.float16, mode="w+", shape=(T_all, d_16, h16, w16))
    live_acc = {}
    live_w = {}

    rvm_map = None
    if rvm_path is not None:
        D = model.foundations.rvm.embed_dim
        rvm_map = np.memmap(rvm_path, dtype=np.float16, mode="r", shape=(T_all, D, H // 64, W // 64))
    cradio_map = moge_map = None
    if foundation_paths is not None:
        moge_map = np.memmap(foundation_paths["moge"], dtype=np.float32, mode="r", shape=tuple(foundation_paths["moge_shape"]))
        if model.stage1.cradio_dim > 0:
            cradio_map = np.memmap(foundation_paths["cradio"], dtype=np.float32, mode="r", shape=tuple(foundation_paths["cradio_shape"]))

    reader = reader_cls(str(source), meta)
    carry_cache = {}
    stage2_frame_cache = {}

    def flush_before(t_limit: int):
        ready = []
        for k in sorted(k for k in live_acc if k < t_limit):
            frame = (live_acc.pop(k) / max(live_w.pop(k), 1e-6)).astype(np.float16)
            if on_baton_frames is None:
                baton_fp16[k] = frame
            else:
                model_frame = stage2_frame_cache.pop(k)
                ready.append((k, frame, model_frame))
        if ready:
            on_baton_frames(ready)

    try:
        for i, t0 in enumerate(starts):
            t1 = min(t0 + chunk, T_all)
            Tc = t1 - t0
            pct = 25.0 + (float(i) / max(1, len(starts))) * 60.0
            report(progress_file, pct, f"Keying window {i + 1}/{len(starts)} (frames {t0}-{t1 - 1})...")

            model_chunk, display_chunk, _review_chunk = reader.window(t0, t1)
            hint_cpu = torch.zeros(1, Tc, 1, H, W, dtype=torch.bfloat16)
            hint_quality_cpu = torch.zeros(1, Tc, dtype=torch.bfloat16)
            hint_present = torch.zeros(1, Tc, dtype=torch.bool)

            for j, t_abs in enumerate(range(t0, t1)):
                if t_abs in carry_cache:
                    hint_cpu[0, j] = carry_cache[t_abs]
                    hint_quality_cpu[0, j] = float(carry_hint_quality)
                    hint_present[0, j] = True
                # User-drawn sparse hints take priority over carry hints
                if t_abs in sparse_hints:
                    hint_cpu[0, j] = sparse_hints[t_abs].to(dtype=hint_cpu.dtype)
                    hint_quality_cpu[0, j] = float(user_hint_quality)
                    hint_present[0, j] = True

            if not bool(hint_present.any().item()):
                hint_quality_cpu.fill_(-1.0)

            if on_baton_frames is not None:
                for j, t_abs in enumerate(range(t0, t1)):
                    stage2_frame_cache[t_abs] = model_chunk[j]

            rgb_c = model_chunk.unsqueeze(0).to(device, non_blocking=True)
            hint_c = hint_cpu.to(device, non_blocking=True)
            hint_quality_c = hint_quality_cpu.to(device, non_blocking=True)

            ff = rgb_found = rgb_radio = rgb_moge = None
            if foundation_paths is None:
                rgb_found = display_chunk.unsqueeze(0).to(device, non_blocking=True)
                rgb_radio, rgb_moge = rt._build_foundation_inputs(rgb_found)
                with torch.autocast("cuda", dtype=torch.bfloat16):
                    ff = model.foundations(
                        rgb_cradio=rgb_radio.reshape(Tc, 3, *rgb_radio.shape[-2:]),
                        rgb_moge=rgb_moge.reshape(Tc, 3, *rgb_moge.shape[-2:]),
                    )
                cradio_feat = ff["cradio"].reshape(1, Tc, -1, H // 64, W // 64)
                moge_feat = ff["moge"].reshape(1, Tc, -1, H // 64, W // 64)
            else:
                moge_feat = torch.from_numpy(np.asarray(moge_map[t0:t1]).copy()).unsqueeze(0).to(device, non_blocking=True).float()
                cradio_feat = torch.from_numpy(np.asarray(cradio_map[t0:t1]).copy()).unsqueeze(0).to(device, non_blocking=True).float()

            rvm_feat = None
            if rvm_map is not None:
                rvm_feat = torch.from_numpy(np.asarray(rvm_map[t0:t1]).copy()).unsqueeze(0).to(device, non_blocking=True).float()

            with torch.no_grad(), torch.autocast("cuda", dtype=torch.bfloat16):
                s1 = model.stage1(
                    rgb_c, hint_c, moge_feat, cradio_feat=cradio_feat,
                    rvm_feat=rvm_feat, t_stride=1.0, hint_quality=hint_quality_c,
                )

            baton_gpu = s1["baton"][0].float()
            if carry_hint_from_aux:
                aux_alpha = s1["aux"][0, :, 0:1].float()
                aux_full = F.interpolate(aux_alpha, size=(H, W), mode="bilinear", align_corners=False).clamp(0.0, 1.0)
                aux_cpu = aux_full.to("cpu", dtype=torch.bfloat16)
                for j, t_abs in enumerate(range(t0, t1)):
                    carry_cache[t_abs] = aux_cpu[j].clone()
                next_start = starts[i + 1] if i + 1 < len(starts) else T_all
                for old_t in [k for k in carry_cache if k < next_start]:
                    del carry_cache[old_t]
                del aux_alpha, aux_full, aux_cpu

            w = rt.taper_weights(Tc, overlap, is_first=(i == 0), is_last=(i == len(starts) - 1), device="cpu", dtype=torch.float32)
            weighted = (baton_gpu * w.to(device).view(Tc, 1, 1, 1)).to("cpu").numpy()
            w_np = w.numpy()
            for j, t_abs in enumerate(range(t0, t1)):
                if t_abs not in live_acc:
                    live_acc[t_abs] = weighted[j].copy()
                    live_w[t_abs] = float(w_np[j])
                else:
                    live_acc[t_abs] += weighted[j]
                    live_w[t_abs] += float(w_np[j])

            next_start = starts[i + 1] if i + 1 < len(starts) else T_all
            del s1, baton_gpu, weighted, ff, rgb_found, rgb_radio, rgb_moge, cradio_feat, moge_feat, rvm_feat
            del rgb_c, hint_c, hint_quality_c, hint_cpu, hint_quality_cpu
            del model_chunk, display_chunk, _review_chunk
            flush_before(next_start)

        torch.cuda.synchronize()
        flush_before(T_all + 1)
    finally:
        reader.close()

    if baton_fp16 is not None:
        baton_fp16.flush()
    del baton_fp16, live_acc, live_w, rvm_map, cradio_map, moge_map
    torch.cuda.empty_cache()


def run_preview(args, rt) -> None:
    import cv2
    import numpy as np
    import torch

    out_dir = Path(args.output_dir)
    frame_dir = out_dir / "frame_in"
    report(args.progress_file, 10.0, f"Extracting frame {args.preview_frame}...")
    extract_single_frame(args.ffmpeg_bin, args.input, args.preview_frame, frame_dir / "frame_0000.png")

    report(args.progress_file, 25.0, "Loading CorridorKey 2.0 model...")
    paths = rt.RuntimePaths.from_package(args.repo, None)
    # Load on CPU first and stage foundations -> stage1 -> stage2 one at a time to keep VRAM under ~2 GB
    model = rt.load_model(paths, device="cpu")

    meta = rt.probe_frame_dir_meta(str(frame_dir), num_frames=1, shape_quantum=128, fps=24.0, exr_linear=False, model_scale=1.0)
    H, W = meta["shape_hw"]
    H_out, W_out = meta["output_hw"]
    meta["cutout_linear"] = False
    meta["despill_strength"] = float(args.despill)

    cfg = rt.InferenceConfig(
        hann_chunk=1, hann_stride=1, auto_vram=False, low_vram=True,
        hint_quality=float(args.hint_quality), despill_strength=float(args.despill),
        outputs={"alpha", "checker", "cutout"}, temp_dir=out_dir / "tmp",
    )
    rt.configure_low_vram_inference(model, cfg)

    reader = rt.SequentialFrameDirWindowReader(str(frame_dir), meta)
    try:
        model_chunk, display_chunk, _ = reader.window(0, 1)
    finally:
        reader.close()

    hint_cpu = torch.zeros(1, 1, 1, H, W, dtype=torch.bfloat16)
    hint_quality_cpu = torch.full((1, 1), -1.0, dtype=torch.bfloat16)
    if args.preview_hint and os.path.isfile(args.preview_hint):
        h_tensor = load_hint_native(rt, args.preview_hint, meta, out_dir / "hints_native")
        hint_cpu[0, 0] = h_tensor.to(dtype=torch.bfloat16)
        hint_quality_cpu[0, 0] = float(args.hint_quality)

    # Phase 1a: Foundations only on GPU
    report(args.progress_file, 45.0, "Running foundation encoders on preview frame...")
    model.foundations.cuda()
    torch.cuda.empty_cache()
    rgb_found = display_chunk.unsqueeze(0).cuda()
    rgb_radio, rgb_moge = rt._build_foundation_inputs(rgb_found)
    with torch.inference_mode(), torch.autocast("cuda", dtype=torch.bfloat16):
        ff = model.foundations(
            rgb_cradio=rgb_radio.reshape(1, 3, *rgb_radio.shape[-2:]),
            rgb_moge=rgb_moge.reshape(1, 3, *rgb_moge.shape[-2:]),
        )
        cradio_cpu = ff["cradio"].reshape(1, 1, -1, H // 64, W // 64).float().cpu()
        moge_cpu = ff["moge"].reshape(1, 1, -1, H // 64, W // 64).float().cpu()
        rvm_cpu = None
        if model.foundations.rvm is not None:
            rgb_rvm = torch.nn.functional.interpolate(
                rgb_found.reshape(1, 3, H, W).float(), size=(H // 4, W // 4),
                mode="bilinear", align_corners=False,
            ).reshape(1, 1, 3, H // 4, W // 4).clamp(0.0, 1.0)
            feats, _ = model.foundations.rvm(rgb_rvm, state=None)
            mean = model.foundations.rvm_mean.view(1, 1, -1, 1, 1).cuda()
            std = model.foundations.rvm_std.view(1, 1, -1, 1, 1).cuda().clamp(min=1e-6)
            rvm_cpu = ((feats.float() - mean) / std).cpu()
    del rgb_found, rgb_radio, rgb_moge, ff
    model.foundations.cpu()
    torch.cuda.empty_cache()

    # Phase 1b: Stage 1 only on GPU
    report(args.progress_file, 65.0, "Running Stage 1 matte prediction...")
    model.stage1.cuda()
    with torch.inference_mode(), torch.autocast("cuda", dtype=torch.bfloat16):
        s1 = model.stage1(
            model_chunk.unsqueeze(0).cuda(),
            hint_cpu.cuda(),
            moge_cpu.cuda(),
            cradio_feat=cradio_cpu.cuda(),
            rvm_feat=rvm_cpu.cuda() if rvm_cpu is not None else None,
            t_stride=1.0,
            hint_quality=hint_quality_cpu.cuda(),
        )
        baton_cpu = s1["baton"].float().cpu()
    del s1, cradio_cpu, moge_cpu, rvm_cpu
    model.stage1.cpu()
    torch.cuda.empty_cache()

    # Phase 2: Stage 2 only on GPU
    report(args.progress_file, 80.0, "Running Stage 2 refinement...")
    model.stage2.cuda()
    model.stage2.eval()
    with torch.inference_mode(), torch.autocast("cuda", dtype=torch.bfloat16):
        logits = model.stage2(model_chunk.unsqueeze(0).cuda(), baton_cpu.cuda())
        if isinstance(logits, tuple):
            logits = logits[0]

    report(args.progress_file, 90.0, "Saving preview images...")
    checker_t = torch.from_numpy(rt.make_checker(H_out, W_out))
    rendered = rt._render_predictions_torch(meta, {"alpha", "checker", "cutout"}, checker_t, logits[0])
    for name in ("alpha", "checker", "cutout"):
        arr8 = (rendered[name][0] >> 8).astype(np.uint8)
        cv2.imwrite(str(out_dir / f"preview_{name}.png"), arr8)

    del logits, baton_cpu, rendered
    model.stage2.cpu()
    torch.cuda.empty_cache()
    report(args.progress_file, 100.0, "Preview ready.")


def run_full_key(args, rt) -> None:
    import numpy as np
    import torch

    out_dir = Path(args.output_dir)
    work_dir = Path(args.work_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    work_dir.mkdir(parents=True, exist_ok=True)

    input_path = args.input
    if args.start_frame > 0 or args.num_frames > 0:
        report(args.progress_file, 5.0, "Extracting clip frame range...")
        sliced_mp4 = work_dir / "clip_slice.mp4"
        extract_clip_slice(args.ffmpeg_bin, args.input, max(0, args.start_frame), args.num_frames, sliced_mp4)
        input_path = str(sliced_mp4)

    report(args.progress_file, 12.0, "Loading CorridorKey 2.0 model...")
    paths = rt.RuntimePaths.from_package(args.repo, None)
    # Load on CPU first so auto_vram measures real free GPU memory and low_vram never spikes VRAM
    model = rt.load_model(paths, device="cpu")

    outputs = {p.strip().lower() for p in args.outputs.split(",") if p.strip()}
    if not outputs:
        outputs = {"cutout"}

    meta = rt.probe_video_meta(
        input_path, num_frames=-1, shape_quantum=128, native_resolution=True,
        start_mode="begin", seed=0, model_scale=1.0,
        linear_brightness=1.0, linear_contrast=1.0, linear_contrast_pivot=0.18,
    )
    T_all = int(meta["num_frames"])
    H, W = meta["shape_hw"]
    H_out, W_out = meta["output_hw"]
    meta["cutout_linear"] = False
    meta["despill_strength"] = float(args.despill)
    fps = float(meta["native_fps"])

    cfg = rt.InferenceConfig(
        hann_chunk=16, hann_stride=8, auto_vram=True, low_vram=args.low_vram,
        carry_hint=True, hint_quality=float(args.hint_quality), carry_hint_quality=0.95,
        despill_strength=float(args.despill), outputs=outputs, temp_dir=work_dir / "tmp",
    )
    cfg.temp_dir.mkdir(parents=True, exist_ok=True)
    rt.apply_auto_vram(cfg, (H, W), T_all)
    if args.low_vram:
        cfg.low_vram = True
        cfg.hann_chunk = min(cfg.hann_chunk, 24)
        cfg.hann_stride = max(1, cfg.hann_chunk // 2)

    # Tune low-VRAM batching from actual free VRAM so the GPU stays busy instead of trickling 1 frame at a time
    free_gb = torch.cuda.mem_get_info()[0] / (1024 ** 3)
    mp = (H * W) / 1e6
    if cfg.low_vram and free_gb >= 3.5:
        cfg.low_vram_foundation_chunk = 12 if mp <= 1.2 else 6
        cfg.low_vram_enc_frame_chunk = 8 if mp <= 1.2 else 4
        cfg.low_vram_swin_window_batch = 64 if mp <= 1.2 else 32
        cfg.low_vram_mlp_chunk_tokens = 131072
    stage2_batch = 4 if (mp <= 1.2 and free_gb >= 3.5) else (2 if (mp <= 2.5 and free_gb >= 4.0) else 1)

    # Load sparse user hints
    sparse_hints = {}
    if args.sparse_hints_json and os.path.isfile(args.sparse_hints_json):
        with open(args.sparse_hints_json, "r", encoding="utf-8") as hf:
            raw_map = json.load(hf)
        for k_str, png_path in raw_map.items():
            f_idx = int(k_str)
            if 0 <= f_idx < T_all and os.path.isfile(png_path):
                sparse_hints[f_idx] = load_hint_native(rt, png_path, meta, work_dir / "hints_native")

    writer_cfg = rt.WriterConfig(ffmpeg_bin=args.ffmpeg_bin, codec="libx264", crf=12, preset="fast", pix_fmt="yuv444p10le", threads=4)
    checker_t = torch.from_numpy(rt.make_checker(H_out, W_out))
    suffix = {
        "alpha": "alpha",
        "fg": "fg",
        "checker": "checker",
        "cutout": "cutout",
    }
    writers = {}
    output_paths = {}
    try:
        for name in sorted(outputs):
            ext = ".mov" if name == "cutout" else ".mp4"
            channels = 4 if name == "cutout" else 3
            dest = str(out_dir / f"{args.clip_stem}_{suffix[name]}{ext}")
            output_paths[name] = dest
            writers[name] = rt.ThreadedVideoWriter(dest, fps, (W_out, H_out), writer_cfg, channels=channels, color_trc="iec61966-2-1")

        rt._phase1_setup(model, stage1_on_gpu=not cfg.low_vram)
        if cfg.low_vram:
            rt.configure_low_vram_inference(model, cfg)

        rvm_path = cfg.temp_dir / "rvm_feat.f16"
        baton_path = cfg.temp_dir / "baton.f16"
        foundation_prefix = cfg.temp_dir / "foundation"

        rvm_feat_path = None
        if model.foundations.rvm is not None:
            report(args.progress_file, 18.0, "Running temporal motion prepass...")
            rt.precompute_rvm_to_memmap(model, input_path, meta, rvm_path, chunk=max(1, min(int(cfg.hann_chunk), 8)), reader_kind="video")
            rvm_feat_path = rvm_path

        foundation_paths = None
        if cfg.low_vram:
            report(args.progress_file, 22.0, "Precomputing foundation features (GPU)...")
            foundation_paths = rt.precompute_foundations_to_memmap(model, input_path, meta, foundation_prefix, chunk=int(cfg.low_vram_foundation_chunk), reader_kind="video")
            model.foundations.cpu()
            model.stage2.cpu()
            model.stage1.cuda()
            torch.cuda.empty_cache()
        else:
            model.stage2.cuda()
            model.stage2.eval()
            torch.cuda.empty_cache()

        def write_prediction_batches(items):
            device = next(model.stage2.parameters()).device
            for offset in range(0, len(items), stage2_batch):
                sub = items[offset:offset + stage2_batch]
                rgb_t = torch.stack([item[2] for item in sub], dim=0).unsqueeze(0).to(device, non_blocking=True)
                baton_np = np.stack([item[1] for item in sub], axis=0)
                baton_t = torch.from_numpy(baton_np).unsqueeze(0).to(device, non_blocking=True).float()
                with torch.inference_mode(), torch.autocast("cuda", dtype=torch.bfloat16):
                    logits = model.stage2(rgb_t, baton_t)
                    if isinstance(logits, tuple):
                        logits = logits[0]
                rendered = rt._render_predictions_torch(meta, outputs, checker_t, logits[0])
                for name, frames in rendered.items():
                    writers[name].write_many(frames)
                del logits, baton_t, rgb_t, baton_np, rendered

        run_sparse_hann_stage1(
            rt, model, input_path, meta,
            reader_cls=rt.SequentialVideoWindowReader, reader_kind="video",
            chunk=cfg.hann_chunk, stride=cfg.hann_stride, baton_path=baton_path,
            sparse_hints=sparse_hints, user_hint_quality=cfg.hint_quality,
            rvm_path=rvm_feat_path, foundation_paths=foundation_paths,
            carry_hint_from_aux=cfg.carry_hint, carry_hint_quality=cfg.carry_hint_quality,
            on_baton_frames=None if cfg.low_vram else write_prediction_batches,
            progress_file=args.progress_file,
        )

        if cfg.low_vram:
            report(args.progress_file, 86.0, "Rendering final frames (Stage 2)...")
            gc.collect()
            rt._phase2_setup(model)
            baton = np.memmap(baton_path, dtype=np.float16, mode="r", shape=(T_all, model.stage1.d_16, H // 16, W // 16))
            reader = rt.SequentialVideoWindowReader(input_path, meta)
            read_chunk = max(stage2_batch * 4, 16)
            try:
                for t0 in range(0, T_all, read_chunk):
                    t1 = min(T_all, t0 + read_chunk)
                    pct = 86.0 + (float(t0) / max(1, T_all)) * 12.0
                    report(args.progress_file, pct, f"Rendering frames {t0 + 1}-{t1}/{T_all}...")
                    model_chunk, _, _ = reader.window(t0, t1)
                    items = [(t, np.asarray(baton[t]).copy(), model_chunk[t - t0]) for t in range(t0, t1)]
                    write_prediction_batches(items)
            finally:
                reader.close()
                del baton
    finally:
        for writer in writers.values():
            writer.release()
        for tmp_file in (
            cfg.temp_dir / "rvm_feat.f16",
            cfg.temp_dir / "baton.f16",
            cfg.temp_dir / "foundation_cradio.f32",
            cfg.temp_dir / "foundation_moge.f32",
            work_dir / "clip_slice.mp4",
        ):
            rt.safe_remove(tmp_file)
        torch.cuda.empty_cache()

    if args.result_json:
        with open(args.result_json, "w", encoding="utf-8") as rf:
            json.dump({"outputs": output_paths, "num_frames": T_all}, rf)
    report(args.progress_file, 100.0, "Done!")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", required=True)
    ap.add_argument("--input", required=True)
    ap.add_argument("--output_dir", required=True)
    ap.add_argument("--work_dir", default=str(Path(tempfile.gettempdir()) / "gozen_key"))
    ap.add_argument("--progress_file", default=None)
    ap.add_argument("--result_json", default=None)
    ap.add_argument("--log_file", default=None)
    ap.add_argument("--ffmpeg_bin", default="ffmpeg")
    ap.add_argument("--sparse_hints_json", default=None)
    ap.add_argument("--preview_frame", type=int, default=-1)
    ap.add_argument("--preview_hint", default=None)
    ap.add_argument("--hint_quality", type=float, default=0.65)
    ap.add_argument("--despill", type=float, default=0.5)
    ap.add_argument("--outputs", default="cutout")
    ap.add_argument("--low_vram", action="store_true")
    ap.add_argument("--start_frame", type=int, default=0)
    ap.add_argument("--num_frames", type=int, default=-1)
    ap.add_argument("--clip_stem", default="keyed")
    ap.add_argument("--gpu_backend", default="cuda")
    ap.add_argument("--rocm_gfx_override", default="")
    args = ap.parse_args()

    if args.log_file:
        log_fh = open(args.log_file, "w", encoding="utf-8")
        sys.stdout = log_fh
        sys.stderr = log_fh

    # Must be set before importing torch so the GPU runtime picks them up
    if args.gpu_backend == "cuda":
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
        # TF32 accelerates NVIDIA RTX 30/40 matmuls; avoid cudnn.benchmark which stalls on variable batch sizes
        torch.set_float32_matmul_precision("high")

    args.ffmpeg_bin = resolve_ffmpeg(args.ffmpeg_bin)
    from corridorkey import runtime as rt
    if args.preview_frame >= 0:
        run_preview(args, rt)
    else:
        run_full_key(args, rt)


if __name__ == "__main__":
    main()
"""


# Signal functions

func _on_poll_progress() -> void:
	if !_is_running || _progress_file.is_empty() || !FileAccess.file_exists(_progress_file):
		return
	var content : String = FileAccess.get_file_as_string(_progress_file).strip_edges()
	var sep : int = content.find("|")
	if sep != -1:
		var pct : float = float(content.left(sep))
		var msg : String = content.substr(sep + 1)
		job_progress.emit(pct, msg)
