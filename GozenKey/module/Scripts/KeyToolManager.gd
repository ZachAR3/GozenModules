extends Node


# Constants

const MODULE_FOLDER : String = "gozen_key"
const BASE_USER_DIR : String = "user://gozen_key"
const BIN_DIR : String = "user://gozen_key/bin"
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

const PIPE_CHUNK_BYTES : int = 16384
const OUTPUT_TAIL_BYTES : int = 65536


# Signals

signal setup_started(label : String)
signal setup_status(message : String)
signal setup_progress(percent : float)
signal setup_finished(success : bool, message : String)
signal status_changed


# Public state

var gpu_name : String = ""
var gpu_vram_gb : float = 0.0
var gpu_vendor : String = "" # "cuda", "rocm", or ""
var has_supported_gpu : bool = false


# Internal variables

var _http : HTTPRequest = null
var _meta_http : HTTPRequest = null
var _poll_timer : Timer = null
var _install_thread : Thread = null
var _probe_thread : Thread = null

var _is_installing : bool = false
var _cancel_requested : bool = false
var _active_target_path : String = ""
var _active_post_action : String = ""
var _download_gen : int = 0
var _meta_handler : Callable = Callable()


# Godot functions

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
	# Make the install thread kill its running step so quitting GoZen doesn't wait for a multi-GB download
	_cancel_requested = true
	if _install_thread != null && _install_thread.is_started():
		_install_thread.wait_to_finish()
		_install_thread = null
	if _probe_thread != null && _probe_thread.is_started():
		_probe_thread.wait_to_finish()
		_probe_thread = null


# Public API

func ensure_dirs() -> void:
	for dir_path : String in [BASE_USER_DIR, BIN_DIR, UV_BIN_DIR, REPO_DIR, HINTS_DIR, CACHE_DIR]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_path))


func is_installing() -> bool:
	return _is_installing


func get_repo_dir() -> String:
	var custom : String = str(Settings.get_module_setting(MODULE_FOLDER, "custom_corridorkey_dir", "")).strip_edges()
	if !custom.is_empty() && DirAccess.dir_exists_absolute(custom):
		return custom
	return ProjectSettings.globalize_path(REPO_DIR)


func get_python_path() -> String:
	var custom : String = str(Settings.get_module_setting(MODULE_FOLDER, "custom_python_path", "")).strip_edges()
	if !custom.is_empty() && FileAccess.file_exists(custom):
		return custom

	var venv_abs : String = ProjectSettings.globalize_path(VENV_DIR)
	var rel : String = "Scripts/python.exe" if OS.get_name() == "Windows" else "bin/python"
	var venv_py : String = venv_abs.path_join(rel)
	return venv_py if FileAccess.file_exists(venv_py) else ""


func get_uv_path() -> String:
	var bin_name : String = "uv.exe" if OS.get_name() == "Windows" else "uv"
	var local_path : String = ProjectSettings.globalize_path(UV_BIN_DIR.path_join(bin_name))
	return local_path if FileAccess.file_exists(local_path) else ""


func get_ffmpeg_path() -> String:
	# Prefer bundled static ffmpeg from imageio-ffmpeg inside the venv (works in Steam Runtime)
	if !get_python_path().is_empty():
		return "auto"
	var bin_name : String = "ffmpeg.exe" if OS.get_name() == "Windows" else "ffmpeg"
	return _find_in_path(PackedStringArray([bin_name]))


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
	# Earlier versions wrote "ok" for CUDA installs
	if installed == "ok":
		installed = "cuda"
	return installed == get_gpu_backend()


