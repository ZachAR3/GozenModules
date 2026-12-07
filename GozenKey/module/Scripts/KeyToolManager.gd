extends Node


const MODULE_FOLDER : String = "gozen_key"
const BASE_USER_DIR : String = "user://gozen_key"
const UV_BIN_DIR : String = "user://gozen_key/bin/uv"
const REPO_DIR : String = "user://gozen_key/repo"
const VENV_DIR : String = "user://gozen_key/venv"
const HINTS_DIR : String = "user://gozen_key/hints"
const CACHE_DIR : String = "user://gozen_key/cache"

const UV_RELEASE_API : String = "https://api.github.com/repos/astral-sh/uv/releases/latest"
const CORRIDORKEY_ZIP_URL : String = "https://github.com/nikopueringer/CorridorKey2.0/archive/refs/heads/master.zip"
const TORCH_CUDA_INDEX : String = "https://download.pytorch.org/whl/cu128"
const TORCH_ROCM_LINUX_INDEX : String = "https://download.pytorch.org/whl/rocm6.4"
const TORCH_ROCM_WIN_BASE : String = "https://repo.radeon.com/rocm/windows/rocm-rel-7.2.1/"
const TORCH_ROCM_WIN_WHEELS : PackedStringArray = [
	"rocm_sdk_core-7.2.1-py3-none-win_amd64.whl",
	"rocm_sdk_devel-7.2.1-py3-none-win_amd64.whl",
	"rocm_sdk_libraries_custom-7.2.1-py3-none-win_amd64.whl",
	"rocm-7.2.1.tar.gz",
	"torch-2.9.1%2Brocm7.2.1-cp312-cp312-win_amd64.whl",
	"torchvision-0.24.1%2Brocm7.2.1-cp312-cp312-win_amd64.whl",
]

signal setup_started(label : String)
signal setup_status(message : String)
signal setup_progress(percent : float)
signal setup_finished(success : bool, message : String)
signal status_changed

var gpu_name : String = ""
var gpu_vram_gb : float = 0.0
var gpu_vendor : String = "" # "cuda", "rocm", or ""
var has_supported_gpu : bool = false

var _http : HTTPRequest = null
var _meta_http : HTTPRequest = null
var _poll_timer : Timer = null
var _install_thread : Thread = null
var _probe_thread : Thread = null
var _is_installing : bool = false
var _cancel_requested : bool = false
var _active_target : String = ""
var _active_action : String = ""
var _download_gen : int = 0
var _meta_handler : Callable = Callable()


func _ready() -> void:
	ensure_dirs()
	_http = HTTPRequest.new()
	_http.use_threads = true
	_http.download_chunk_size = 65536
	_http.request_completed.connect(_on_download_completed)
	add_child(_http)

	_meta_http = HTTPRequest.new()
	_meta_http.use_threads = true
	add_child(_meta_http)

	_poll_timer = Timer.new()
	_poll_timer.wait_time = 0.2
	_poll_timer.timeout.connect(_on_poll_progress)
	add_child(_poll_timer)

	_probe_gpu()


func _exit_tree() -> void:
	_cancel_requested = true
	for t : Thread in [_install_thread, _probe_thread]:
		if t != null && t.is_started():
			t.wait_to_finish()
	_install_thread = null
	_probe_thread = null


func ensure_dirs() -> void:
	for p : String in [BASE_USER_DIR, UV_BIN_DIR, REPO_DIR, HINTS_DIR, CACHE_DIR]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(p))


func is_installing() -> bool:
	return _is_installing


func get_repo_dir() -> String:
	var custom : String = str(Settings.get_module_setting(MODULE_FOLDER, "custom_corridorkey_dir", "")).strip_edges()
	return custom if (!custom.is_empty() && DirAccess.dir_exists_absolute(custom)) else ProjectSettings.globalize_path(REPO_DIR)


