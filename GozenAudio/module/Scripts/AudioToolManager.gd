extends Node


# Constants

const MODULE_FOLDER : String = "gozen_audio"
const BASE_USER_DIR : String = "user://gozen_audio"
const BIN_DIR : String = "user://gozen_audio/bin"
const WHISPER_BIN_DIR : String = "user://gozen_audio/bin/whisper"
const UV_BIN_DIR : String = "user://gozen_audio/bin/uv"
const DEMUCS_DIR : String = "user://gozen_audio/demucs"
const MODELS_DIR : String = "user://gozen_audio/models"
const CACHE_DIR : String = "user://gozen_audio/cache"

const DEEPFILTER_RELEASE_API : String = "https://api.github.com/repos/Rikorose/DeepFilterNet/releases/latest"
const WHISPER_RELEASES_API : String = "https://api.github.com/repos/ggml-org/whisper.cpp/releases?per_page=10"
const UV_RELEASE_API : String = "https://api.github.com/repos/astral-sh/uv/releases/latest"
const TORCH_ROCM_LINUX_INDEX : String = "https://download.pytorch.org/whl/rocm6.4"

# Keys are saved in settings, keep them stable
const WHISPER_MODELS : Dictionary = {
	"medium_en": {
		"label": "Base (English, ~142 MB, Recommended)",
		"description": "Recommended: Best balance of speed and accuracy for English voiceovers.",
		"filename": "ggml-base.en.bin",
		"url": "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin",
	},
	"small_en": {
		"label": "Tiny (English, ~75 MB, Fastest)",
		"description": "Fastest and smallest model. Good for quick drafts or slower CPUs, lower accuracy.",
		"filename": "ggml-tiny.en.bin",
		"url": "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.en.bin",
	},
	"large_en": {
		"label": "Small (English, ~466 MB, Most Accurate)",
		"description": "Best English accuracy for technical terms (code/math/game dev), slower on CPU.",
		"filename": "ggml-small.en.bin",
		"url": "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en.bin",
	},
	"medium": {
		"label": "Base (Multilingual, ~142 MB)",
		"description": "Balanced speed and accuracy for non-English audio (set language to 'auto').",
		"filename": "ggml-base.bin",
		"url": "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin",
	},
	"small": {
		"label": "Tiny (Multilingual, ~75 MB, Fastest)",
		"description": "Fastest multilingual model with lower accuracy.",
		"filename": "ggml-tiny.bin",
		"url": "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.bin",
	},
	"large": {
		"label": "Small (Multilingual, ~466 MB, Most Accurate)",
		"description": "Highest multilingual accuracy, slower on CPU.",
		"filename": "ggml-small.bin",
		"url": "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.bin",
	},
}


# Signals

signal download_started(item_name : String)
signal download_progress(item_name : String, downloaded_bytes : int, total_bytes : int)
signal download_status(message : String)
signal download_finished(item_name : String, success : bool, message : String)
signal status_changed


# Internal variables

var _http : HTTPRequest = null
var _meta_http : HTTPRequest = null
var _poll_timer : Timer = null
var _install_thread : Thread = null
var _probe_thread : Thread = null

var _active_download : String = ""
var _active_target_path : String = ""
var _active_post_action : String = ""
var _download_gen : int = 0
var _meta_handler : Callable = Callable()
var _auto_rocm : bool = false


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
	_poll_timer.wait_time = 0.15
	_poll_timer.timeout.connect(_on_poll_progress)
	add_child(_poll_timer)

	_probe_auto_rocm()


func _exit_tree() -> void:
	if _install_thread != null && _install_thread.is_started():
		_install_thread.wait_to_finish()
		_install_thread = null
	if _probe_thread != null && _probe_thread.is_started():
		_probe_thread.wait_to_finish()
		_probe_thread = null


# Public API

func ensure_dirs() -> void:
	for dir_path : String in [BIN_DIR, WHISPER_BIN_DIR, UV_BIN_DIR, DEMUCS_DIR, MODELS_DIR, CACHE_DIR]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_path))


func get_use_system_binaries() -> bool:
	return bool(Settings.get_module_setting(MODULE_FOLDER, "use_system_binaries", false))


func set_use_system_binaries(enabled : bool) -> void:
	Settings.set_module_setting(MODULE_FOLDER, "use_system_binaries", enabled)
	status_changed.emit()


