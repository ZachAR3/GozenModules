extends Node


const AsepriteDocument = preload("res://modules/gosprite/Scripts/AsepriteDocument.gd")
const AsepriteParser = preload("res://modules/gosprite/Scripts/AsepriteParser.gd")
const AsepriteSettings = preload("res://modules/gosprite/Scripts/AsepriteSettings.gd")
const AsepriteUIHook = preload("res://modules/gosprite/Scripts/AsepriteUIHook.gd")


# Constants

const MODULE_FOLDER : String = "gosprite"
const SCENE_PATH : String = "res://modules/gosprite/Scenes/AsepriteScene.tscn"


# Signals

signal file_selected(file_id : int)
signal file_updated(file_id : int)
signal files_changed


# Static instance

static var instance : Node = null


# Internal variables

var _documents : Dictionary = {} # path -> { "mtime": int, "doc": AsepriteDocument }
var _settings : Dictionary = {} # file_id -> AsepriteSettings
var _textures : Dictionary = {} # file_id -> Array[ImageTexture]
var _scene_template : GoZenModuleScene = null
var _ui_hook : Node = null
var _last_project_path : String = ""


# Godot functions

func _ready() -> void:
	instance = self
	_build_scene_template()

	_ui_hook = AsepriteUIHook.new()
	_ui_hook.name = "AsepriteUIHook"
	add_child(_ui_hook)

	Project.project_ready.connect(_on_project_ready)
	Project.framerate_changed.connect(_on_framerate_changed)

	FileLogic.added.connect(_on_file_added)
	FileLogic.deleted.connect(_on_file_deleted)
	FileLogic.moved.connect(func(f : FileData) -> void:
		if is_aseprite_file(f): _ui_hook.call("attach_tree_button", f.id))
	FileLogic.reloaded.connect(func(f : FileData) -> void:
		if is_aseprite_file(f): reload_file(f.id))
	FileLogic.path_updated.connect(func(f : FileData) -> void:
		if is_aseprite_file(f):
			reload_file(f.id)
			_save_project_settings())
	FileLogic.child_entered_tree.connect(_on_file_logic_child_entered)

	var win : Window = Project.get_window()
	if win != null && !win.files_dropped.is_connected(_on_files_dropped):
		win.files_dropped.connect(_on_files_dropped)

	# Save settings under the new project path if an unsaved project gets saved via Save As
	var sync_timer := Timer.new()
	sync_timer.wait_time = 2.0
	sync_timer.autostart = true
	sync_timer.timeout.connect(_sync_project_path)
	add_child(sync_timer)


func _exit_tree() -> void:
	if instance == self:
		instance = null


# Public API

static func ensure_initialized() -> void:
	if instance != null && is_instance_valid(instance):
		return
	var loop : MainLoop = Engine.get_main_loop()
	if !(loop is SceneTree):
		return

	var root : Window = (loop as SceneTree).root
	var host : Node = root.get_node_or_null("WorkspaceManager")
	if host == null:
		host = root

	var existing : Node = host.get_node_or_null("AsepriteRuntime")
	if existing != null:
		instance = existing
		return

	var script_res : GDScript = load("res://modules/gosprite/Scripts/AsepriteRuntime.gd") as GDScript
	var runtime : Node = script_res.new() as Node
	runtime.name = "AsepriteRuntime"
	host.add_child.call_deferred(runtime)


func is_aseprite_file(file : FileData) -> bool:
	if file == null || file.path.is_empty() || file.path.begins_with("temp://"):
		return false
	if _settings.has(file.id):
		return true
	var ext : String = file.path.get_extension().to_lower()
	if ext in AsepriteParser.BINARY_EXTS || ext in AsepriteParser.FLIC_EXTS:
		return true
	return ext in AsepriteParser.JSON_EXTS && file.type == Type.SCENE && AsepriteParser.is_supported_file(file.path)