func get_python_path() -> String:
	var custom : String = str(Settings.get_module_setting(MODULE_FOLDER, "custom_python_path", "")).strip_edges()
	if !custom.is_empty() && FileAccess.file_exists(custom):
		return custom
	var venv_py : String = ProjectSettings.globalize_path(VENV_DIR).path_join("Scripts/python.exe" if OS.get_name() == "Windows" else "bin/python")
	return venv_py if FileAccess.file_exists(venv_py) else ""


func get_uv_path() -> String:
	var p : String = ProjectSettings.globalize_path(UV_BIN_DIR.path_join("uv.exe" if OS.get_name() == "Windows" else "uv"))
	return p if FileAccess.file_exists(p) else ""


func get_ffmpeg_path() -> String:
	if !get_python_path().is_empty():
		return "auto"
	return _find_in_path(PackedStringArray(["ffmpeg.exe" if OS.get_name() == "Windows" else "ffmpeg"]))


func is_repo_ready() -> bool:
	var repo : String = get_repo_dir()
	return FileAccess.file_exists(repo.path_join("infer.py")) && FileAccess.file_exists(repo.path_join("corridorkey/runtime.py"))


func is_venv_ready() -> bool:
	var py : String = get_python_path()
	if py.is_empty():
		return false
	var custom : String = str(Settings.get_module_setting(MODULE_FOLDER, "custom_python_path", "")).strip_edges()
	if !custom.is_empty() && py == custom:
		return true
	var marker : String = ProjectSettings.globalize_path(VENV_DIR).path_join(".deps_ready")
	if !FileAccess.file_exists(marker):
		return false
	var installed : String = FileAccess.get_file_as_string(marker).strip_edges().to_lower()
	return ("cuda" if installed == "ok" else installed) == get_gpu_backend()


func are_weights_ready() -> bool:
	var repo : String = get_repo_dir()
	var ck : bool = FileAccess.file_exists(repo.path_join("weights/corridorkey_v2.safetensors")) || FileAccess.file_exists(repo.path_join("weights/corridorkey_v2.pt"))
	var stats : bool = FileAccess.file_exists(repo.path_join("weights/foundation_stats.safetensors")) || FileAccess.file_exists(repo.path_join("weights/foundation_stats.pt"))
	return ck && stats && FileAccess.file_exists(repo.path_join("vfms/moge/model.pt")) && FileAccess.file_exists(repo.path_join("vfms/rvm/pretrain_rvm_small16_256_204031069.npz")) && DirAccess.dir_exists_absolute(repo.path_join("vfms/cradio/C-RADIOv4-SO400M"))


func is_fully_ready() -> bool:
	return is_repo_ready() && is_venv_ready() && are_weights_ready()


func get_gpu_backend() -> String:
	if OS.get_name() == "macOS":
		return ""
	var pref : String = str(Settings.get_module_setting(MODULE_FOLDER, "gpu_backend", "auto")).to_lower()
	if pref == "cuda" || pref == "rocm":
		return pref
	return "rocm" if gpu_vendor == "rocm" else "cuda"


func get_gpu_backend_label() -> String:
	return "ROCm" if get_gpu_backend() == "rocm" else "CUDA"


func has_active_gpu_backend() -> bool:
	if OS.get_name() == "macOS":
		return false
	var pref : String = str(Settings.get_module_setting(MODULE_FOLDER, "gpu_backend", "auto")).to_lower()
	return has_supported_gpu || pref == "cuda" || pref == "rocm"


func get_rocm_gfx_override() -> String:
	return str(Settings.get_module_setting(MODULE_FOLDER, "rocm_gfx_override", "")).strip_edges()


func use_bidirectional_hints() -> bool:
	return bool(Settings.get_module_setting(MODULE_FOLDER, "bidirectional_hints", true))


# Minimum GPU VRAM by source pixel count, matching the README table
func get_required_vram_gb(res : Vector2i) -> float:
	var pixels : int = res.x * res.y
	if pixels <= 2560 * 1440:
		return 4.0
	return 6.0 if pixels <= 3840 * 2160 else 8.0