func is_downloading() -> bool:
	return !_active_download.is_empty()


func cancel_download() -> void:
	if _active_download.is_empty():
		return
	var cancelled : String = _active_download
	_download_gen += 1
	_disconnect_meta_handler()
	_http.cancel_request()
	_meta_http.cancel_request()
	_poll_timer.stop()
	_cleanup_partial(_active_target_path)
	_clear_download_state()
	download_finished.emit(cancelled, false, "Download cancelled.")
	status_changed.emit()


func get_deepfilter_path() -> String:
	var names : PackedStringArray = PackedStringArray(["deep-filter.exe"] if OS.get_name() == "Windows" else ["deep-filter"])
	return _locate_binary("custom_deepfilter_path", [BIN_DIR], names)


func get_whisper_cli_path() -> String:
	var names : PackedStringArray = (
			PackedStringArray(["whisper-cli.exe", "main.exe", "whisper.exe"])
			if OS.get_name() == "Windows"
			else PackedStringArray(["whisper-cli", "main", "whisper-cpp", "whisper"]))
	return _locate_binary("custom_whisper_path", [WHISPER_BIN_DIR, BIN_DIR], names)


func get_demucs_path() -> String:
	var names : PackedStringArray = (
			PackedStringArray(["demucs.exe", "demucs.cpp.exe"])
			if OS.get_name() == "Windows"
			else PackedStringArray(["demucs", "demucs.cpp"]))
	return _locate_binary("custom_demucs_path", [DEMUCS_DIR.path_join("bin"), BIN_DIR], names)


func get_uv_path() -> String:
	var bin_name : String = "uv.exe" if OS.get_name() == "Windows" else "uv"
	var local_path : String = ProjectSettings.globalize_path(UV_BIN_DIR.path_join(bin_name))
	return local_path if FileAccess.file_exists(local_path) else ""


func get_whisper_model_path(model_id : String) -> String:
	if !WHISPER_MODELS.has(model_id):
		return ""
	return ProjectSettings.globalize_path(MODELS_DIR.path_join(str(WHISPER_MODELS[model_id]["filename"])))


func has_whisper_model(model_id : String) -> bool:
	var path : String = get_whisper_model_path(model_id)
	if path.is_empty() || !FileAccess.file_exists(path):
		return false
	var f : FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var valid : bool = f.get_length() > 1024 * 1024
	f.close()
	return valid


func download_whisper_model(model_id : String) -> void:
	if !_begin_download("Whisper %s" % model_id):
		return
	if !WHISPER_MODELS.has(model_id):
		_fail_download("Unknown Whisper model '%s'." % model_id)
		return
	_start_file_download(str(WHISPER_MODELS[model_id]["url"]), get_whisper_model_path(model_id), "")


func download_deepfilter() -> void:
	if _begin_download("DeepFilterNet"):
		_resolve_github_release(DEEPFILTER_RELEASE_API, false, _pick_deepfilter_asset, "deep-filter", "")


func download_whisper_cli() -> void:
	if _begin_download("whisper.cpp CLI"):
		_resolve_github_release(WHISPER_RELEASES_API, true, _pick_whisper_asset, "whisper-cli", "extract_whisper")


func download_demucs() -> void:
	if !_begin_download("Demucs (Isolated)"):
		return
	var uv_bin : String = get_uv_path()
	if !uv_bin.is_empty():
		_run_uv_demucs_install(uv_bin)
		return
	_resolve_github_release(UV_RELEASE_API, false, _pick_uv_asset, "uv", "install_demucs")


func open_models_folder() -> void:
	ensure_dirs()
	OS.shell_open(ProjectSettings.globalize_path(BASE_USER_DIR))


func use_rocm_for_demucs() -> bool:
	if OS.get_name() != "Linux":
		return false
	var pref : String = str(Settings.get_module_setting(MODULE_FOLDER, "demucs_gpu_backend", "auto")).to_lower()
	if pref == "rocm":
		return true
	if pref == "default":
		return false
	return _auto_rocm


func get_demucs_installed_backend() -> String:
	var marker : String = ProjectSettings.globalize_path(DEMUCS_DIR).path_join(".backend")
	if !FileAccess.file_exists(marker):
		return "default"
	var val : String = FileAccess.get_file_as_string(marker).strip_edges().to_lower()
	return "rocm" if val == "rocm" else "default"