func get_aseprite_files() -> Array[FileData]:
	var result : Array[FileData] = []
	for file : FileData in FileLogic.files.values():
		if is_aseprite_file(file):
			result.append(file)
	result.sort_custom(func(a : FileData, b : FileData) -> bool: return a.nickname.naturalnocasecmp_to(b.nickname) < 0)
	return result


func get_document(file_id : int, force_reload : bool = false) -> AsepriteDocument:
	var file : FileData = FileLogic.get_data(file_id)
	return _load_cached(file.path, force_reload) if is_aseprite_file(file) else null


func get_settings(file_id : int) -> AsepriteSettings:
	if !_settings.has(file_id):
		_settings[file_id] = _default_settings()
	return _settings[file_id] as AsepriteSettings


func get_frame_textures(file_id : int) -> Array[ImageTexture]:
	if _textures.has(file_id):
		return _textures[file_id] as Array[ImageTexture]

	var doc : AsepriteDocument = get_document(file_id)
	if doc == null:
		return []

	var s : AsepriteSettings = get_settings(file_id)
	var list : Array[ImageTexture] = []
	for i : int in doc.get_frame_count():
		list.append(ImageTexture.create_from_image(doc.composite_frame(i, s.layer_visibility, s.include_hidden_layers, s.slice_name)))
	_textures[file_id] = list
	return list


func compute_duration_frames(doc : AsepriteDocument, s : AsepriteSettings, fps : float) -> int:
	if doc == null || doc.get_frame_count() == 0:
		return maxi(1, roundi(fps))
	var seq : Array[Dictionary] = doc.get_playback_sequence(s.tag_name, s.direction)
	if seq.is_empty():
		return maxi(1, roundi(fps))

	var total_ms : float = 0.0
	for step : Dictionary in seq:
		total_ms += float(step.get("duration_ms", 100))

	var rep : int = doc.get_tag_repeat(s.tag_name)
	if s.loop_mode == AsepriteSettings.LoopMode.AUTO && rep > 1:
		total_ms *= float(rep)
	return maxi(1, roundi(((total_ms / 1000.0) / maxf(0.01, s.speed)) * maxf(1.0, fps)))


func update_settings(file_id : int, s : AsepriteSettings, recomposite : bool = true) -> void:
	var file : FileData = FileLogic.get_data(file_id)
	if file == null:
		return

	_settings[file_id] = s
	if recomposite:
		_textures.erase(file_id)

	var doc : AsepriteDocument = get_document(file_id)
	if doc != null:
		file.duration = compute_duration_frames(doc, s, Project.get_framerate())
		_update_thumbnail(file, doc, s)

	_save_project_settings()
	Project.unsaved_changes = true
	file_updated.emit(file_id)
	if Project.is_loaded:
		EditorCore.set_frame(EditorCore.frame_nr)


func apply_duration_to_clips(file_id : int) -> int:
	var file : FileData = FileLogic.get_data(file_id)
	if file == null:
		return 0

	var target : int = maxi(1, file.duration)
	var requests : Array[RequestClipResize] = []
	for clip : ClipData in ClipLogic.clips.values():
		if clip.file != file_id:
			continue
		# Don't grow into the next clip
		var free_end : int = TrackLogic.get_free_region(clip.track, clip.start, [clip.id]).y
		var new_duration : int = target if free_end < 0 else mini(target, free_end - clip.start)
		if new_duration < 1 || new_duration == clip.duration:
			continue
		var req := RequestClipResize.new()
		req.clip = clip
		req.from_end = true
		req.resize_amount = new_duration - clip.duration
		requests.append(req)
	if !requests.is_empty():
		ClipLogic.resize(requests)
	return requests.size()


func reload_file(file_id : int) -> void:
	var file : FileData = FileLogic.get_data(file_id)
	if file == null:
		return

	_textures.erase(file_id)
	var doc : AsepriteDocument = _load_cached(file.path, true)
	if doc == null:
		NotificationManager.warning("Failed to reload Aseprite file: " + file.nickname)
		return

	file.modified_time = FileAccess.get_modified_time(file.path)
	var s : AsepriteSettings = get_settings(file_id)
	file.duration = compute_duration_frames(doc, s, Project.get_framerate())
	FileLogic.data[file.id] = _scene_template
	_update_thumbnail(file, doc, s)

	file_updated.emit(file_id)
	if Project.is_loaded:
		EditorCore.set_frame(EditorCore.frame_nr)