func get_vram_error(res : Vector2i) -> String:
	var need : float = get_required_vram_gb(res)
	# Cards report slightly under their marketed size (4 GB shows as ~3.9 GB), unknown VRAM is never blocked
	if gpu_vram_gb <= 0.0 || gpu_vram_gb + 0.3 >= need:
		return ""
	return "%dx%d needs a %d GB+ GPU (detected %.1f GB). Use a lower resolution copy of the clip." % [res.x, res.y, int(need), gpu_vram_gb]


func start_full_setup() -> void:
	if _is_installing:
		NotificationManager.warning("GoZen Key: Setup is already running.")
		return
	if OS.get_name() == "macOS" && !is_venv_ready():
		setup_finished.emit(false, "GoZen Key requires an NVIDIA CUDA or AMD ROCm GPU (macOS is not supported).")
		return

	ensure_dirs()
	_is_installing = true
	_cancel_requested = false
	_download_gen += 1
	setup_started.emit("Setting up CorridorKey 2.0...")
	setup_progress.emit(2.0)

	if !is_venv_ready() && get_uv_path().is_empty():
		setup_status.emit("Step 1/4: Downloading uv (isolated Python manager)...")
		_resolve_uv_download()
	elif !is_repo_ready():
		_start_repo_download()
	else:
		_run_install_pipeline()


func cancel_setup() -> void:
	if !_is_installing:
		return
	_cancel_requested = true
	_download_gen += 1
	if _meta_handler.is_valid() && _meta_http.request_completed.is_connected(_meta_handler):
		_meta_http.request_completed.disconnect(_meta_handler)
	_meta_handler = Callable()
	_http.cancel_request()
	_meta_http.cancel_request()
	_poll_timer.stop()
	_cleanup_partial(_active_target)
	if _install_thread == null || !_install_thread.is_alive():
		_finish_setup(false, "Setup cancelled.")


func open_data_folder() -> void:
	ensure_dirs()
	OS.shell_open(ProjectSettings.globalize_path(BASE_USER_DIR))


func clean_job_cache() -> float:
	var freed : int = 0
	for rel : String in ["user://gozen_key/jobs", CACHE_DIR]:
		var abs_p : String = ProjectSettings.globalize_path(rel)
		freed += _remove_dir_recursive(abs_p)
		DirAccess.make_dir_recursive_absolute(abs_p)
	status_changed.emit()
	return float(freed) / 1048576.0


func delete_model_weights() -> float:
	var freed : int = 0
	for sub : String in ["weights", "vfms"]:
		freed += _remove_dir_recursive(get_repo_dir().path_join(sub))
	status_changed.emit()
	return float(freed) / 1048576.0


func uninstall_all_runtime() -> float:
	var freed : int = _remove_dir_recursive(ProjectSettings.globalize_path(BASE_USER_DIR), PackedStringArray(["hints", "output"]))
	ensure_dirs()
	status_changed.emit()
	return float(freed) / 1048576.0


