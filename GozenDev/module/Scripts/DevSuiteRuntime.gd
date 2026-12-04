extends Node


# Constants

const MODULE_FOLDER : String = "gozen_dev"
const SCENE_PATH : String = "res://modules/gozen_dev/Scenes/DevClipScene.tscn"
const PATH_PREFIX : String = "temp://gozen_dev/"
const PANEL_NAME : String = "DevSuite"


# Signals

signal selection_changed(file_id : int, clip_id : int)
signal config_updated(file_id : int)


# Static instance

static var instance : Node = null


# Internal variables

var _configs : Dictionary = {} # file_id -> Dictionary
var _scene_template : GoZenModuleScene = null
var _last_project_path : String = ""
var _dock_attempts : int = 0
var _selected_file_id : int = -1
var _selected_clip_id : int = -1


# Godot functions

func _ready() -> void:
	instance = self
	_build_scene_template()

	Project.project_ready.connect(_on_project_ready)
	FileLogic.deleted.connect(_on_file_deleted)
	ClipLogic.selected.connect(_on_clip_selected)

	var sync_timer := Timer.new()
	sync_timer.wait_time = 2.0
	sync_timer.autostart = true
	sync_timer.timeout.connect(_sync_project_path)
	add_child(sync_timer)

	if bool(get_setting("auto_dock_right", true)):
		call_deferred("_try_auto_dock")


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

	var existing : Node = host.get_node_or_null("DevSuiteRuntime")
	if existing != null:
		instance = existing
		return

	var script_res : GDScript = load("res://modules/gozen_dev/Scripts/DevSuiteRuntime.gd") as GDScript
	var runtime : Node = script_res.new() as Node
	runtime.name = "DevSuiteRuntime"
	host.add_child.call_deferred(runtime)


func get_setting(setting_id : String, default_val : Variant) -> Variant:
	for module : GoZenModule in ModuleManager.loaded_gozen_modules:
		if module.resource_path.get_base_dir().get_file() == MODULE_FOLDER:
			for s : GoZenModuleSetting in module.settings:
				if s.id == setting_id:
					return Settings.get_module_setting(module.name, setting_id, default_val)
	return default_val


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

	var fps : float = maxf(1.0, Project.get_framerate())
	var dur_s : float = duration_sec if duration_sec > 0.0 else float(get_setting("default_duration_sec", 5.0))
	var duration_frames : int = maxi(1, int(round(dur_s * fps)))
	var uid : String = "%d_%d" % [Time.get_ticks_msec(), randi() % 100000]

	var file := FileData.new()
	file.id = FileLogic.get_new_id()
	file.path = PATH_PREFIX + uid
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

	# Place on the top-most free video track at playhead
	var start_frame : int = maxi(0, EditorCore.frame_nr)
	var track_idx : int = _find_free_track(start_frame, duration_frames)
	var req := RequestClipAdd.new()
	req.file = file
	req.type = Type.SCENE
	req.track = track_idx
	req.frame = start_frame
	ClipLogic.add([req])

	var created_clip : ClipData = null
	for c : ClipData in ClipLogic.clips.values():
		if c.file == file.id && c.start == start_frame && c.track == track_idx:
			created_clip = c
			break

	if created_clip != null:
		_selected_file_id = file.id
		_selected_clip_id = created_clip.id
		ClipLogic.selected.emit(created_clip)

	_save_project_configs()
	EditorCore.set_frame(EditorCore.frame_nr)
	if track_idx == 0:
		NotificationManager.info("Added '%s' to Track 1." % file.nickname)
	else:
		NotificationManager.info("Added '%s' to Track %d (drag above video track to overlay)." % [file.nickname, track_idx + 1])

	return {
		"file_id": file.id,
		"clip_id": created_clip.id if created_clip != null else -1,
		"track": track_idx,
	}


func update_file_config(file_id : int, title : String, config : Dictionary) -> bool:
	var file : FileData = FileLogic.get_data(file_id)
	if !is_dev_file(file):
		return false

	var cfg : Dictionary = config.duplicate(true)
	_configs[file_id] = cfg
	if !title.is_empty():
		file.nickname = title
	FileLogic.data[file_id] = _scene_template
	_generate_thumbnail(file, cfg)
	_save_project_configs()

	config_updated.emit(file_id)
	if Project.is_loaded:
		EditorCore.set_frame(EditorCore.frame_nr)
	return true