func split_tags_to_media(file_id : int) -> int:
	var src : FileData = FileLogic.get_data(file_id)
	var doc : AsepriteDocument = get_document(file_id)
	if src == null || doc == null || doc.tags.is_empty():
		return 0

	var base_s : AsepriteSettings = get_settings(file_id)
	var stem : String = src.path.get_file().get_basename()
	var folder : String = (src.folder if src.folder.ends_with("/") else src.folder + "/") + stem + "/"
	if !FolderLogic.folders.has(folder):
		FolderLogic._add(folder)

	var created : int = 0
	UndoManager.create_action("Split Aseprite tags")
	for tag : Dictionary in doc.tags:
		var tag_name : String = str(tag.get("name", ""))
		if tag_name.is_empty():
			continue

		var s := AsepriteSettings.new()
		s.from_dict(base_s.to_dict())
		s.tag_name = tag_name
		s.direction = -1

		var f := FileData.new()
		f.id = FileLogic.get_new_id()
		f.path = src.path
		f.type = Type.SCENE
		f.nickname = "%s - %s" % [stem, tag_name]
		f.folder = folder
		f.modified_time = FileAccess.get_modified_time(src.path)
		f.duration = compute_duration_frames(doc, s, Project.get_framerate())

		UndoManager.add_do(_restore_file.bind(f, s))
		UndoManager.add_undo(FileLogic._delete.bind(f))
		created += 1
	UndoManager.commit_action()

	if created > 0:
		_save_project_settings()
		NotificationManager.info("Created %d Aseprite tag media items." % created)
	return created


func open_import_dialog() -> void:
	var dialog : FileDialog = PopupManager.create_file_dialog(
		"Import Aseprite files or folder ...",
		FileDialog.FILE_MODE_OPEN_ANY,
		["*.ase,*.aseprite,*.json,*.aseprite-data,*.fli,*.flc;Aseprite Files"])
	dialog.current_dir = Project.get_picker_path(OS.SYSTEM_DIR_PICTURES)
	add_child(dialog)
	_connect_dialog(dialog)
	dialog.popup_centered()


func import_paths(paths : Array[String], base_folder : String = "/") -> Array[FileData]:
	var found : Dictionary = _scan_paths(paths, base_folder)
	if found.is_empty():
		return []

	var existing : Array[String] = []
	for f : FileData in FileLogic.files.values():
		existing.append(f.path)

	var entries : Array[Dictionary] = []
	var missing_folders : Dictionary = {}
	for path : String in found.keys():
		if path in existing:
			continue
		var doc : AsepriteDocument = _load_cached(path, false)
		if doc == null || doc.get_frame_count() == 0:
			continue

		var vfolder : String = str(found[path])
		var running : String = "/"
		for part : String in vfolder.split("/", false):
			running += part + "/"
			if !FolderLogic.folders.has(running):
				missing_folders[running] = true
		entries.append({ "path": path, "folder": vfolder, "doc": doc })

	if entries.is_empty():
		return []

	for folder_path : String in missing_folders.keys():
		FolderLogic._add(folder_path)

	var imported : Array[FileData] = []
	UndoManager.create_action("Import Aseprite file(s)")
	for entry : Dictionary in entries:
		var doc : AsepriteDocument = entry["doc"] as AsepriteDocument
		var s : AsepriteSettings = _default_settings()
		if doc.tags.size() == 1:
			s.tag_name = str(doc.tags[0].get("name", ""))

		var f := FileData.new()
		f.id = FileLogic.get_new_id()
		f.path = str(entry["path"])
		f.type = Type.SCENE
		f.nickname = f.path.get_file()
		f.folder = str(entry["folder"])
		f.modified_time = FileAccess.get_modified_time(f.path)
		f.duration = compute_duration_frames(doc, s, Project.get_framerate())

		UndoManager.add_do(_restore_file.bind(f, s))
		UndoManager.add_undo(FileLogic._delete.bind(f))
		imported.append(f)
	UndoManager.commit_action()

	_save_project_settings()
	files_changed.emit()
	NotificationManager.info("Imported Aseprite: " + imported[0].nickname if imported.size() == 1 else "Imported %d Aseprite files." % imported.size())
	return imported