func _probe_gpu() -> void:
	var adapter : String = RenderingServer.get_video_adapter_name().strip_edges()
	var os_name : String = OS.get_name()
	if os_name == "macOS":
		_on_gpu_probe_done("macOS is not supported (CUDA or ROCm GPU required)", 0.0, "", false)
		return

	gpu_name = adapter if !adapter.is_empty() else "Detecting GPU..."
	_probe_thread = Thread.new()
	_probe_thread.start(func() -> void:
		var smi : String = _find_in_path(PackedStringArray(["nvidia-smi.exe" if os_name == "Windows" else "nvidia-smi"]))
		if !smi.is_empty():
			var out : Array = []
			if OS.execute(smi, ["--query-gpu=name,memory.total", "--format=csv,noheader,nounits"], out, false) == 0 && !out.is_empty():
				var parts : PackedStringArray = str(out[0]).strip_edges().split("\n")[0].split(",")
				if parts.size() >= 2:
					_on_gpu_probe_done.call_deferred(parts[0].strip_edges(), float(parts[1].strip_edges()) / 1024.0, "cuda", true)
					return

		if adapter.to_lower().contains("nvidia"):
			_on_gpu_probe_done.call_deferred(adapter, 0.0, "cuda", true)
			return
		if _is_supported_amd_adapter(adapter):
			if os_name == "Windows":
				_on_gpu_probe_done.call_deferred(adapter, 0.0, "rocm", true)
				return
			var vram : float = _probe_linux_rocm()
			if vram >= 0.0:
				_on_gpu_probe_done.call_deferred(adapter, vram, "rocm", true)
				return

		_on_gpu_probe_done.call_deferred(adapter if !adapter.is_empty() else "No NVIDIA/AMD ROCm GPU detected", 0.0, "", false)
	)


func _on_gpu_probe_done(name_str : String, vram_gb : float, vendor : String, supported : bool) -> void:
	if _probe_thread != null && _probe_thread.is_started():
		_probe_thread.wait_to_finish()
		_probe_thread = null
	gpu_name = name_str
	gpu_vram_gb = vram_gb
	gpu_vendor = vendor
	has_supported_gpu = supported
	status_changed.emit()


func _is_supported_amd_adapter(adapter : String) -> bool:
	var lower : String = adapter.to_lower()
	if !lower.contains("amd") && !lower.contains("radeon"):
		return false
	var tokens : PackedStringArray = (
			PackedStringArray(["rx 7", "rx 9", "w7"]) if OS.get_name() == "Windows"
			else PackedStringArray(["rx 68", "rx 69", "w68", "w69", "rx 7", "w7", "rx 9", "instinct"]) if OS.get_name() == "Linux"
			else PackedStringArray())
	for t : String in tokens:
		if lower.contains(t):
			return true
	return false


func _probe_linux_rocm() -> float:
	var smi : String = _find_in_path(PackedStringArray(["rocm-smi"]))
	var out : Array = []
	if !smi.is_empty() && OS.execute(smi, ["--showmeminfo", "vram", "--csv"], out, false) == 0 && !out.is_empty():
		var max_b : int = 0
		for raw : String in str(out[0]).split("\n", false):
			var line : String = raw.strip_edges()
			var parts : PackedStringArray = line.split(",")
			if line.begins_with("card") && parts.size() >= 2 && parts[1].strip_edges().is_valid_int():
				max_b = maxi(max_b, int(parts[1].strip_edges()))
		if max_b > 0:
			return float(max_b) / 1073741824.0
	var info : String = _find_in_path(PackedStringArray(["rocminfo"]))
	out.clear()
	return 0.0 if (!info.is_empty() && OS.execute(info, [], out, false) == 0) else -1.0


func _build_torch_install_args(venv_py : String, backend : String) -> PackedStringArray:
	var args := PackedStringArray(["pip", "install", "--python", venv_py])
	if backend == "rocm" && OS.get_name() == "Windows":
		args.append("--no-cache")
		for wheel : String in TORCH_ROCM_WIN_WHEELS:
			args.append(TORCH_ROCM_WIN_BASE + wheel)
		return args
	args.append_array(PackedStringArray(["torch", "torchvision", "--index-url", TORCH_ROCM_LINUX_INDEX if backend == "rocm" else TORCH_CUDA_INDEX]))
	return args


func _start_repo_download() -> void:
	if get_repo_dir() != ProjectSettings.globalize_path(REPO_DIR):
		_finish_setup(false, "Custom CorridorKey 2.0 folder '%s' is missing infer.py or corridorkey/runtime.py." % get_repo_dir())
		return
	setup_status.emit("Step 2/4: Downloading CorridorKey 2.0 source...")
	setup_progress.emit(12.0)
	_start_file_download(CORRIDORKEY_ZIP_URL, ProjectSettings.globalize_path(CACHE_DIR.path_join("corridorkey_master.zip")), "extract_repo")