# Internal functions

func _build_scene_template() -> void:
	_scene_template = GoZenModuleScene.new()
	_scene_template.default_duration = 150
	_scene_template.min_duration = 1
	_scene_template.max_duration = -1
	_scene_template.scene = load(SCENE_PATH) as PackedScene

	var p_manual := EffectParam.new()
	p_manual.id = "use_manual_progress"
	p_manual.nickname = "Manual Progress"
	p_manual.tooltip = "Enable to animate progress with keyframes instead of auto-playing across clip duration."
	p_manual.default_value = false
	p_manual.keyframeable = false

	var p_prog := EffectParam.new()
	p_prog.id = "progress"
	p_prog.nickname = "Progress"
	p_prog.tooltip = "Manual animation progress (0.0 to 1.0) when Manual Progress is enabled."
	p_prog.default_value = 1.0
	p_prog.min_value = 0.0
	p_prog.max_value = 1.0
	p_prog.step = 0.01
	p_prog.keyframeable = true

	var p_bg := EffectParam.new()
	p_bg.id = "bg_opacity"
	p_bg.nickname = "Background Opacity"
	p_bg.tooltip = "Opacity of the window/card background (0 = transparent overlay over footage)."
	p_bg.default_value = 0.94
	p_bg.min_value = 0.0
	p_bg.max_value = 1.0
	p_bg.step = 0.02
	p_bg.keyframeable = true

	var p_zoom := EffectParam.new()
	p_zoom.id = "zoom"
	p_zoom.nickname = "Content Zoom"
	p_zoom.tooltip = "Scale factor for the rendered diagram or code card."
	p_zoom.default_value = 1.0
	p_zoom.min_value = 0.4
	p_zoom.max_value = 2.0
	p_zoom.step = 0.05
	p_zoom.keyframeable = true

	var p_focus := EffectParam.new()
	p_focus.id = "focus_line"
	p_focus.nickname = "Focus Line (Code)"
	p_focus.tooltip = "Highlight a specific 1-based line in Code mode (0 = use clip setting)."
	p_focus.default_value = 0
	p_focus.min_value = 0
	p_focus.max_value = 200
	p_focus.step = 1.0
	p_focus.keyframeable = true

	_scene_template.params = [p_manual, p_prog, p_bg, p_zoom, p_focus]


func _find_free_track(start_frame : int, duration : int) -> int:
	var end_frame : int = start_frame + duration
	var track_count : int = maxi(1, TrackLogic.tracks.size())
	for t : int in track_count:
		var blocked := false
		for c : ClipData in ClipLogic.clips.values():
			if c.track != t:
				continue
			if c.start < end_frame && (c.start + c.duration) > start_frame:
				blocked = true
				break
		if !blocked:
			return t
	return track_count


func _generate_thumbnail(file : FileData, cfg : Dictionary) -> void:
	var mode : String = str(cfg.get("category", "code"))
	var accent := Color("#569cd6")
	match mode:
		"math": accent = Color("#a6e3a1")
		"algo": accent = Color("#cba6f7")
		"gamedev": accent = Color("#fab387")

	var img := Image.create_empty(107, 60, false, Image.FORMAT_RGBA8)
	img.fill(Color("#1e1e2e"))
	for x : int in 107:
		for y : int in 8:
			img.set_pixel(x, y, accent)
	for x : int in range(12, 95):
		for y : int in range(18, 22):
			img.set_pixel(x, y, Color(accent.r, accent.g, accent.b, 0.75))
	for x : int in range(12, 72):
		for y : int in range(28, 32):
			img.set_pixel(x, y, Color("#cdd6f4"))
	for x : int in range(12, 84):
		for y : int in range(38, 42):
			img.set_pixel(x, y, Color("#7f849c"))

	var save_path : String = Thumbnailer.folder_files.path_join(Thumbnailer.FILE_NAME % file.id)
	if img.save_webp(save_path) == OK:
		Threader.mutex.lock()
		Thumbnailer.data[file.path] = file.id
		Thumbnailer._save_data()
		Threader.mutex.unlock()
	Thumbnailer.thumb_generated.emit(file)