func are_weights_ready() -> bool:
	var repo : String = get_repo_dir()
	var ck_weights : bool = (
			FileAccess.file_exists(repo.path_join("weights/corridorkey_v2.safetensors"))
			|| FileAccess.file_exists(repo.path_join("weights/corridorkey_v2.pt")))
	var stats_ok : bool = (
			FileAccess.file_exists(repo.path_join("weights/foundation_stats.safetensors"))
			|| FileAccess.file_exists(repo.path_join("weights/foundation_stats.pt")))
	var moge_ok : bool = FileAccess.file_exists(repo.path_join("vfms/moge/model.pt"))
	var rvm_ok : bool = FileAccess.file_exists(repo.path_join("vfms/rvm/pretrain_rvm_small16_256_204031069.npz"))
	var cradio_ok : bool = DirAccess.dir_exists_absolute(repo.path_join("vfms/cradio/C-RADIOv4-SO400M"))
	return ck_weights && stats_ok && moge_ok && rvm_ok && cradio_ok


func is_fully_ready() -> bool:
	return is_repo_ready() && is_venv_ready() && are_weights_ready()


func get_gpu_backend() -> String:
	if OS.get_name() == "macOS":
		return ""
	var pref : String = str(Settings.get_module_setting(MODULE_FOLDER, "gpu_backend", "auto")).to_lower()
	if pref == "cuda" || pref == "rocm":
		return pref
	return "rocm" if gpu_vendor == "rocm" else "cuda"


func get_rocm_gfx_override() -> String:
	return str(Settings.get_module_setting(MODULE_FOLDER, "rocm_gfx_override", "")).strip_edges()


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

	# Step 1: Static uv binary for isolated Python 3.12 venv creation
	if !is_venv_ready() && get_uv_path().is_empty():
		setup_status.emit("Step 1/4: Downloading uv (isolated Python manager)...")
		_resolve_uv_download()
		return

	# Step 2: CorridorKey 2.0 source zip via Godot HTTPRequest (no git/curl needed)
	if !is_repo_ready():
		_start_repo_download()
		return

	_run_install_pipeline()


func cancel_setup() -> void:
	if !_is_installing:
		return
	_cancel_requested = true
	_download_gen += 1
	_disconnect_meta_handler()
	_http.cancel_request()
	_meta_http.cancel_request()
	_poll_timer.stop()
	_cleanup_partial(_active_target_path)
	if _install_thread == null || !_install_thread.is_alive():
		_finish_setup(false, "Setup cancelled.")


func open_data_folder() -> void:
	ensure_dirs()
	OS.shell_open(ProjectSettings.globalize_path(BASE_USER_DIR))


func get_dir_size_mb(abs_path : String) -> float:
	return float(_calc_dir_bytes(abs_path)) / (1024.0 * 1024.0)


func clean_job_cache() -> float:
	var freed : float = 0.0
	for rel : String in ["user://gozen_key/jobs", CACHE_DIR]:
		var abs_p : String = ProjectSettings.globalize_path(rel)
		freed += get_dir_size_mb(abs_p)
		_remove_dir_recursive(abs_p)
		DirAccess.make_dir_recursive_absolute(abs_p)
	status_changed.emit()
	return freed


func delete_model_weights() -> float:
	var repo : String = get_repo_dir()
	var freed : float = 0.0
	for sub : String in ["weights", "vfms"]:
		var abs_p : String = repo.path_join(sub)
		freed += get_dir_size_mb(abs_p)
		_remove_dir_recursive(abs_p)
	status_changed.emit()
	return freed


func uninstall_all_runtime() -> float:
	# Keep fallback hints/ and output/ (used by unsaved projects): the confirm dialog promises they survive
	var base : String = ProjectSettings.globalize_path(BASE_USER_DIR)
	var keep : PackedStringArray = PackedStringArray(["hints", "output"])
	var entries : Array[Dictionary] = []
	var dir : DirAccess = DirAccess.open(base)
	if dir != null:
		dir.include_hidden = true
		dir.list_dir_begin()
		var entry : String = dir.get_next()
		while entry != "":
			if entry != "." && entry != ".." && !keep.has(entry):
				entries.append({ "path": base.path_join(entry), "is_dir": dir.current_is_dir() && !dir.is_link(base.path_join(entry)) })
			entry = dir.get_next()
		dir.list_dir_end()

	var freed : float = 0.0
	for item : Dictionary in entries:
		var full : String = str(item["path"])
		if bool(item["is_dir"]):
			freed += get_dir_size_mb(full)
			_remove_dir_recursive(full)
		else:
			var f : FileAccess = FileAccess.open(full, FileAccess.READ)
			if f != null:
				freed += float(f.get_length()) / (1024.0 * 1024.0)
				f.close()
			DirAccess.remove_absolute(full)
	ensure_dirs()
	status_changed.emit()
	return freed