func _resolve_uv_download() -> void:
	var gen : int = _download_gen
	var on_meta : Callable = func(result : int, code : int, _h : PackedStringArray, body : PackedByteArray) -> void:
		if gen != _download_gen:
			return
		_meta_handler = Callable()
		if result != HTTPRequest.RESULT_SUCCESS || code < 200 || code >= 300:
			_finish_setup(false, "Failed to look up uv release (HTTP %d)." % code)
			return
		var parsed : Variant = JSON.parse_string(body.get_string_from_utf8())
		var asset : Dictionary = _pick_uv_asset((parsed as Dictionary).get("assets", []) as Array) if (parsed is Dictionary && (parsed as Dictionary).get("assets", null) is Array) else {}
		if asset.is_empty():
			_finish_setup(false, "No uv release found for %s (%s)." % [OS.get_name(), Engine.get_architecture_name()])
			return
		_start_file_download(str(asset["url"]), ProjectSettings.globalize_path(CACHE_DIR.path_join(str(asset["name"]))), "extract_uv")

	if _meta_handler.is_valid() && _meta_http.request_completed.is_connected(_meta_handler):
		_meta_http.request_completed.disconnect(_meta_handler)
	_meta_handler = on_meta
	_meta_http.request_completed.connect(on_meta, CONNECT_ONE_SHOT)
	var err : Error = _meta_http.request(UV_RELEASE_API, PackedStringArray(["User-Agent: GoZenKey-Module/1.0", "Accept: application/vnd.github+json"]))
	if err != OK:
		_meta_handler = Callable()
		_finish_setup(false, "Could not start HTTP request (error %d)." % err)


func _pick_uv_asset(assets : Array) -> Dictionary:
	var os_name : String = OS.get_name()
	var arch : String = Engine.get_architecture_name().to_lower()
	var tok : String = "aarch64" if (arch.contains("arm") || arch.contains("aarch64")) else "x86_64"
	var fallback : Dictionary = {}
	for item : Variant in assets:
		if !(item is Dictionary):
			continue
		var a : Dictionary = item as Dictionary
		var n : String = str(a.get("name", "")).to_lower()
		if n.ends_with(".sha256") || !n.contains(tok):
			continue
		var hit : Dictionary = { "name": str(a["name"]), "url": str(a["browser_download_url"]) }
		if os_name == "Linux" && n.ends_with(".tar.gz"):
			if n.contains("unknown-linux-musl"):
				return hit
			if n.contains("unknown-linux-gnu"):
				fallback = hit
		elif (os_name == "Windows" && n.ends_with(".zip") && n.contains("pc-windows-msvc")) \
				|| (os_name == "macOS" && n.ends_with(".tar.gz") && n.contains("apple-darwin")):
			return hit
	return fallback


func _start_file_download(url : String, target : String, action : String) -> void:
	_active_target = target
	_active_action = action
	_cleanup_partial(target + ".tmp")
	_http.download_file = target + ".tmp"
	var err : Error = _http.request(url, PackedStringArray(["User-Agent: GoZenKey-Module/1.0"]))
	if err != OK:
		_finish_setup(false, "Failed to start download (error %d)." % err)
		return
	_poll_timer.start()