func is_demucs_backend_mismatch() -> bool:
	var path : String = get_demucs_path()
	if path.is_empty():
		return false
	var isolated : String = ProjectSettings.globalize_path(DEMUCS_DIR)
	if !path.begins_with(isolated):
		return false
	var wanted : String = "rocm" if use_rocm_for_demucs() else "default"
	return get_demucs_installed_backend() != wanted


# Internal functions

func _locate_binary(setting_key : String, local_dirs : Array[String], names : PackedStringArray) -> String:
	var custom : String = str(Settings.get_module_setting(MODULE_FOLDER, setting_key, "")).strip_edges()
	if !custom.is_empty() && FileAccess.file_exists(custom):
		return custom

	for dir_path : String in local_dirs:
		for bin_name : String in names:
			var full : String = ProjectSettings.globalize_path(dir_path.path_join(bin_name))
			if FileAccess.file_exists(full):
				return full

	if get_use_system_binaries():
		return _find_in_path(names)
	return ""


func _begin_download(label : String) -> bool:
	if is_downloading():
		NotificationManager.warning("GoZen Audio: A download is already in progress.")
		return false
	ensure_dirs()
	_download_gen += 1
	_active_download = label
	download_started.emit(label)
	return true


func _disconnect_meta_handler() -> void:
	if _meta_handler.is_valid() && _meta_http.request_completed.is_connected(_meta_handler):
		_meta_http.request_completed.disconnect(_meta_handler)
	_meta_handler = Callable()


func _clear_download_state() -> void:
	_active_download = ""
	_active_target_path = ""
	_active_post_action = ""


func _fail_download(message : String) -> void:
	var failed : String = _active_download
	_clear_download_state()
	download_finished.emit(failed, false, message)
	status_changed.emit()


func _succeed_download(message : String) -> void:
	var done : String = _active_download
	_clear_download_state()
	download_finished.emit(done, true, message)
	status_changed.emit()


func _resolve_github_release(
		api_url : String,
		is_list : bool,
		picker : Callable,
		binary_stem : String,
		post_action : String) -> void:
	var headers : PackedStringArray = PackedStringArray([
		"User-Agent: GoZenAudio-Module/1.0",
		"Accept: application/vnd.github+json",
	])

	var gen : int = _download_gen
	var on_meta : Callable = func(result : int, code : int, _resp_headers : PackedStringArray, body : PackedByteArray) -> void:
		if gen != _download_gen:
			return
		_meta_handler = Callable()
		if result != HTTPRequest.RESULT_SUCCESS || code < 200 || code >= 300:
			_fail_download("GitHub release lookup failed (HTTP %d)." % code)
			return

		var parsed : Variant = JSON.parse_string(body.get_string_from_utf8())
		var asset_info : Dictionary = {}

		if is_list && parsed is Array:
			for rel : Variant in (parsed as Array):
				if rel is Dictionary:
					var assets : Variant = (rel as Dictionary).get("assets", [])
					if assets is Array && !(assets as Array).is_empty():
						asset_info = picker.call(assets as Array)
						if !asset_info.is_empty():
							break
		elif !is_list && parsed is Dictionary:
			var assets : Variant = (parsed as Dictionary).get("assets", [])
			if assets is Array:
				asset_info = picker.call(assets as Array)

		if asset_info.is_empty():
			_fail_download(
					"No prebuilt %s binary found for %s (%s). Enable 'Use system binaries' or set a custom path in Module Settings."
					% [binary_stem, OS.get_name(), Engine.get_architecture_name()])
			return

		var asset_name : String = str(asset_info["name"])
		var is_archive : bool = asset_name.to_lower().ends_with(".zip") || asset_name.to_lower().ends_with(".tar.gz")
		var target_name : String = asset_name if is_archive else (binary_stem + (".exe" if OS.get_name() == "Windows" else ""))
		var target_dir : String = CACHE_DIR if is_archive else BIN_DIR
		_start_file_download(str(asset_info["url"]), ProjectSettings.globalize_path(target_dir.path_join(target_name)), post_action)

	_disconnect_meta_handler()
	_meta_handler = on_meta
	_meta_http.request_completed.connect(on_meta, CONNECT_ONE_SHOT)
	var err : Error = _meta_http.request(api_url, headers)
	if err != OK:
		_disconnect_meta_handler()
		_fail_download("Could not start HTTP request (error %d)." % err)


