extends Node


const AsepriteDocument = preload("res://modules/gosprite/Scripts/AsepriteDocument.gd")
const AsepriteParser = preload("res://modules/gosprite/Scripts/AsepriteParser.gd")
const AsepriteSettings = preload("res://modules/gosprite/Scripts/AsepriteSettings.gd")
const AsepriteUIHook = preload("res://modules/gosprite/Scripts/AsepriteUIHook.gd")

const MODULE_FOLDER : String = "gosprite"
const SCENE_PATH : String = "res://modules/gosprite/Scenes/AsepriteScene.tscn"

signal file_selected(file_id : int)
signal file_updated(file_id : int)
signal files_changed

static var instance : Node = null

var _documents : Dictionary = {}
var _settings : Dictionary = {}
var _textures : Dictionary = {}
var _scene_template : GoZenModuleScene = null
var _ui_hook : Node = null
var _last_project_path : String = ""


func _ready() -> void:
	instance = self
	_build_scene_template()
	_ui_hook = AsepriteUIHook.new()
	_ui_hook.name = "AsepriteUIHook"
	add_child(_ui_hook)

	Project.project_ready.connect(_on_project_ready)
	Project.framerate_changed.connect(_on_framerate_changed)
	FileLogic.added.connect(func(f : FileData) -> void:
		if is_aseprite_file(f):
			_ui_hook.call("attach_tree_button", f.id)
			files_changed.emit())
	FileLogic.deleted.connect(func(fid : int) -> void:
		var tracked : bool = _settings.erase(fid)
		_textures.erase(fid)
		if tracked:
			_save_project_settings()
			files_changed.emit())
	FileLogic.moved.connect(func(f : FileData) -> void:
		if is_aseprite_file(f):
			_ui_hook.call("attach_tree_button", f.id))
	FileLogic.reloaded.connect(func(f : FileData) -> void:
		if is_aseprite_file(f):
			reload_file(f.id))
	FileLogic.path_updated.connect(func(f : FileData) -> void:
		if is_aseprite_file(f):
			reload_file(f.id)
			_save_project_settings())
	FileLogic.child_entered_tree.connect(func(n : Node) -> void:
		if n is FileDialog: _connect_dialog(n as FileDialog))

	var win : Window = Project.get_window()
	if win != null && !win.files_dropped.is_connected(_on_files_dropped):
		win.files_dropped.connect(_on_files_dropped)

	var sync_timer := Timer.new()
	sync_timer.wait_time = 2.0
	sync_timer.autostart = true
	sync_timer.timeout.connect(func() -> void:
		var cur : String = Project.get_project_path()
		if !_settings.is_empty() && !cur.is_empty() && cur != _last_project_path: _save_project_settings())
	add_child(sync_timer)


func _exit_tree() -> void:
	if instance == self: instance = null


static func ensure_initialized() -> void:
	if instance != null && is_instance_valid(instance): return
	var loop : MainLoop = Engine.get_main_loop()
	if !(loop is SceneTree): return
	var root : Window = (loop as SceneTree).root
	var host : Node = root.get_node_or_null("WorkspaceManager")
	if host == null: host = root
	var existing : Node = host.get_node_or_null("AsepriteRuntime")
	if existing != null:
		instance = existing
		return
	var rt : Node = (load("res://modules/gosprite/Scripts/AsepriteRuntime.gd") as GDScript).new() as Node
	rt.name = "AsepriteRuntime"
	host.add_child.call_deferred(rt)


func is_aseprite_file(file : FileData) -> bool:
	if file == null || file.path.is_empty() || file.path.begins_with("temp://"): return false
	if _settings.has(file.id): return true
	var ext : String = file.path.get_extension().to_lower()
	return ext in AsepriteParser.BINARY_EXTS || ext in AsepriteParser.FLIC_EXTS || (ext in AsepriteParser.JSON_EXTS && file.type == Type.SCENE && AsepriteParser.is_supported_file(file.path))


func get_aseprite_files() -> Array[FileData]:
	var result : Array[FileData] = []
	for f : FileData in FileLogic.files.values():
		if is_aseprite_file(f): result.append(f)
	result.sort_custom(func(a : FileData, b : FileData) -> bool: return a.nickname.naturalnocasecmp_to(b.nickname) < 0)
	return result