func _calc_dir_bytes(path : String) -> int:
	if !DirAccess.dir_exists_absolute(path):
		return 0
	var total : int = 0
	var dir : DirAccess = DirAccess.open(path)
	if dir == null:
		return 0
	dir.include_hidden = true
	dir.list_dir_begin()
	var entry : String = dir.get_next()
	while entry != "":
		if entry != "." && entry != "..":
			var full : String = path.path_join(entry)
			if dir.is_link(full):
				pass # Don't follow symlinks (venv lib64 -> lib would be counted twice)
			elif dir.current_is_dir():
				total += _calc_dir_bytes(full)
			else:
				var f : FileAccess = FileAccess.open(full, FileAccess.READ)
				if f != null:
					total += f.get_length()
					f.close()
		entry = dir.get_next()
	dir.list_dir_end()
	return total


# Internal functions

func _probe_gpu() -> void:
	var adapter : String = RenderingServer.get_video_adapter_name().strip_edges()
	var os_name : String = OS.get_name()

	if os_name == "macOS":
		_apply_gpu_probe("macOS is not supported (CUDA or ROCm GPU required)", 0.0, "", false)
		return

	# Set a quick initial value from Godot's adapter so UI isn't blank while CLI probes run
	if adapter.to_lower().contains("nvidia"):
		gpu_name = adapter
		gpu_vendor = "cuda"
		has_supported_gpu = true
	else:
		gpu_name = adapter if !adapter.is_empty() else "Detecting GPU..."

	if _probe_thread != null && _probe_thread.is_started():
		_probe_thread.wait_to_finish()
	_probe_thread = Thread.new()
	_probe_thread.start(func() -> void:
		var smi_names := PackedStringArray(["nvidia-smi.exe"] if os_name == "Windows" else ["nvidia-smi"])
		var smi : String = _find_in_path(smi_names)
		if !smi.is_empty():
			var out : Array = []
			var code : int = OS.execute(smi, ["--query-gpu=name,memory.total", "--format=csv,noheader,nounits"], out, false)
			if code == 0 && !out.is_empty():
				var line : String = str(out[0]).strip_edges().split("\n")[0]
				var parts : PackedStringArray = line.split(",")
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
			if os_name == "Linux":
				var rocm : Dictionary = _probe_linux_rocm()
				if bool(rocm["ok"]):
					_on_gpu_probe_done.call_deferred(adapter, float(rocm["vram_gb"]), "rocm", true)
					return

		var msg : String = "No NVIDIA/AMD ROCm GPU detected" if adapter.is_empty() else "%s (CUDA or ROCm GPU required)" % adapter
		_on_gpu_probe_done.call_deferred(msg, 0.0, "", false)
	)


func _on_gpu_probe_done(name_str : String, vram_gb : float, vendor : String, supported : bool) -> void:
	if _probe_thread != null && _probe_thread.is_started():
		_probe_thread.wait_to_finish()
		_probe_thread = null
	_apply_gpu_probe(name_str, vram_gb, vendor, supported)


func _apply_gpu_probe(name_str : String, vram_gb : float, vendor : String, supported : bool) -> void:
	gpu_name = name_str
	gpu_vram_gb = vram_gb
	gpu_vendor = vendor
	has_supported_gpu = supported
	status_changed.emit()