func _run_install_pipeline() -> void:
	if _install_thread != null:
		if _install_thread.is_alive():
			_finish_setup(false, "A previous install is still finishing. Try again in a moment.")
			return
		if _install_thread.is_started():
			_install_thread.wait_to_finish()
		_install_thread = null

	var uv_bin : String = get_uv_path()
	var repo_dir : String = get_repo_dir()
	var venv_dir : String = ProjectSettings.globalize_path(VENV_DIR)
	var venv_py : String = venv_dir.path_join("Scripts/python.exe" if OS.get_name() == "Windows" else "bin/python")
	var need_venv : bool = !is_venv_ready()
	var need_weights : bool = !are_weights_ready()
	var custom_py : String = str(Settings.get_module_setting(MODULE_FOLDER, "custom_python_path", "")).strip_edges()
	var py_to_use : String = custom_py if (!custom_py.is_empty() && FileAccess.file_exists(custom_py)) else venv_py
	var backend : String = get_gpu_backend()
	var torch_label : String = get_gpu_backend_label()
	var torch_args : PackedStringArray = _build_torch_install_args(venv_py, backend)

	OS.set_environment("UV_PYTHON_INSTALL_DIR", ProjectSettings.globalize_path(BASE_USER_DIR.path_join("python")))
	OS.set_environment("UV_CACHE_DIR", ProjectSettings.globalize_path(BASE_USER_DIR.path_join("uv_cache")))

	_install_thread = Thread.new()
	_install_thread.start(func() -> void:
		var out : Array = []
		var run_step : Callable = func(label : String, pct : float, bin : String, args : PackedStringArray, step : String) -> bool:
			setup_status.emit.call_deferred(label)
			setup_progress.emit.call_deferred(pct)
			var code : int = _run_tracked(bin, args, out)
			if _cancel_requested:
				_finish_setup.call_deferred(false, "Setup cancelled.")
				return false
			if code != 0:
				var lines : PackedStringArray = "\n".join(out.map(func(v : Variant) -> String: return str(v))).strip_edges().split("\n", false)
				var tail : String = lines[lines.size() - 1] if !lines.is_empty() else "exit code %d" % code
				_finish_setup.call_deferred(false, "%s failed (%d): %s" % [step, code, tail.left(220)])
				return false
			return true

		if need_venv && py_to_use == venv_py:
			if uv_bin.is_empty():
				_finish_setup.call_deferred(false, "uv binary not found for venv creation.")
				return
			if !run_step.call("Step 3/4: Creating isolated Python 3.12 environment...", 24.0, uv_bin, PackedStringArray(["venv", "--python", "3.12", "--clear", venv_dir]), "uv venv"):
				return
			if !run_step.call("Step 3/4: Installing PyTorch (%s), this takes a few minutes..." % torch_label, 38.0, uv_bin, torch_args, "PyTorch install"):
				return
			var req_path : String = _prepare_https_requirements(repo_dir.path_join("requirements.txt"))
			if !run_step.call("Step 3/4: Installing CorridorKey 2.0 dependencies & ffmpeg...", 58.0, uv_bin, PackedStringArray(["pip", "install", "--python", venv_py, "-r", req_path, "imageio-ffmpeg"]), "requirements install"):
				return
			var marker : FileAccess = FileAccess.open(venv_dir.path_join(".deps_ready"), FileAccess.WRITE)
			if marker != null:
				marker.store_string(backend)
				marker.close()

		if need_weights:
			var dl : String = repo_dir.path_join("scripts/download_weights.py")
			if !run_step.call("Step 4/4: Downloading CorridorKey 2.0 & foundation weights (~5.5 GB)...", 72.0, py_to_use, PackedStringArray([dl, "--package_root", repo_dir]), "download_weights.py"):
				return

		if _cancel_requested:
			_finish_setup.call_deferred(false, "Setup cancelled.")
			return
		setup_progress.emit.call_deferred(100.0)
		_finish_setup.call_deferred(true, "CorridorKey 2.0 is installed and ready!")
	)