func get_document(file_id : int, force_reload : bool = false) -> AsepriteDocument:
	var file : FileData = FileLogic.get_data(file_id)
	return _load_cached(file.path, force_reload) if is_aseprite_file(file) else null


func get_settings(file_id : int) -> AsepriteSettings:
	if !_settings.has(file_id): _settings[file_id] = _default_settings()
	return _settings[file_id] as AsepriteSettings


func get_frame_textures(file_id : int) -> Array[ImageTexture]:
	if _textures.has(file_id): return _textures[file_id] as Array[ImageTexture]
	var doc : AsepriteDocument = get_document(file_id)
	if doc == null: return []
	var s : AsepriteSettings = get_settings(file_id)
	var list : Array[ImageTexture] = []
	for i : int in doc.get_frame_count():
		list.append(ImageTexture.create_from_image(doc.composite_frame(i, s.layer_visibility, s.include_hidden_layers, s.slice_name)))
	_textures[file_id] = list
	return list


func compute_duration_frames(doc : AsepriteDocument, s : AsepriteSettings, fps : float) -> int:
	if doc == null || doc.get_frame_count() == 0: return maxi(1, roundi(fps))
	var seq : Array[Dictionary] = doc.get_playback_sequence(s.tag_name, s.direction)
	if seq.is_empty(): return maxi(1, roundi(fps))
	var total_ms : float = AsepriteDocument.sequence_duration_ms(seq)
	var rep : int = doc.get_tag_repeat(s.tag_name)
	if s.loop_mode == AsepriteSettings.LoopMode.AUTO && rep > 1: total_ms *= float(rep)
	return maxi(1, roundi(((total_ms / 1000.0) / maxf(0.01, s.speed)) * maxf(1.0, fps)))


func update_settings(file_id : int, s : AsepriteSettings, recomposite : bool = true) -> void:
	var file : FileData = FileLogic.get_data(file_id)
	if file == null: return
	_settings[file_id] = s
	if recomposite: _textures.erase(file_id)
	_refresh_file(file, get_document(file_id), s, true)
	_save_project_settings()
	Project.unsaved_changes = true


func apply_duration_to_clips(file_id : int) -> int:
	var file : FileData = FileLogic.get_data(file_id)
	if file == null: return 0
	var target : int = maxi(1, file.duration)
	var reqs : Array[RequestClipResize] = []
	for clip : ClipData in ClipLogic.clips.values():
		if clip.file != file_id: continue
		var free_end : int = TrackLogic.get_free_region(clip.track, clip.start, [clip.id]).y
		var new_dur : int = target if free_end < 0 else mini(target, free_end - clip.start)
		if new_dur < 1 || new_dur == clip.duration: continue
		var req := RequestClipResize.new()
		req.clip = clip
		req.from_end = true
		req.resize_amount = new_dur - clip.duration
		reqs.append(req)
	if !reqs.is_empty(): ClipLogic.resize(reqs)
	return reqs.size()


func reload_file(file_id : int) -> void:
	var file : FileData = FileLogic.get_data(file_id)
	if file == null: return
	_textures.erase(file_id)
	var doc : AsepriteDocument = _load_cached(file.path, true)
	if doc == null:
		NotificationManager.warning("Failed to reload Aseprite file: " + file.nickname)
		return
	file.modified_time = FileAccess.get_modified_time(file.path)
	FileLogic.data[file.id] = _scene_template
	_refresh_file(file, doc, get_settings(file_id), true)


func split_tags_to_media(file_id : int) -> int:
	var src : FileData = FileLogic.get_data(file_id)
	var doc : AsepriteDocument = get_document(file_id)
	if src == null || doc == null || doc.tags.is_empty(): return 0
	var base_s : AsepriteSettings = get_settings(file_id)
	var stem : String = src.path.get_file().get_basename()
	var folder : String = (src.folder if src.folder.ends_with("/") else src.folder + "/") + stem + "/"
	_ensure_folder(folder)

	var created : int = 0
	UndoManager.create_action("Split Aseprite tags")
	for tag : Dictionary in doc.tags:
		var tname : String = str(tag.get("name", ""))
		if tname.is_empty(): continue
		var s := AsepriteSettings.new()
		s.from_dict(base_s.to_dict())
		s.tag_name = tname
		s.direction = -1
		_queue_create_file(src.path, "%s - %s" % [stem, tname], folder, doc, s)
		created += 1
	UndoManager.commit_action()
	if created > 0:
		_save_project_settings()
		NotificationManager.info("Created %d Aseprite tag media items." % created)
	return created