func _try_auto_dock() -> void:
	if !bool(get_setting("auto_dock_right", true)):
		return
	var panel : Control = WorkspaceManager.active_panels.get(PANEL_NAME) as Control
	var effects : Control = WorkspaceManager.active_panels.get("EffectsPanel") as Control
	if panel == null || effects == null || !effects.is_inside_tree() || !(effects.get_parent() is TabContainer):
		_dock_attempts += 1
		if _dock_attempts < 25:
			get_tree().create_timer(0.25).timeout.connect(_try_auto_dock)
		return

	if !effects.tree_entered.is_connected(_on_effects_entered):
		effects.tree_entered.connect(_on_effects_entered)

	if panel.is_inside_tree():
		return

	var tabs : TabContainer = effects.get_parent() as TabContainer
	var prev_tab : int = tabs.current_tab
	if panel.get_parent() != null:
		panel.get_parent().remove_child(panel)
	tabs.add_child(panel)
	tabs.tabs_visible = true
	if prev_tab >= 0 && prev_tab < tabs.get_tab_count():
		tabs.current_tab = prev_tab


func _on_effects_entered() -> void:
	_dock_attempts = 0
	_try_auto_dock.call_deferred()


func _configs_file_path(project_path : String = "") -> String:
	var dir_path : String = Utils.get_config_dir().path_join(MODULE_FOLDER)
	if !DirAccess.dir_exists_absolute(dir_path):
		DirAccess.make_dir_recursive_absolute(dir_path)
	var effective : String = project_path if !project_path.is_empty() else Project.get_project_path()
	return dir_path.path_join("unsaved.json" if effective.is_empty() else effective.md5_text() + ".json")


func _save_project_configs() -> void:
	var current_path : String = Project.get_project_path()
	var by_id : Dictionary = {}
	var by_path : Dictionary = {}
	for fid : Variant in _configs.keys():
		var file : FileData = FileLogic.get_data(int(fid))
		if file == null:
			continue
		by_id[str(fid)] = _configs[fid]
		by_path[file.path] = _configs[fid]

	var f : FileAccess = FileAccess.open(_configs_file_path(current_path), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({ "project_path": current_path, "files": by_id, "paths": by_path }, "\t"))
		f.close()
		_last_project_path = current_path


func _load_project_configs() -> Dictionary:
	var path : String = _configs_file_path()
	if !FileAccess.file_exists(path):
		return {}
	var parsed : Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed as Dictionary if parsed is Dictionary else {}


# Signal functions

func _sync_project_path() -> void:
	var current : String = Project.get_project_path()
	if !_configs.is_empty() && !current.is_empty() && current != _last_project_path:
		_save_project_configs()


func _on_project_ready() -> void:
	_configs.clear()
	_selected_file_id = -1
	_selected_clip_id = -1

	var saved : Dictionary = _load_project_configs()
	var by_id : Dictionary = saved.get("files", {}) as Dictionary
	var by_path : Dictionary = saved.get("paths", {}) as Dictionary
	var hydrated := false

	for file : FileData in FileLogic.files.values():
		if !is_dev_file(file):
			continue
		var cfg : Dictionary = {}
		if by_id.has(str(file.id)):
			cfg = (by_id[str(file.id)] as Dictionary).duplicate(true)
		elif by_path.has(file.path):
			cfg = (by_path[file.path] as Dictionary).duplicate(true)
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
		if _selected_file_id == file_id:
			_selected_file_id = -1
			_selected_clip_id = -1
			selection_changed.emit(-1, -1)
		_save_project_configs()


func _on_clip_selected(clip : ClipData) -> void:
	if clip != null:
		var file : FileData = FileLogic.get_data(clip.file)
		if is_dev_file(file):
			_selected_file_id = file.id
			_selected_clip_id = clip.id
			selection_changed.emit(_selected_file_id, _selected_clip_id)
			return
	_selected_file_id = -1
	_selected_clip_id = -1
	selection_changed.emit(-1, -1)