func show_properties_for_file(file_id : int, focus_right_panel : bool = true) -> void:
	if !FileLogic.has(file_id):
		return
	file_selected.emit(file_id)
	var docked : Control = WorkspaceManager.active_panels.get("AsepriteImporter")
	if docked != null && is_instance_valid(docked) && docked.is_visible_in_tree():
		return
	if focus_right_panel && _ui_hook != null:
		_ui_hook.call("show_in_effects_panel", file_id)


# Internal helpers

func _build_scene_template() -> void:
	var scene := GoZenModuleScene.new()
	scene.default_duration = 60
	scene.min_duration = 1
	scene.max_duration = -1
	scene.scene = load(SCENE_PATH) as PackedScene
	scene.params = [
		_make_param("single_frame", "Single Frame", false, null, null, 0.0, false, true, "Freeze this clip on a single frame."),
		_make_param("frame_index", "Frame Index", 0, 0, 9999, 1.0, false, true, "0-based frame index when Single Frame is enabled."),
		_make_param("tag_override", "Tag Override", "", null, null, 0.0, false, false, "Optional animation tag override for this clip."),
		_make_param("speed_scale", "Speed Scale", 1.0, 0.0, 10.0, 0.05, true, true, "Speed multiplier on top of the file import speed."),
		_make_param("frame_offset", "Frame Offset", 0, -500, 500, 1.0, true, true, "Offset the starting animation frame index."),
		_make_param("flip_h", "Flip Horizontal", false),
		_make_param("flip_v", "Flip Vertical", false),
		_make_param("tint", "Tint", Color.WHITE),
	]
	_scene_template = scene


func _make_param(id : String, label : String, default_val : Variant, min_val : Variant = null, max_val : Variant = null, step : float = 0.0, slider : bool = true, keyframeable : bool = true, tip : String = "") -> EffectParam:
	var p := EffectParam.new()
	p.id = id
	p.nickname = label
	p.default_value = default_val
	if min_val != null:
		p.min_value = min_val
	if max_val != null:
		p.max_value = max_val
	p.step = step
	p.has_slider = slider
	p.keyframeable = keyframeable
	p.tooltip = tip
	return p


func _default_settings() -> AsepriteSettings:
	var s := AsepriteSettings.new()
	s.filter_mode = int(Settings.get_module_setting(MODULE_FOLDER, "default_filter_mode", AsepriteSettings.FilterMode.NEAREST))
	s.scale_mode = int(Settings.get_module_setting(MODULE_FOLDER, "default_scale_mode", AsepriteSettings.ScaleMode.FIT))
	return s


func _restore_file(file : FileData, s : AsepriteSettings) -> void:
	_settings[file.id] = s
	_textures.erase(file.id)
	FileLogic.files[file.id] = file
	FileLogic.data[file.id] = _scene_template
	Project.unsaved_changes = true
	FileLogic.added.emit(file)

	var doc : AsepriteDocument = _load_cached(file.path, false)
	if doc != null:
		_update_thumbnail(file, doc, s)
	_ui_hook.call("attach_tree_button", file.id)


func _load_cached(path : String, force_reload : bool) -> AsepriteDocument:
	if !FileAccess.file_exists(path):
		return null
	var mtime : int = FileAccess.get_modified_time(path)
	if !force_reload && _documents.has(path):
		var cached : Dictionary = _documents[path] as Dictionary
		if int(cached.get("mtime", -1)) == mtime && cached.get("doc") is AsepriteDocument:
			return cached["doc"] as AsepriteDocument
	var doc : AsepriteDocument = AsepriteParser.parse_file(path)
	if doc != null:
		_documents[path] = { "mtime": mtime, "doc": doc }
	return doc


