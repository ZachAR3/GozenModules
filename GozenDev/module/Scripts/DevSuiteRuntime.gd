extends Node


const MODULE_FOLDER : String = "gozen_dev"
const SCENE_PATH : String = "res://modules/gozen_dev/Scenes/DevClipScene.tscn"
const PATH_PREFIX : String = "temp://gozen_dev/"
const PANEL_NAME : String = "DevSuite"

signal selection_changed(file_id : int, clip_id : int)
signal config_updated(file_id : int)

static var instance : Node = null

var _configs : Dictionary = {}
var _scene_template : GoZenModuleScene = null
var _last_project_path : String = ""
var _dock_attempts : int = 0
var _selected_file_id : int = -1
var _selected_clip_id : int = -1


func _ready() -> void:
	instance = self
	_build_scene_template()
	Project.project_ready.connect(_on_project_ready)
	FileLogic.deleted.connect(_on_file_deleted)
	ClipLogic.selected.connect(_on_clip_selected)

	var sync_timer := Timer.new()
	sync_timer.wait_time = 2.0
	sync_timer.autostart = true
	sync_timer.timeout.connect(func() -> void:
		var cur : String = Project.get_project_path()
		if !_configs.is_empty() && !cur.is_empty() && cur != _last_project_path: _save_project_configs())
	add_child(sync_timer)
	if bool(get_setting("auto_dock_right", true)):
		_try_auto_dock.call_deferred()


func _exit_tree() -> void:
	if instance == self: instance = null


static func ensure_initialized() -> void:
	if instance != null && is_instance_valid(instance): return
	var loop : MainLoop = Engine.get_main_loop()
	if !(loop is SceneTree): return
	var root : Window = (loop as SceneTree).root
	var host : Node = root.get_node_or_null("WorkspaceManager")
	if host == null: host = root
	var existing : Node = host.get_node_or_null("DevSuiteRuntime")
	if existing != null:
		instance = existing
		return
	var rt : Node = (load("res://modules/gozen_dev/Scripts/DevSuiteRuntime.gd") as GDScript).new() as Node
	rt.name = "DevSuiteRuntime"
	host.add_child.call_deferred(rt)


func get_setting(setting_id : String, default_val : Variant) -> Variant:
	return Settings.get_module_setting(MODULE_FOLDER, setting_id, default_val)


func is_dev_file(file : FileData) -> bool:
	return file != null && file.type == Type.SCENE && file.path.begins_with(PATH_PREFIX)


func get_config(file_id : int) -> Dictionary:
	return _configs.get(file_id, {}) as Dictionary


func get_selected_file_id() -> int:
	return _selected_file_id


func get_selected_clip_id() -> int:
	return _selected_clip_id


func create_clip_on_timeline(title : String, config : Dictionary, duration_sec : float = -1.0) -> Dictionary:
	if !Project.is_loaded:
		NotificationManager.warning("Open or create a GoZen project first.")
		return {}

	var dur_s : float = duration_sec if duration_sec > 0.0 else float(get_setting("default_duration_sec", 5.0))
	var duration_frames : int = maxi(1, int(round(dur_s * maxf(1.0, Project.get_framerate()))))
	var file := FileData.new()
	file.id = FileLogic.get_new_id()
	file.path = PATH_PREFIX + "%d_%d" % [Time.get_ticks_msec(), randi() % 100000]
	file.type = Type.SCENE
	file.nickname = title if !title.is_empty() else "GoZen Dev Clip"
	file.folder = "/"
	file.duration = duration_frames

	var cfg : Dictionary = config.duplicate(true)
	_configs[file.id] = cfg
	FileLogic.files[file.id] = file
	FileLogic.data[file.id] = _scene_template
	Project.unsaved_changes = true
	FileLogic.added.emit(file)
	_generate_thumbnail(file, cfg)

	var start_frame : int = maxi(0, EditorCore.frame_nr)
	var track_idx : int = _find_free_track(start_frame, duration_frames)
	var req := RequestClipAdd.new()
	req.file = file
	req.type = Type.SCENE
	req.track = track_idx
	req.frame = start_frame
	ClipLogic.add([req])

	var created : ClipData = null
	for c : ClipData in ClipLogic.clips.values():
		if c.file == file.id && c.start == start_frame && c.track == track_idx:
			created = c
			break
	if created != null:
		_selected_file_id = file.id
		_selected_clip_id = created.id
		ClipLogic.selected.emit(created)

	_save_project_configs()
	EditorCore.set_frame(EditorCore.frame_nr)
	NotificationManager.info("Added '%s' to Track 1." % file.nickname if track_idx == 0 else "Added '%s' to Track %d (drag above video track to overlay)." % [file.nickname, track_idx + 1])
	return { "file_id": file.id, "clip_id": created.id if created != null else -1, "track": track_idx }