func _is_arm() -> bool:
	var arch : String = Engine.get_architecture_name().to_lower()
	return arch.contains("arm") || arch.contains("aarch64")


func _pick_deepfilter_asset(assets : Array) -> Dictionary:
	var os_name : String = OS.get_name()
	var arm : bool = _is_arm()
	for item : Variant in assets:
		if !(item is Dictionary): continue
		var asset : Dictionary = item as Dictionary
		var n : String = str(asset.get("name", "")).to_lower()
		if !n.begins_with("deep-filter") || n.ends_with(".sha256") || n.ends_with(".sig") || n.ends_with(".tar.gz"):
			continue
		if os_name == "Linux" && n.contains("linux") && ((arm && n.contains("aarch64")) || (!arm && (n.contains("x86_64") || n.contains("amd64")))):
			return { "name": str(asset["name"]), "url": str(asset["browser_download_url"]) }
		if os_name == "Windows" && n.contains("windows"):
			return { "name": str(asset["name"]), "url": str(asset["browser_download_url"]) }
		if os_name == "macOS" && (n.contains("darwin") || n.contains("apple")) && ((arm && (n.contains("aarch64") || n.contains("arm64"))) || (!arm && n.contains("x86_64"))):
			return { "name": str(asset["name"]), "url": str(asset["browser_download_url"]) }
	return {}


func _pick_whisper_asset(assets : Array) -> Dictionary:
	var os_name : String = OS.get_name()
	var arm : bool = _is_arm()
	for item : Variant in assets:
		if !(item is Dictionary): continue
		var asset : Dictionary = item as Dictionary
		var n : String = str(asset.get("name", "")).to_lower()
		if os_name == "Linux" && n.ends_with(".tar.gz") && (n.contains("ubuntu") || n.contains("linux")):
			if (arm && (n.contains("arm64") || n.contains("aarch64"))) || (!arm && (n.contains("x64") || n.contains("x86_64"))):
				return { "name": str(asset["name"]), "url": str(asset["browser_download_url"]) }
		if os_name == "Windows" && n.ends_with(".zip") && n.contains("whisper-bin") && !n.contains("cuda") && !n.contains("opencl") && !n.contains("win32"):
			if (arm && n.contains("arm64")) || (!arm && n.contains("x64")):
				return { "name": str(asset["name"]), "url": str(asset["browser_download_url"]) }
	return {}


func _pick_uv_asset(assets : Array) -> Dictionary:
	var os_name : String = OS.get_name()
	var arm : bool = _is_arm()
	var arch_token : String = "aarch64" if arm else "x86_64"
	var linux_fallback : Dictionary = {}
	for item : Variant in assets:
		if !(item is Dictionary): continue
		var asset : Dictionary = item as Dictionary
		var n : String = str(asset.get("name", "")).to_lower()
		if n.ends_with(".sha256") || !n.contains(arch_token): continue
		if os_name == "Linux" && n.ends_with(".tar.gz"):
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

	var err : Error = _http.request(url, PackedStringArray(["User-Agent: GoZenAudio-Module/1.0"]))
	if err != OK:
		_fail_download("Failed to start download (error %d)." % err)
		return
	_poll_timer.start()


func _extract_archive(archive_path : String, dest_dir : String) -> bool:
	DirAccess.make_dir_recursive_absolute(dest_dir)
	var lower : String = archive_path.to_lower()
	var ok : bool = false

	if lower.ends_with(".tar.gz"):
		var out : Array = []
		ok = OS.execute("tar", ["-xzf", archive_path, "--strip-components=1", "-C", dest_dir], out, true) == 0
	elif lower.ends_with(".zip"):
		ok = _extract_zip_flat(archive_path, dest_dir)

	if FileAccess.file_exists(archive_path):
		DirAccess.remove_absolute(archive_path)
	return ok