func open_import_dialog() -> void:
	var dlg : FileDialog = PopupManager.create_file_dialog("Import Aseprite files or folder ...", FileDialog.FILE_MODE_OPEN_ANY, ["*.ase,*.aseprite,*.json,*.aseprite-data,*.fli,*.flc;Aseprite Files"])
	dlg.current_dir = Project.get_picker_path(OS.SYSTEM_DIR_PICTURES)
	add_child(dlg)
	_connect_dialog(dlg)
	dlg.popup_centered()


func import_paths(paths : Array[String], base_folder : String = "/") -> Array[FileData]:
	var found : Dictionary = _scan_paths(paths, base_folder)
	if found.is_empty(): return []
	var existing : Dictionary = {}
	for f : FileData in FileLogic.files.values(): existing[f.path] = true
	var entries : Array[Dictionary] = []
	for path : String in found.keys():
		if existing.has(path): continue
		var doc : AsepriteDocument = _load_cached(path, false)
		if doc != null && doc.get_frame_count() > 0:
			entries.append({ "path": path, "folder": str(found[path]), "doc": doc })
	if entries.is_empty(): return []

	var imported : Array[FileData] = []
	UndoManager.create_action("Import Aseprite file(s)")
	for e : Dictionary in entries:
		_ensure_folder(str(e["folder"]))
		var doc : AsepriteDocument = e["doc"] as AsepriteDocument
		var s : AsepriteSettings = _default_settings()
		if doc.tags.size() == 1: s.tag_name = str(doc.tags[0].get("name", ""))
		imported.append(_queue_create_file(str(e["path"]), str(e["path"]).get_file(), str(e["folder"]), doc, s))
	UndoManager.commit_action()
	_save_project_settings()
	files_changed.emit()
	NotificationManager.info("Imported Aseprite: " + imported[0].nickname if imported.size() == 1 else "Imported %d Aseprite files." % imported.size())
	return imported


func show_properties_for_file(file_id : int, focus_right_panel : bool = true) -> void:
	if !FileLogic.has(file_id): return
	file_selected.emit(file_id)
	var docked : Control = WorkspaceManager.active_panels.get("AsepriteImporter")
	if docked != null && is_instance_valid(docked) && docked.is_visible_in_tree(): return
	if focus_right_panel && _ui_hook != null: _ui_hook.call("show_in_effects_panel", file_id)


func _ensure_folder(vfolder : String) -> void:
	var running : String = "/"
	for part : String in vfolder.split("/", false):
		running += part + "/"
		if !FolderLogic.folders.has(running): FolderLogic._add(running)


func _queue_create_file(path : String, nickname : String, folder : String, doc : AsepriteDocument, s : AsepriteSettings) -> FileData:
	var f := FileData.new()
	f.id = FileLogic.get_new_id()
	f.path = path
	f.type = Type.SCENE
	f.nickname = nickname
	f.folder = folder
	f.modified_time = FileAccess.get_modified_time(path)
	f.duration = compute_duration_frames(doc, s, Project.get_framerate())
	UndoManager.add_do(_restore_file.bind(f, s))
	UndoManager.add_undo(FileLogic._delete.bind(f))
	return f


func _refresh_file(file : FileData, doc : AsepriteDocument, s : AsepriteSettings, emit_update : bool) -> void:
	if doc != null:
		file.duration = compute_duration_frames(doc, s, Project.get_framerate())
		_update_thumbnail(file, doc, s)
	if emit_update:
		file_updated.emit(file.id)
		if Project.is_loaded: EditorCore.set_frame(EditorCore.frame_nr)