func _is_supported_amd_adapter(adapter : String) -> bool:
	var lower : String = adapter.to_lower()
	if !lower.contains("amd") && !lower.contains("radeon"):
		return false
	var os_name : String = OS.get_name()
	if os_name == "Windows":
		# Official AMD Windows ROCm wheels support RX 7000 / RX 9000 / PRO W7000
		for token : String in ["rx 7", "rx 9", "w7"]:
			if lower.contains(token):
				return true
		return false
	if os_name == "Linux":
		# Officially supported Linux ROCm discrete GPUs (older cards can opt in via Module Settings)
		for token : String in ["rx 68", "rx 69", "w68", "w69", "rx 7", "w7", "rx 9", "instinct"]:
			if lower.contains(token):
				return true
		return false
	return false


func _probe_linux_rocm() -> Dictionary:
	var smi : String = _find_in_path(PackedStringArray(["rocm-smi"]))
	if !smi.is_empty():
		var out : Array = []
		if OS.execute(smi, ["--showmeminfo", "vram", "--csv"], out, false) == 0 && !out.is_empty():
			var max_bytes : int = 0
			for raw_line : String in str(out[0]).split("\n", false):
				var line : String = raw_line.strip_edges()
				if !line.begins_with("card"): continue
				var parts : PackedStringArray = line.split(",")
				if parts.size() >= 2 && parts[1].strip_edges().is_valid_int():
					max_bytes = maxi(max_bytes, int(parts[1].strip_edges()))
			if max_bytes > 0:
				return { "ok": true, "vram_gb": float(max_bytes) / (1024.0 * 1024.0 * 1024.0) }

	var info : String = _find_in_path(PackedStringArray(["rocminfo"]))
	if !info.is_empty():
		var out : Array = []
		if OS.execute(info, [], out, false) == 0:
			return { "ok": true, "vram_gb": 0.0 }

	return { "ok": false, "vram_gb": 0.0 }


func _build_torch_install_args(venv_py : String, backend : String) -> PackedStringArray:
	var args := PackedStringArray(["pip", "install", "--python", venv_py])
	if backend == "rocm" && OS.get_name() == "Windows":
		args.append("--no-cache")
		for wheel : String in TORCH_ROCM_WIN_WHEELS:
			args.append(TORCH_ROCM_WIN_BASE + wheel)
		return args

	var index_url : String = TORCH_ROCM_LINUX_INDEX if backend == "rocm" else TORCH_CUDA_INDEX
	args.append_array(PackedStringArray(["torch", "torchvision", "--index-url", index_url]))
	return args


func _start_repo_download() -> void:
	# Never download over a user-provided folder: extraction wipes the target directory first
	if get_repo_dir() != ProjectSettings.globalize_path(REPO_DIR):
		_finish_setup(false, "Custom CorridorKey 2.0 folder '%s' is missing infer.py or corridorkey/runtime.py. Fix or clear it in Module Settings." % get_repo_dir())
		return
	setup_status.emit("Step 2/4: Downloading CorridorKey 2.0 source...")
	setup_progress.emit(12.0)
	var zip_target : String = ProjectSettings.globalize_path(CACHE_DIR.path_join("corridorkey_master.zip"))
	_start_file_download(CORRIDORKEY_ZIP_URL, zip_target, "extract_repo")


func _resolve_uv_download() -> void:
	var headers := PackedStringArray([
		"User-Agent: GoZenKey-Module/1.0",
		"Accept: application/vnd.github+json",
	])
	var gen : int = _download_gen
	var on_meta : Callable = func(result : int, code : int, _resp_headers : PackedStringArray, body : PackedByteArray) -> void:
		if gen != _download_gen:
			return
		_meta_handler = Callable()
		if result != HTTPRequest.RESULT_SUCCESS || code < 200 || code >= 300:
			_finish_setup(false, "Failed to look up uv release (HTTP %d)." % code)
			return

		var parsed : Variant = JSON.parse_string(body.get_string_from_utf8())
		var asset : Dictionary = {}
		if parsed is Dictionary:
			var assets : Variant = (parsed as Dictionary).get("assets", [])
			if assets is Array:
				asset = _pick_uv_asset(assets as Array)

		if asset.is_empty():
			_finish_setup(false, "No uv release found for %s (%s). Set a custom Python path in Module Settings." % [OS.get_name(), Engine.get_architecture_name()])
			return

		var target : String = ProjectSettings.globalize_path(CACHE_DIR.path_join(str(asset["name"])))
		_start_file_download(str(asset["url"]), target, "extract_uv")

	_disconnect_meta_handler()
	_meta_handler = on_meta
	_meta_http.request_completed.connect(on_meta, CONNECT_ONE_SHOT)
	var err : Error = _meta_http.request(UV_RELEASE_API, headers)
	if err != OK:
		_disconnect_meta_handler()
		_finish_setup(false, "Could not start HTTP request (error %d)." % err)