func _scan_paths(paths : Array[String], base_folder : String) -> Dictionary:
	var result : Dictionary = {}
	var queue : Array[Dictionary] = []
	var base : String = ("/" if !base_folder.begins_with("/") else "") + base_folder
	if !base.ends_with("/"):
		base += "/"

	for raw : String in paths:
		var path : String = raw.replace("\\", "/")
		if FileAccess.file_exists(path) && AsepriteParser.is_supported_file(path):
			result[path] = base
		elif DirAccess.dir_exists_absolute(path):
			queue.append({ "path": path, "virtual": base + path.trim_suffix("/").get_file() + "/" })

	while !queue.is_empty():
		var cur : Dictionary = queue.pop_front()
		var dir_path : String = str(cur["path"])
		var vpath : String = str(cur["virtual"])
		for fname : String in DirAccess.get_files_at(dir_path):
			var full : String = dir_path.path_join(fname)
			if AsepriteParser.is_supported_file(full):
				result[full] = vpath
		for sub : String in DirAccess.get_directories_at(dir_path):
			if !sub.begins_with("."):
				queue.append({ "path": dir_path.path_join(sub), "virtual": vpath + sub + "/" })
	return result


func _update_thumbnail(file : FileData, doc : AsepriteDocument, s : AsepriteSettings) -> void:
	if doc == null || doc.get_frame_count() == 0:
		return
	var idx : int = clampi(s.single_frame_index, 0, doc.get_frame_count() - 1) if s.single_frame else 0
	if !s.single_frame:
		var seq : Array[Dictionary] = doc.get_playback_sequence(s.tag_name, s.direction)
		idx = int(seq[0].get("frame_index", 0)) if !seq.is_empty() else 0

	var src : Image = doc.composite_frame(idx, s.layer_visibility, s.include_hidden_layers, s.slice_name)
	if src == null || src.is_empty():
		return

	var canvas := Image.create_empty(107, 60, false, Image.FORMAT_RGBA8)
	canvas.fill(s.background_color if s.background_mode == AsepriteSettings.BackgroundMode.SOLID_COLOR else Color(0.12, 0.12, 0.14, 1.0))

	var scale_f : float = minf(107.0 / float(maxi(1, src.get_width())), 60.0 / float(maxi(1, src.get_height())))
	var nw : int = maxi(1, roundi(src.get_width() * scale_f))
	var nh : int = maxi(1, roundi(src.get_height() * scale_f))
	var scaled : Image = src.duplicate() as Image
	scaled.resize(nw, nh, Image.INTERPOLATE_NEAREST if s.filter_mode == AsepriteSettings.FilterMode.NEAREST else Image.INTERPOLATE_BILINEAR)
	canvas.blend_rect(scaled, Rect2i(0, 0, nw, nh), Vector2i((107 - nw) / 2, (60 - nh) / 2))

	var save_path : String = Thumbnailer.folder_files.path_join(Thumbnailer.FILE_NAME % file.id)
	if canvas.save_webp(save_path) == OK:
		Threader.mutex.lock()
		Thumbnailer.data[file.path] = file.id
		Thumbnailer._save_data()
		Threader.mutex.unlock()

	if _ui_hook != null && bool(_ui_hook.call("set_tree_icon", file.id, ImageTexture.create_from_image(canvas))):
		return
	Thumbnailer.thumb_generated.emit(file)


func _connect_dialog(dialog : FileDialog) -> void:
	dialog.dir_selected.connect(func(p : String) -> void: import_paths([p]))
	dialog.file_selected.connect(func(p : String) -> void: import_paths([p]))
	dialog.files_selected.connect(func(ps : PackedStringArray) -> void:
		var arr : Array[String] = []
		arr.assign(ps)
		import_paths(arr))


# Project-linked persistence