func update_file_config(file_id : int, title : String, config : Dictionary) -> bool:
	var file : FileData = FileLogic.get_data(file_id)
	if !is_dev_file(file): return false
	var cfg : Dictionary = config.duplicate(true)
	_configs[file_id] = cfg
	if !title.is_empty(): file.nickname = title
	FileLogic.data[file_id] = _scene_template
	_generate_thumbnail(file, cfg)
	_save_project_configs()
	config_updated.emit(file_id)
	if Project.is_loaded: EditorCore.set_frame(EditorCore.frame_nr)
	return true


func _build_scene_template() -> void:
	_scene_template = GoZenModuleScene.new()
	_scene_template.default_duration = 150
	_scene_template.min_duration = 1
	_scene_template.max_duration = -1
	_scene_template.scene = load(SCENE_PATH) as PackedScene
	var specs : Array = [
		["use_manual_progress", "Manual Progress", "Enable to animate progress with keyframes instead of auto-playing across clip duration.", false, false, 0.0, 0.0, 0.0],
		["progress", "Progress", "Manual animation progress (0.0 to 1.0) when Manual Progress is enabled.", 1.0, true, 0.0, 1.0, 0.01],
		["bg_opacity", "Background Opacity", "Opacity of the window/card background (0 = transparent overlay over footage).", 0.94, true, 0.0, 1.0, 0.02],
		["zoom", "Content Zoom", "Scale factor for the rendered diagram or code card.", 1.0, true, 0.4, 2.0, 0.05],
		["focus_line", "Focus Line (Code)", "Highlight a specific 1-based line in Code mode (0 = use clip setting).", 0, true, 0, 200, 1.0],
	]
	var params : Array[EffectParam] = []
	for s : Array in specs:
		var p := EffectParam.new()
		p.id = str(s[0])
		p.nickname = str(s[1])
		p.tooltip = str(s[2])
		p.default_value = s[3]
		p.keyframeable = bool(s[4])
		if bool(s[4]):
			p.min_value = s[5]
			p.max_value = s[6]
			p.step = float(s[7])
		params.append(p)
	_scene_template.params = params


func _find_free_track(start_frame : int, duration : int) -> int:
	var end_frame : int = start_frame + duration
	var track_count : int = maxi(1, TrackLogic.tracks.size())
	for t : int in track_count:
		if !ClipLogic.clips.values().any(func(c : ClipData) -> bool: return c.track == t && c.start < end_frame && (c.start + c.duration) > start_frame):
			return t
	return track_count


func _generate_thumbnail(file : FileData, cfg : Dictionary) -> void:
	var accents : Dictionary = { "math": Color("#a6e3a1"), "algo": Color("#cba6f7"), "gamedev": Color("#fab387") }
	var accent : Color = accents.get(str(cfg.get("category", "code")), Color("#569cd6")) as Color
	var img := Image.create_empty(107, 60, false, Image.FORMAT_RGBA8)
	img.fill(Color("#1e1e2e"))
	img.fill_rect(Rect2i(0, 0, 107, 8), accent)
	img.fill_rect(Rect2i(12, 18, 83, 4), Color(accent, 0.75))
	img.fill_rect(Rect2i(12, 28, 60, 4), Color("#cdd6f4"))
	img.fill_rect(Rect2i(12, 38, 72, 4), Color("#7f849c"))
	if img.save_webp(Thumbnailer.folder_files.path_join(Thumbnailer.FILE_NAME % file.id)) == OK:
		Threader.mutex.lock()
		Thumbnailer.data[file.path] = file.id
		Thumbnailer._save_data()
		Threader.mutex.unlock()
	Thumbnailer.thumb_generated.emit(file)