func _run_tracked(bin : String, args : PackedStringArray, out : Array) -> int:
	out.clear()
	if _cancel_requested:
		return -1
	var info : Dictionary = OS.execute_with_pipe(bin, args, false)
	if info.is_empty():
		out.append("could not start %s" % bin.get_file())
		return -1
	var pid : int = int(info["pid"])
	var stdio : FileAccess = info["stdio"] as FileAccess
	var stderr : FileAccess = info["stderr"] as FileAccess
	var std_tail := PackedByteArray()
	var err_tail := PackedByteArray()
	var exit_code : int = -1
	while true:
		std_tail = _drain_tail(stdio, std_tail)
		err_tail = _drain_tail(stderr, err_tail)
		if _cancel_requested:
			OS.kill(pid)
			break
		if !OS.is_process_running(pid):
			std_tail = _drain_tail(stdio, std_tail)
			err_tail = _drain_tail(stderr, err_tail)
			exit_code = OS.get_process_exit_code(pid)
			break
		OS.delay_msec(100)
	if stdio != null:
		stdio.close()
	if stderr != null:
		stderr.close()
	out.append(std_tail.get_string_from_utf8())
	out.append(err_tail.get_string_from_utf8())
	return exit_code


func _drain_tail(pipe : FileAccess, buf : PackedByteArray) -> PackedByteArray:
	if pipe == null:
		return buf
	while true:
		var chunk : PackedByteArray = pipe.get_buffer(16384)
		if chunk.is_empty():
			break
		buf.append_array(chunk)
		if chunk.size() < 16384:
			break
	if buf.size() <= 65536:
		return buf
	var start : int = buf.size() - 65536
	while start < buf.size() && (buf[start] & 0xC0) == 0x80:
		start += 1
	return buf.slice(start)


func _prepare_https_requirements(req_path : String) -> String:
	if !FileAccess.file_exists(req_path):
		return req_path
	var regex := RegEx.new()
	regex.compile("git\\+https://github\\.com/([^/]+/[^.@\\s]+)(?:\\.git)?@([^\\s]+)")
	var out_lines := PackedStringArray()
	for line : String in FileAccess.get_file_as_string(req_path).split("\n"):
		var m : RegExMatch = regex.search(line)
		out_lines.append(line.replace(m.get_string(0), "https://github.com/%s/archive/%s.zip" % [m.get_string(1), m.get_string(2)]) if m != null else line)
	var patched : String = ProjectSettings.globalize_path(CACHE_DIR.path_join("requirements_https.txt"))
	var f : FileAccess = FileAccess.open(patched, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(out_lines))
		f.close()
		return patched
	return req_path


func _extract_zip(zip_path : String, dest_dir : String, flat : bool) -> bool:
	var reader := ZIPReader.new()
	if reader.open(zip_path) != OK:
		return false
	var ok : bool = false
	for entry : String in reader.get_files():
		if entry.ends_with("/"):
			continue
		var slash : int = entry.find("/")
		var rel : String = entry.get_file() if flat else (entry.substr(slash + 1) if slash != -1 else entry)
		if rel.is_empty():
			continue
		var dest : String = dest_dir.path_join(rel)
		if !flat:
			DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
		var f : FileAccess = FileAccess.open(dest, FileAccess.WRITE)
		if f != null:
			f.store_buffer(reader.read_file(entry))
			f.close()
			if flat:
				_make_executable(dest)
			ok = true
	reader.close()
	return ok


func _remove_dir_recursive(path : String, keep : PackedStringArray = PackedStringArray()) -> int:
	if !DirAccess.dir_exists_absolute(path):
		return 0
	var dir : DirAccess = DirAccess.open(path)
	if dir == null:
		return 0
	var freed : int = 0
	dir.include_hidden = true
	dir.list_dir_begin()
	var entry : String = dir.get_next()
	while !entry.is_empty():
		if entry != "." && entry != ".." && !keep.has(entry):
			var full : String = path.path_join(entry)
			if dir.current_is_dir() && !dir.is_link(full):
				freed += _remove_dir_recursive(full)
			else:
				if !dir.is_link(full):
					var f : FileAccess = FileAccess.open(full, FileAccess.READ)
					if f != null:
						freed += f.get_length()
						f.close()
				DirAccess.remove_absolute(full)
		entry = dir.get_next()
	dir.list_dir_end()
	if keep.is_empty():
		DirAccess.remove_absolute(path)
	return freed