func _extract_zip_flat(zip_path : String, dest_dir : String) -> bool:
	var reader := ZIPReader.new()
	if reader.open(zip_path) != OK:
		return false

	var extracted : bool = false
	for entry : String in reader.get_files():
		if entry.ends_with("/"): continue
		var fname : String = entry.get_file()
		if fname.is_empty(): continue
		var dest : String = dest_dir.path_join(fname)
		var f : FileAccess = FileAccess.open(dest, FileAccess.WRITE)
		if f != null:
			f.store_buffer(reader.read_file(entry))
			f.close()
			_make_executable(dest)
			extracted = true
	reader.close()
	return extracted


func _run_uv_demucs_install(uv_bin : String) -> void:
	if _install_thread != null:
		if _install_thread.is_alive():
			_fail_download("A previous Demucs install is still finishing in the background. Try again in a minute.")
			return
		if _install_thread.is_started():
			_install_thread.wait_to_finish()
		_install_thread = null

	var root : String = ProjectSettings.globalize_path(DEMUCS_DIR)
	var tools_dir : String = root.path_join("tools")
	var bin_dir : String = root.path_join("bin")
	var py_dir : String = root.path_join("python")
	var cache_dir : String = root.path_join("cache")
	for d : String in [tools_dir, bin_dir, py_dir, cache_dir]:
		DirAccess.make_dir_recursive_absolute(d)

	var use_rocm : bool = use_rocm_for_demucs()
	var rocm_suffix : String = " with AMD ROCm" if use_rocm else ""
	download_status.emit("Installing isolated Demucs environment%s (first install takes ~1-2 min)..." % rocm_suffix)

	var gen : int = _download_gen
	_install_thread = Thread.new()
	_install_thread.start(func() -> void:
		var out : Array = []
		var exit_code : int = -1
		if OS.get_name() == "Windows":
			var cmd : String = (
					"set UV_TOOL_DIR=%s&& set UV_TOOL_BIN_DIR=%s&& set UV_PYTHON_INSTALL_DIR=%s&& set UV_CACHE_DIR=%s&& \"%s\" tool install --python 3.11 --force --reinstall --with \"numpy<2\" --with soundfile --with \"torch<2.9\" --with \"torchaudio<2.9\" demucs"
					% [tools_dir, bin_dir, py_dir, cache_dir, uv_bin])
			exit_code = OS.execute("cmd.exe", ["/C", cmd], out, true)
		else:
			var env_args := PackedStringArray([
				"UV_TOOL_DIR=" + tools_dir,
				"UV_TOOL_BIN_DIR=" + bin_dir,
				"UV_PYTHON_INSTALL_DIR=" + py_dir,
				"UV_CACHE_DIR=" + cache_dir,
				uv_bin, "tool", "install", "--python", "3.11", "--force", "--reinstall",
				"--with", "numpy<2",
				"--with", "soundfile",
				"--with", "torch<2.9",
				"--with", "torchaudio<2.9",
			])
			if use_rocm:
				env_args.append_array(PackedStringArray([
					"--index", TORCH_ROCM_LINUX_INDEX,
					"--index-strategy", "unsafe-best-match",
				]))
			env_args.append("demucs")
			exit_code = OS.execute("env", env_args, out, true)

		var err_text : String = ""
		if exit_code == 0:
			var marker : FileAccess = FileAccess.open(root.path_join(".backend"), FileAccess.WRITE)
			if marker != null:
				marker.store_string("rocm" if use_rocm else "default")
				marker.close()
		else:
			var detail : String = str(out[0]).strip_edges() if !out.is_empty() else "exit code %d" % exit_code
			err_text = "Demucs install failed: %s" % detail.right(260)
		_on_demucs_install_done.call_deferred(gen, exit_code == 0, err_text)
	)


func _on_demucs_install_done(gen : int, success : bool, err_text : String) -> void:
	if gen != _download_gen:
		status_changed.emit()
		return

	if _install_thread != null && _install_thread.is_started():
		_install_thread.wait_to_finish()
	_install_thread = null

	if success && !get_demucs_path().is_empty():
		_succeed_download("Demucs installed in isolated folder.")
	else:
		_fail_download(err_text if !err_text.is_empty() else "Demucs binary not found after install.")


func _make_executable(file_path : String) -> void:
	if OS.get_name() != "Windows":
		var out : Array = []
		OS.execute("chmod", ["+x", file_path], out, true)