func _pick_uv_asset(assets : Array) -> Dictionary:
	var os_name : String = OS.get_name()
	var arch : String = Engine.get_architecture_name().to_lower()
	var arch_token : String = "aarch64" if (arch.contains("arm") || arch.contains("aarch64")) else "x86_64"
	var linux_fallback : Dictionary = {}
	for item : Variant in assets:
		if !(item is Dictionary): continue
		var asset : Dictionary = item as Dictionary
		var n : String = str(asset.get("name", "")).to_lower()
		if n.ends_with(".sha256") || !n.contains(arch_token): continue
		if os_name == "Linux" && n.ends_with(".tar.gz"):
			# Prefer musl (fully static, works inside Steam Runtime / sandboxes)
			if n.contains("unknown-linux-musl"):
				return { "name": str(asset["name"]), "url": str(asset["browser_download_url"]) }
			if n.contains("unknown-linux-gnu"):
				linux_fallback = { "name": str(asset["name"]), "url": str(asset["browser_download_url"]) }
		if os_name == "Windows" && n.ends_with(".zip") && n.contains("pc-windows-msvc"):
			return { "name": str(asset["name"]), "url": str(asset["browser_download_url"]) }
		if os_name == "macOS" && n.ends_with(".tar.gz") && n.contains("apple-darwin"):
			return { "name": str(asset["name"]), "url": str(asset["browser_download_url"]) }
	return linux_fallback