func _make_executable(path : String) -> void:
	if OS.get_name() != "Windows":
		var out : Array = []
		OS.execute("chmod", ["+x", path], out, true)


func _find_in_path(names : PackedStringArray) -> String:
	var is_win : bool = OS.get_name() == "Windows"
	var dirs : PackedStringArray = OS.get_environment("PATH").split(";" if is_win else ":", false)
	var extras : PackedStringArray = (
			PackedStringArray(["C:/Windows/System32", "C:/Program Files/NVIDIA Corporation/NVSMI"]) if is_win
			else PackedStringArray(["/usr/bin", "/usr/local/bin", "/opt/rocm/bin", "/run/host/usr/bin", "/run/host/usr/local/bin"]))
	for extra : String in extras:
		if !dirs.has(extra):
			dirs.append(extra)
	for d : String in dirs:
		var clean : String = d.strip_edges()
		if clean.is_empty():
			continue
		for n : String in names:
			if FileAccess.file_exists(clean.path_join(n)):
				return clean.path_join(n)
	return ""


func _cleanup_partial(path : String) -> void:
	if path.is_empty():
		return
	for p : String in [path, path + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


func _finish_setup(success : bool, message : String) -> void:
	if _install_thread != null && _install_thread.is_started():
		_install_thread.wait_to_finish()
		_install_thread = null
	_is_installing = false
	_active_target = ""
	_active_action = ""
	setup_finished.emit(success, message)
	status_changed.emit()


func _on_poll_progress() -> void:
	if !_is_installing:
		_poll_timer.stop()
		return
	var total : int = _http.get_body_size()
	if total <= 0:
		return
	var frac : float = clampf(float(_http.get_downloaded_bytes()) / float(total), 0.0, 1.0)
	setup_progress.emit((12.0 + frac * 10.0) if _active_action == "extract_repo" else (2.0 + frac * 8.0))


func _on_download_completed(result : int, code : int, _h : PackedStringArray, _b : PackedByteArray) -> void:
	_poll_timer.stop()
	if !_is_installing || _cancel_requested:
		return
	var target : String = _active_target
	var action : String = _active_action
	if result != HTTPRequest.RESULT_SUCCESS || code < 200 || code >= 300:
		_cleanup_partial(target)
		_finish_setup(false, "Download failed (HTTP %d)." % code)
		return
	if FileAccess.file_exists(target):
		DirAccess.remove_absolute(target)
	if DirAccess.rename_absolute(target + ".tmp", target) != OK:
		_cleanup_partial(target)
		_finish_setup(false, "Could not save downloaded file.")
		return

	if action == "extract_uv":
		var uv_dir : String = ProjectSettings.globalize_path(UV_BIN_DIR)
		DirAccess.make_dir_recursive_absolute(uv_dir)
		var out : Array = []
		var ok : bool = (OS.execute("tar", ["-xzf", target, "--strip-components=1", "-C", uv_dir], out, true) == 0) if target.to_lower().ends_with(".tar.gz") else _extract_zip(target, uv_dir, true)
		if FileAccess.file_exists(target):
			DirAccess.remove_absolute(target)
		var uv_bin : String = get_uv_path()
		if !ok || uv_bin.is_empty():
			_finish_setup(false, "Failed to extract uv archive.")
			return
		_make_executable(uv_bin)
		if !is_repo_ready():
			_start_repo_download()
			return
		_run_install_pipeline()
	elif action == "extract_repo":
		var repo_dir : String = ProjectSettings.globalize_path(REPO_DIR)
		_remove_dir_recursive(repo_dir)
		DirAccess.make_dir_recursive_absolute(repo_dir)
		var ok : bool = _extract_zip(target, repo_dir, false)
		if FileAccess.file_exists(target):
			DirAccess.remove_absolute(target)
		if !ok || !is_repo_ready():
			_finish_setup(false, "Failed to extract CorridorKey 2.0 repository archive.")
			return
		_run_install_pipeline()