func _build_scene_template() -> void:
	_scene_template = GoZenModuleScene.new()
	_scene_template.default_duration = 60
	_scene_template.min_duration = 1
	_scene_template.max_duration = -1
	_scene_template.scene = load(SCENE_PATH) as PackedScene
	var specs : Array = [
		["single_frame", "Single Frame", false, null, null, 0.0, false, true, "Freeze this clip on a single frame."],
		["frame_index", "Frame Index", 0, 0, 9999, 1.0, false, true, "0-based frame index when Single Frame is enabled."],
		["tag_override", "Tag Override", "", null, null, 0.0, false, false, "Optional animation tag override for this clip."],
		["speed_scale", "Speed Scale", 1.0, 0.0, 10.0, 0.05, true, true, "Speed multiplier on top of the file import speed."],
		["frame_offset", "Frame Offset", 0, -500, 500, 1.0, true, true, "Offset the starting animation frame index."],
		["flip_h", "Flip Horizontal", false, null, null, 0.0, true, true, ""],
		["flip_v", "Flip Vertical", false, null, null, 0.0, true, true, ""],
		["tint", "Tint", Color.WHITE, null, null, 0.0, true, true, ""],
	]
	var params : Array[EffectParam] = []
	for s : Array in specs:
		var p := EffectParam.new()
		p.id = str(s[0])
		p.nickname = str(s[1])
		p.default_value = s[2]
		if s[3] != null:
			p.min_value = s[3]
		if s[4] != null:
			p.max_value = s[4]
		p.step = float(s[5])
		p.has_slider = bool(s[6])
		p.keyframeable = bool(s[7])
		p.tooltip = str(s[8])
		params.append(p)
	_scene_template.params = params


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
	if doc != null: _update_thumbnail(file, doc, s)
	_ui_hook.call("attach_tree_button", file.id)


func _load_cached(path : String, force_reload : bool) -> AsepriteDocument:
	if !FileAccess.file_exists(path): return null
	var mtime : int = FileAccess.get_modified_time(path)
	if !force_reload && _documents.has(path):
		var c : Dictionary = _documents[path] as Dictionary
		if int(c.get("mtime", -1)) == mtime && c.get("doc") is AsepriteDocument: return c["doc"] as AsepriteDocument
	var doc : AsepriteDocument = AsepriteParser.parse_file(path)
	if doc != null: _documents[path] = { "mtime": mtime, "doc": doc }
	return doc


func _scan_paths(paths : Array[String], base_folder : String) -> Dictionary:
	var result : Dictionary = {}
	var queue : Array[Dictionary] = []
	var base : String = ("/" if !base_folder.begins_with("/") else "") + base_folder + ("" if base_folder.ends_with("/") else "/")
	for raw : String in paths:
		var p : String = raw.replace("\\", "/")
		if FileAccess.file_exists(p) && AsepriteParser.is_supported_file(p): result[p] = base
		elif DirAccess.dir_exists_absolute(p): queue.append({ "path": p, "virtual": base + p.trim_suffix("/").get_file() + "/" })
	while !queue.is_empty():
		var cur : Dictionary = queue.pop_front()
		var dp : String = str(cur["path"])
		var vp : String = str(cur["virtual"])
		for fn : String in DirAccess.get_files_at(dp):
			if AsepriteParser.is_supported_file(dp.path_join(fn)): result[dp.path_join(fn)] = vp
		for sub : String in DirAccess.get_directories_at(dp):
			if !sub.begins_with("."): queue.append({ "path": dp.path_join(sub), "virtual": vp + sub + "/" })
	return result


func _update_thumbnail(file : FileData, doc : AsepriteDocument, s : AsepriteSettings) -> void:
	if doc == null || doc.get_frame_count() == 0: return
	var idx : int = clampi(s.single_frame_index, 0, doc.get_frame_count() - 1) if s.single_frame else 0
	if !s.single_frame:
		var seq : Array[Dictionary] = doc.get_playback_sequence(s.tag_name, s.direction)
		idx = int(seq[0].get("frame_index", 0)) if !seq.is_empty() else 0
	var src : Image = doc.composite_frame(idx, s.layer_visibility, s.include_hidden_layers, s.slice_name)
	if src == null || src.is_empty(): return
	var canvas := Image.create_empty(107, 60, false, Image.FORMAT_RGBA8)
	canvas.fill(s.background_color if s.background_mode == AsepriteSettings.BackgroundMode.SOLID_COLOR else Color(0.12, 0.12, 0.14))
	var sf : float = minf(107.0 / float(maxi(1, src.get_width())), 60.0 / float(maxi(1, src.get_height())))
	var nw : int = maxi(1, roundi(src.get_width() * sf))
	var nh : int = maxi(1, roundi(src.get_height() * sf))
	var scaled : Image = src.duplicate() as Image
	scaled.resize(nw, nh, Image.INTERPOLATE_NEAREST if s.filter_mode == AsepriteSettings.FilterMode.NEAREST else Image.INTERPOLATE_BILINEAR)
	canvas.blend_rect(scaled, Rect2i(0, 0, nw, nh), Vector2i((107 - nw) / 2, (60 - nh) / 2))
	if canvas.save_webp(Thumbnailer.folder_files.path_join(Thumbnailer.FILE_NAME % file.id)) == OK:
		Threader.mutex.lock()
		Thumbnailer.data[file.path] = file.id
		Thumbnailer._save_data()
		Threader.mutex.unlock()
	if _ui_hook == null || !bool(_ui_hook.call("set_tree_icon", file.id, ImageTexture.create_from_image(canvas))):
		Thumbnailer.thumb_generated.emit(file)