func _start_file_download(url : String, target_path : String, post_action : String) -> void:
	_active_target_path = target_path
	_active_post_action = post_action

	var tmp_path : String = target_path + ".tmp"
	_cleanup_partial(tmp_path)
	_http.download_file = tmp_path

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
	var is_win : bool = OS.get_name() == "Windows"
	var venv_py : String = venv_dir.path_join("Scripts/python.exe" if is_win else "bin/python")
	var need_venv : bool = !is_venv_ready()
	var need_weights : bool = !are_weights_ready()
	var custom_py : String = str(Settings.get_module_setting(MODULE_FOLDER, "custom_python_path", "")).strip_edges()
	var py_to_use : String = custom_py if (!custom_py.is_empty() && FileAccess.file_exists(custom_py)) else venv_py
	var gpu_backend : String = get_gpu_backend()
	var torch_label : String = "ROCm" if gpu_backend == "rocm" else "CUDA"
	var torch_args : PackedStringArray = _build_torch_install_args(venv_py, gpu_backend)

	# Keep uv's managed Python and wheel cache inside the module folder so Uninstall really removes them
	OS.set_environment("UV_PYTHON_INSTALL_DIR", ProjectSettings.globalize_path(BASE_USER_DIR.path_join("python")))
	OS.set_environment("UV_CACHE_DIR", ProjectSettings.globalize_path(BASE_USER_DIR.path_join("uv_cache")))

	_install_thread = Thread.new()
	_install_thread.start(func() -> void:
		# Every step runs through _run_tracked, so Cancel / quitting GoZen kills it within ~0.1 s
		var out : Array = []

		# Step 3: Isolated Python 3.12 venv + PyTorch (CUDA or ROCm) + requirements + bundled static ffmpeg
		# (also when a custom Python path is set but doesn't exist, since py_to_use then falls back to the venv)
		if need_venv && py_to_use == venv_py:
			if uv_bin.is_empty():
				_finish_setup.call_deferred(false, "uv binary not found for venv creation.")
				return

			setup_status.emit.call_deferred("Step 3/4: Creating isolated Python 3.12 environment...")
			setup_progress.emit.call_deferred(24.0)
			var code_venv : int = _run_tracked(uv_bin, PackedStringArray(["venv", "--python", "3.12", "--clear", venv_dir]), out)
			if _cancel_requested:
				_finish_setup.call_deferred(false, "Setup cancelled.")
				return
			if code_venv != 0:
				_finish_setup.call_deferred(false, _format_err("uv venv", out, code_venv))
				return

			setup_status.emit.call_deferred("Step 3/4: Installing PyTorch (%s), this takes a few minutes..." % torch_label)
			setup_progress.emit.call_deferred(38.0)
			var code_torch : int = _run_tracked(uv_bin, torch_args, out)
			if _cancel_requested:
				_finish_setup.call_deferred(false, "Setup cancelled.")
				return
			if code_torch != 0:
				_finish_setup.call_deferred(false, _format_err("PyTorch install", out, code_torch))
				return

			setup_status.emit.call_deferred("Step 3/4: Installing CorridorKey 2.0 dependencies & ffmpeg...")
			setup_progress.emit.call_deferred(58.0)
			var req_path : String = _prepare_https_requirements(repo_dir.path_join("requirements.txt"))
			var code_reqs : int = _run_tracked(uv_bin, PackedStringArray([
				"pip", "install", "--python", venv_py, "-r", req_path, "imageio-ffmpeg",
			]), out)
			if _cancel_requested:
				_finish_setup.call_deferred(false, "Setup cancelled.")
				return
			if code_reqs != 0:
				_finish_setup.call_deferred(false, _format_err("requirements install", out, code_reqs))
				return

			var marker : FileAccess = FileAccess.open(venv_dir.path_join(".deps_ready"), FileAccess.WRITE)
			if marker != null:
				marker.store_string(gpu_backend)
				marker.close()

		# Step 4: CorridorKey 2.0 + foundation model weights (~5.5 GB total)
		if need_weights:
			setup_status.emit.call_deferred("Step 4/4: Downloading CorridorKey 2.0 & foundation weights (~5.5 GB)...")
			setup_progress.emit.call_deferred(72.0)
			var dl_script : String = repo_dir.path_join("scripts/download_weights.py")
			var code_w : int = _run_tracked(py_to_use, PackedStringArray([dl_script, "--package_root", repo_dir]), out)
			if _cancel_requested:
				_finish_setup.call_deferred(false, "Setup cancelled.")
				return
			if code_w != 0:
				_finish_setup.call_deferred(false, _format_err("download_weights.py", out, code_w))
				return

		if _cancel_requested:
			_finish_setup.call_deferred(false, "Setup cancelled.")
			return
		setup_progress.emit.call_deferred(100.0)
		_finish_setup.call_deferred(true, "CorridorKey 2.0 is installed and ready!")
	)


func _run_tracked(bin : String, args : PackedStringArray, out : Array) -> int:
	# Install-thread helper: runs a step as a killable child process instead of a blocking OS.execute,
	# so Cancel and quitting GoZen stop it. Fills out with [stdout tail, stderr tail]; returns -1 if killed.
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
		# Keep draining both pipes so a chatty pip/uv never blocks on a full pipe
		std_tail = _keep_tail(std_tail, _drain_pipe(stdio))
		err_tail = _keep_tail(err_tail, _drain_pipe(stderr))
		if _cancel_requested:
			OS.kill(pid) # Also reaps the child, so don't query its status afterwards
			break
		if !OS.is_process_running(pid):
			std_tail = _keep_tail(std_tail, _drain_pipe(stdio))
			err_tail = _keep_tail(err_tail, _drain_pipe(stderr))
			exit_code = OS.get_process_exit_code(pid)
			break
		OS.delay_msec(100)

	if stdio != null: stdio.close()
	if stderr != null: stderr.close()
	out.append(std_tail.get_string_from_utf8())
	out.append(err_tail.get_string_from_utf8())
	return exit_code