func _cleanup_partial(path : String) -> void:
	if path.is_empty(): return
	for p : String in [path, path + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


func _probe_auto_rocm() -> void:
	if OS.get_name() != "Linux" || !_is_supported_linux_amd_adapter(RenderingServer.get_video_adapter_name()):
		return
	_probe_thread = Thread.new()
	_probe_thread.start(func() -> void:
		var ok : bool = _find_in_path(PackedStringArray(["nvidia-smi"])).is_empty() && _has_linux_rocm_runtime()
		_on_rocm_probe_done.call_deferred(ok)
	)


func _on_rocm_probe_done(available : bool) -> void:
	if _probe_thread != null && _probe_thread.is_started():
		_probe_thread.wait_to_finish()
		_probe_thread = null
	_auto_rocm = available
	status_changed.emit()


func _is_supported_linux_amd_adapter(adapter : String) -> bool:
	var lower : String = adapter.to_lower()
	if !lower.contains("amd") && !lower.contains("radeon"):
		return false
	for token : String in ["rx 68", "rx 69", "w68", "w69", "rx 7", "w7", "rx 9", "instinct"]:
		if lower.contains(token):
			return true
	return false


func _has_linux_rocm_runtime() -> bool:
	for bin_name : String in ["rocminfo", "rocm-smi"]:
		var bin : String = _find_in_path(PackedStringArray([bin_name]))
		var out : Array = []
		if !bin.is_empty() && OS.execute(bin, [], out, false) == 0:
			return true
	return false


func _find_in_path(names : PackedStringArray) -> String:
	var which_cmd : String = "where" if OS.get_name() == "Windows" else "which"
	for name : String in names:
		var out : Array = []
		if OS.execute(which_cmd, [name], out, false) == 0 && !out.is_empty():
			var found : String = str(out[0]).strip_edges().get_slice("\n", 0).strip_edges()
			if !found.is_empty() && FileAccess.file_exists(found):
				return found
		if OS.get_name() == "Linux":
			var rocm_bin : String = "/opt/rocm/bin".path_join(name)
			if FileAccess.file_exists(rocm_bin):
				return rocm_bin
	return ""


# Signal functions

func _on_poll_progress() -> void:
	if _active_download.is_empty():
		_poll_timer.stop()
		return
	download_progress.emit(_active_download, _http.get_downloaded_bytes(), _http.get_body_size())


func _on_download_completed(result : int, response_code : int, _headers : PackedStringArray, _body : PackedByteArray) -> void:
	if _active_target_path.is_empty():
		return
	_poll_timer.stop()
	var target_path : String = _active_target_path
	var post_action : String = _active_post_action
	var tmp_path : String = target_path + ".tmp"

	if result != HTTPRequest.RESULT_SUCCESS || response_code < 200 || response_code >= 300:
		_cleanup_partial(tmp_path)
		_fail_download("Download failed (result %d, HTTP %d)." % [result, response_code])
		return

	if FileAccess.file_exists(target_path):
		DirAccess.remove_absolute(target_path)
	var rename_err : Error = DirAccess.rename_absolute(tmp_path, target_path)
	if rename_err != OK:
		_cleanup_partial(tmp_path)
		_fail_download("Could not save downloaded file (error %d)." % rename_err)
		return

	match post_action:
		"extract_whisper":
			var ok : bool = _extract_archive(target_path, ProjectSettings.globalize_path(WHISPER_BIN_DIR))
			var bin_path : String = get_whisper_cli_path()
			if ok && !bin_path.is_empty():
				_make_executable(bin_path)
				_succeed_download("whisper.cpp CLI installed into plugin folder.")
			else:
				_fail_download("Downloaded whisper.cpp archive could not be extracted.")
		"install_demucs":
			var ok : bool = _extract_archive(target_path, ProjectSettings.globalize_path(UV_BIN_DIR))
			var uv_bin : String = get_uv_path()
			if ok && !uv_bin.is_empty():
				_make_executable(uv_bin)
				_run_uv_demucs_install(uv_bin)
			else:
				_fail_download("Could not extract standalone uv installer for Demucs.")
		_:
			if target_path.begins_with(ProjectSettings.globalize_path(BIN_DIR)):
				_make_executable(target_path)
			_succeed_download("%s installed successfully." % _active_download)