func _connect_dialog(dlg : FileDialog) -> void:
	dlg.dir_selected.connect(func(p : String) -> void: import_paths([p]))
	dlg.file_selected.connect(func(p : String) -> void: import_paths([p]))
	dlg.files_selected.connect(func(ps : PackedStringArray) -> void:
		var arr : Array[String] = []
		arr.assign(ps)
		import_paths(arr))


func _settings_file_path(project_path : String = "") -> String:
	var dir_path : String = Utils.get_config_dir().path_join(MODULE_FOLDER)
	DirAccess.make_dir_recursive_absolute(dir_path)
	var eff : String = project_path if !project_path.is_empty() else Project.get_project_path()
	return dir_path.path_join("unsaved.json" if eff.is_empty() else eff.md5_text() + ".json")


func _save_project_settings() -> void:
	if !Project.is_loaded: return
	var cur : String = Project.get_project_path()
	var by_id : Dictionary = {}
	var by_path : Dictionary = {}
	for fid : Variant in _settings.keys():
		var file : FileData = FileLogic.get_data(int(fid))
		if file != null:
			var data : Dictionary = (_settings[fid] as AsepriteSettings).to_dict()
			by_id[str(fid)] = data
			by_path[file.path] = data
	var f : FileAccess = FileAccess.open(_settings_file_path(cur), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({ "project_path": cur, "files": by_id, "paths": by_path }, "\t"))
		f.close()
		_last_project_path = cur


func _on_project_ready() -> void:
	_textures.clear()
	_settings.clear()
	var sp : String = _settings_file_path()
	var parsed : Variant = JSON.parse_string(FileAccess.get_file_as_string(sp)) if FileAccess.file_exists(sp) else {}
	var saved : Dictionary = parsed as Dictionary if parsed is Dictionary else {}
	var by_id : Dictionary = saved.get("files", {}) as Dictionary
	var by_path : Dictionary = saved.get("paths", {}) as Dictionary
	var hydrated : bool = false
	for file : FileData in FileLogic.files.values():
		if !is_aseprite_file(file): continue
		var s : AsepriteSettings = _default_settings()
		var raw : Variant = by_id.get(str(file.id), by_path.get(file.path, {}))
		if raw is Dictionary && !(raw as Dictionary).is_empty(): s.from_dict(raw as Dictionary)
		_settings[file.id] = s
		FileLogic.data[file.id] = _scene_template
		_refresh_file(file, _load_cached(file.path, false), s, false)
		_ui_hook.call("attach_tree_button", file.id)
		hydrated = true
	if hydrated:
		EffectsHandler.sync_project_effects(Project.data.clips, Project.data.files)
		for clip : ClipData in ClipLogic.clips.values(): _ui_hook.call("rename_clip_effect", clip)
		EffectsHandler.effects_updated.emit()
	_last_project_path = Project.get_project_path()
	files_changed.emit()


func _on_framerate_changed() -> void:
	for f : FileData in get_aseprite_files():
		var doc : AsepriteDocument = get_document(f.id)
		if doc != null:
			f.duration = compute_duration_frames(doc, get_settings(f.id), Project.get_framerate())
			file_updated.emit(f.id)


func _on_files_dropped(dropped : PackedStringArray) -> void:
	var arr : Array[String] = []
	arr.assign(dropped)
	(func() -> void: import_paths(arr, FileLogic.current_drop_folder if !FileLogic.current_drop_folder.is_empty() else "/")).call_deferred()