func _drain_pipe(pipe : FileAccess) -> PackedByteArray:
	var result := PackedByteArray()
	if pipe == null:
		return result
	while true:
		var chunk : PackedByteArray = pipe.get_buffer(PIPE_CHUNK_BYTES)
		if chunk.is_empty():
			break
		result.append_array(chunk)
		if chunk.size() < PIPE_CHUNK_BYTES:
			break
	return result


func _keep_tail(buffer : PackedByteArray, chunk : PackedByteArray) -> PackedByteArray:
	# Only the end of the output is used (for error messages), so cap memory use
	if chunk.is_empty():
		return buffer
	buffer.append_array(chunk)
	if buffer.size() <= OUTPUT_TAIL_BYTES:
		return buffer
	var start : int = buffer.size() - OUTPUT_TAIL_BYTES
	while start < buffer.size() && (buffer[start] & 0xC0) == 0x80:
		start += 1 # Don't start inside a UTF-8 sequence
	return buffer.slice(start)


func _prepare_https_requirements(req_path : String) -> String:
	# Rewrite git+https://github.com/Owner/Repo.git@ref to direct HTTPS zip so uv never needs git
	if !FileAccess.file_exists(req_path):
		return req_path
	var lines : PackedStringArray = FileAccess.get_file_as_string(req_path).split("\n")
	var out_lines := PackedStringArray()
	var regex := RegEx.new()
	regex.compile("git\\+https://github\\.com/([^/]+/[^.@\\s]+)(?:\\.git)?@([^\\s]+)")
	for line : String in lines:
		var m : RegExMatch = regex.search(line)
		if m != null:
			var zip_url : String = "https://github.com/%s/archive/%s.zip" % [m.get_string(1), m.get_string(2)]
			out_lines.append(line.replace(m.get_string(0), zip_url))
		else:
			out_lines.append(line)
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

	var extracted : bool = false
	for entry : String in reader.get_files():
		if entry.ends_with("/"): continue
		var rel : String = entry.get_file() if flat else ""
		if !flat:
			var slash : int = entry.find("/")
			rel = entry.substr(slash + 1) if slash != -1 else entry
		if rel.is_empty(): continue

		var dest : String = dest_dir.path_join(rel)
		if !flat:
			DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
		var f : FileAccess = FileAccess.open(dest, FileAccess.WRITE)
		if f != null:
			f.store_buffer(reader.read_file(entry))
			f.close()
			if flat:
				_make_executable(dest)
			extracted = true
	reader.close()
	return extracted


func _extract_uv_archive(archive_path : String, dest_dir : String) -> bool:
	DirAccess.make_dir_recursive_absolute(dest_dir)
	var lower : String = archive_path.to_lower()
	var ok : bool = false

	if lower.ends_with(".tar.gz"):
		var out : Array = []
		ok = OS.execute("tar", ["-xzf", archive_path, "--strip-components=1", "-C", dest_dir], out, true) == 0
	elif lower.ends_with(".zip"):
		ok = _extract_zip(archive_path, dest_dir, true)

	if FileAccess.file_exists(archive_path):
		DirAccess.remove_absolute(archive_path)
	return ok


func _remove_dir_recursive(path : String) -> void:
	if !DirAccess.dir_exists_absolute(path):
		return
	var dir : DirAccess = DirAccess.open(path)
	if dir == null:
		return
	# Hidden entries (.deps_ready, .cache/, .gitignore) must go too or the folder can't be removed
	dir.include_hidden = true
	dir.list_dir_begin()
	var entry : String = dir.get_next()
	while entry != "":
		if entry != "." && entry != "..":
			var full : String = path.path_join(entry)
			if dir.current_is_dir() && !dir.is_link(full):
				_remove_dir_recursive(full)
			else:
				# Symlinks are unlinked, never followed into their target
				DirAccess.remove_absolute(full)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _make_executable(path : String) -> void:
	if OS.get_name() != "Windows":
		var out : Array = []
		OS.execute("chmod", ["+x", path], out, true)