func _settings_file_path(project_path : String = "") -> String:
	var dir_path : String = Utils.get_config_dir().path_join(MODULE_FOLDER)
	if !DirAccess.dir_exists_absolute(dir_path):
		DirAccess.make_dir_recursive_absolute(dir_path)
	var effective : String = project_path if !project_path.is_empty() else Project.get_project_path()
	return dir_path.path_join("unsaved.json" if effective.is_empty() else effective.md5_text() + ".json")


func _save_project_settings() -> void:
	# Settings still belong to the previous project while loading
	if !Project.is_loaded:
		return
	var current_path : String = Project.get_project_path()
	var files_dict : Dictionary = {}
	var paths_dict : Dictionary = {}
	for fid : Variant in _settings.keys():
		var file : FileData = FileLogic.get_data(int(fid))
		if file == null:
			continue
		var data : Dictionary = (_settings[fid] as AsepriteSettings).to_dict()
		files_dict[str(fid)] = data
		paths_dict[file.path] = data

	var f : FileAccess = FileAccess.open(_settings_file_path(current_path), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({ "project_path": current_path, "files": files_dict, "paths": paths_dict }, "\t"))
		f.close()
		_last_project_path = current_path


func _load_project_settings() -> Dictionary:
	var path : String = _settings_file_path()
	if !FileAccess.file_exists(path):
		return {}
	var parsed : Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed as Dictionary if parsed is Dictionary else {}


# Signal functions

func _sync_project_path() -> void:
	var current : String = Project.get_project_path()
	if !_settings.is_empty() && !current.is_empty() && current != _last_project_path:
		_save_project_settings()


func _on_project_ready() -> void:
	_textures.clear()
	_settings.clear()

	var saved : Dictionary = _load_project_settings()
	var by_id : Dictionary = saved.get("files", {}) as Dictionary
	var by_path : Dictionary = saved.get("paths", {}) as Dictionary
	var hydrated := false

	for file : FileData in FileLogic.files.values():
		if !is_aseprite_file(file):
			continue
		var s : AsepriteSettings = _default_settings()
		if by_id.has(str(file.id)):
			s.from_dict(by_id[str(file.id)] as Dictionary)
		elif by_path.has(file.path):
			s.from_dict(by_path[file.path] as Dictionary)

		_settings[file.id] = s
		FileLogic.data[file.id] = _scene_template
		var doc : AsepriteDocument = _load_cached(file.path, false)
		if doc != null:
			file.duration = compute_duration_frames(doc, s, Project.get_framerate())
			_update_thumbnail(file, doc, s)
		_ui_hook.call("attach_tree_button", file.id)
		hydrated = true

	if hydrated:
		EffectsHandler.sync_project_effects(Project.data.clips, Project.data.files)
		for clip : ClipData in ClipLogic.clips.values():
			_ui_hook.call("rename_clip_effect", clip)
		EffectsHandler.effects_updated.emit()

	_last_project_path = Project.get_project_path()
	files_changed.emit()


func _on_framerate_changed() -> void:
	for file : FileData in get_aseprite_files():
		var doc : AsepriteDocument = get_document(file.id)
		if doc != null:
			file.duration = compute_duration_frames(doc, get_settings(file.id), Project.get_framerate())
			file_updated.emit(file.id)


func _on_file_added(file : FileData) -> void:
	if is_aseprite_file(file):
		_ui_hook.call("attach_tree_button", file.id)
		files_changed.emit()


func _on_file_deleted(file_id : int) -> void:
	var tracked : bool = _settings.erase(file_id)
	_textures.erase(file_id)
	if tracked:
		_save_project_settings()
		files_changed.emit()


func _on_files_dropped(dropped_paths : PackedStringArray) -> void:
	var arr : Array[String] = []
	arr.assign(dropped_paths)
	call_deferred("_import_dropped", arr)


func _import_dropped(paths : Array[String]) -> void:
	var folder : String = FileLogic.current_drop_folder
	import_paths(paths, folder if !folder.is_empty() else "/")


func _on_file_logic_child_entered(node : Node) -> void:
	if node is FileDialog:
		_connect_dialog(node as FileDialog)