func _try_auto_dock() -> void:
	if !bool(get_setting("auto_dock_right", true)): return
	var panel : Control = WorkspaceManager.active_panels.get(PANEL_NAME) as Control
	var effects : Control = WorkspaceManager.active_panels.get("EffectsPanel") as Control
	if panel == null || effects == null || !effects.is_inside_tree() || !(effects.get_parent() is TabContainer):
		_dock_attempts += 1
		if _dock_attempts < 25: get_tree().create_timer(0.25).timeout.connect(_try_auto_dock)
		return
	if !effects.tree_entered.is_connected(_on_effects_entered): effects.tree_entered.connect(_on_effects_entered)
	if panel.is_inside_tree(): return
	var tabs : TabContainer = effects.get_parent() as TabContainer
	var prev : int = tabs.current_tab
	if panel.get_parent() != null: panel.get_parent().remove_child(panel)
	tabs.add_child(panel)
	tabs.tabs_visible = true
	if prev >= 0 && prev < tabs.get_tab_count(): tabs.current_tab = prev


func _on_effects_entered() -> void:
	_dock_attempts = 0
	_try_auto_dock.call_deferred()


func _configs_file_path(project_path : String = "") -> String:
	var dir_path : String = Utils.get_config_dir().path_join(MODULE_FOLDER)
	DirAccess.make_dir_recursive_absolute(dir_path)
	var eff : String = project_path if !project_path.is_empty() else Project.get_project_path()
	return dir_path.path_join("unsaved.json" if eff.is_empty() else eff.md5_text() + ".json")


func _save_project_configs() -> void:
	if !Project.is_loaded: return
	var cur : String = Project.get_project_path()
	var by_id : Dictionary = {}
	var by_path : Dictionary = {}
	for fid : Variant in _configs.keys():
		var file : FileData = FileLogic.get_data(int(fid))
		if file != null:
			by_id[str(fid)] = _configs[fid]
			by_path[file.path] = _configs[fid]
	var f : FileAccess = FileAccess.open(_configs_file_path(cur), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({ "project_path": cur, "files": by_id, "paths": by_path }, "\t"))
		f.close()
		_last_project_path = cur


func _set_selection(fid : int, cid : int) -> void:
	_selected_file_id = fid
	_selected_clip_id = cid
	selection_changed.emit(fid, cid)


func _on_project_ready() -> void:
	_configs.clear()
	_selected_file_id = -1
	_selected_clip_id = -1
	var p : String = _configs_file_path()
	var parsed : Variant = JSON.parse_string(FileAccess.get_file_as_string(p)) if FileAccess.file_exists(p) else {}
	var saved : Dictionary = parsed as Dictionary if parsed is Dictionary else {}
	var by_id : Dictionary = saved.get("files", {}) as Dictionary
	var by_path : Dictionary = saved.get("paths", {}) as Dictionary
	var hydrated : bool = false
	for file : FileData in FileLogic.files.values():
		if !is_dev_file(file): continue
		var raw : Variant = by_id.get(str(file.id), by_path.get(file.path, {}))
		var cfg : Dictionary = (raw as Dictionary).duplicate(true) if raw is Dictionary else {}
		_configs[file.id] = cfg
		FileLogic.data[file.id] = _scene_template
		_generate_thumbnail(file, cfg)
		hydrated = true
	if hydrated:
		EffectsHandler.sync_project_effects(Project.data.clips, Project.data.files)
		EffectsHandler.effects_updated.emit()
	_last_project_path = Project.get_project_path()
	selection_changed.emit(-1, -1)


func _on_file_deleted(file_id : int) -> void:
	if _configs.erase(file_id):
		if _selected_file_id == file_id: _set_selection(-1, -1)
		_save_project_configs()


func _on_clip_selected(clip : ClipData) -> void:
	if clip != null && is_dev_file(FileLogic.get_data(clip.file)):
		_set_selection(clip.file, clip.id)
	else:
		_set_selection(-1, -1)