func _find_in_path(names : PackedStringArray) -> String:
	var is_win : bool = OS.get_name() == "Windows"
	var sep : String = ";" if is_win else ":"
	var dirs : PackedStringArray = OS.get_environment("PATH").split(sep, false)
	var extras : PackedStringArray = (
			PackedStringArray(["C:/Windows/System32", "C:/Program Files/NVIDIA Corporation/NVSMI"])
			if is_win
			else PackedStringArray(["/usr/bin", "/usr/local/bin", "/opt/rocm/bin", "/run/host/usr/bin", "/run/host/usr/local/bin"]))
	for extra : String in extras:
		if !dirs.has(extra):
			dirs.append(extra)

	for dir_path : String in dirs:
		var clean_dir : String = dir_path.strip_edges()
		if clean_dir.is_empty(): continue
		for bin_name : String in names:
			var candidate : String = clean_dir.path_join(bin_name)
			if FileAccess.file_exists(candidate):
				return candidate
	return ""


func _disconnect_meta_handler() -> void:
	if _meta_handler.is_valid() && _meta_http.request_completed.is_connected(_meta_handler):
		_meta_http.request_completed.disconnect(_meta_handler)
	_meta_handler = Callable()


func _cleanup_partial(path : String) -> void:
	if path.is_empty():
		return
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if FileAccess.file_exists(path + ".tmp"):
		DirAccess.remove_absolute(path + ".tmp")


func _format_err(step : String, output : Array, exit_code : int) -> String:
	var text : String = "\n".join(output.map(func(v : Variant) -> String: return str(v))).strip_edges()
	var lines : PackedStringArray = text.split("\n", false)
	var tail : String = lines[lines.size() - 1] if !lines.is_empty() else "exit code %d" % exit_code
	return "%s failed (%d): %s" % [step, exit_code, tail.left(220)]


func _finish_setup(success : bool, message : String) -> void:
	if _install_thread != null && _install_thread.is_started():
		_install_thread.wait_to_finish()
		_install_thread = null
	_is_installing = false
	_active_target_path = ""
	_active_post_action = ""
	setup_finished.emit(success, message)
	status_changed.emit()


# Signal functions

func _on_poll_progress() -> void:
	if !_is_installing:
		_poll_timer.stop()
		return
	var total : int = _http.get_body_size()
	var dl : int = _http.get_downloaded_bytes()
	if total <= 0:
		return
	var frac : float = clampf(float(dl) / float(total), 0.0, 1.0)
	if _active_post_action == "extract_repo":
		setup_progress.emit(12.0 + frac * 10.0)
	else:
		setup_progress.emit(2.0 + frac * 8.0)


func _on_download_completed(result : int, response_code : int, _headers : PackedStringArray, _body : PackedByteArray) -> void:
	_poll_timer.stop()
	if !_is_installing || _cancel_requested:
		return

	var target : String = _active_target_path
	var post_action : String = _active_post_action
	var tmp_path : String = target + ".tmp"

	if result != HTTPRequest.RESULT_SUCCESS || response_code < 200 || response_code >= 300:
		_cleanup_partial(target)
		_finish_setup(false, "Download failed (HTTP %d)." % response_code)
		return

	if FileAccess.file_exists(target):
		DirAccess.remove_absolute(target)
	if DirAccess.rename_absolute(tmp_path, target) != OK:
		_cleanup_partial(target)
		_finish_setup(false, "Could not save downloaded file.")
		return

	if post_action == "extract_uv":
		var uv_dir : String = ProjectSettings.globalize_path(UV_BIN_DIR)
		if !_extract_uv_archive(target, uv_dir):
			_finish_setup(false, "Failed to extract uv archive.")
			return
		var uv_bin : String = get_uv_path()
		if uv_bin.is_empty():
			_finish_setup(false, "uv binary was not found after extraction.")
			return
		_make_executable(uv_bin)
		if !is_repo_ready():
			_start_repo_download()
			return
		_run_install_pipeline()
	elif post_action == "extract_repo":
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
