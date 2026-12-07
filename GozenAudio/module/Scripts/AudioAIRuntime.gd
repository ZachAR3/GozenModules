extends Node


const AudioToolManager = preload("res://modules/gozen_audio/Scripts/AudioToolManager.gd")
const AudioJobRunner = preload("res://modules/gozen_audio/Scripts/AudioJobRunner.gd")

const MODULE_FOLDER : String = "gozen_audio"
const ORIGINS_PATH : String = "user://gozen_audio/origins.json"

signal sources_changed
signal selection_changed(clip : ClipData)

static var instance : Node = null

var tools : Node = null
var runner : Node = null
var selected_clip_id : int = -1

var _origins : Dictionary = {}
var _dock_timer : Timer = null


func _ready() -> void:
	instance = self
	var abs_p : String = ProjectSettings.globalize_path(ORIGINS_PATH)
	if FileAccess.file_exists(abs_p):
		var parsed : Variant = JSON.parse_string(FileAccess.get_file_as_string(abs_p))
		if parsed is Dictionary: _origins = parsed as Dictionary

	tools = AudioToolManager.new()
	tools.name = "AudioToolManager"
	add_child(tools)
	runner = AudioJobRunner.new()
	runner.name = "AudioJobRunner"
	add_child(runner)

	Project.project_ready.connect(func() -> void:
		sources_changed.emit()
		_try_auto_dock.call_deferred())
	FileLogic.added.connect(func(_f : FileData) -> void: sources_changed.emit())
	FileLogic.deleted.connect(func(_id : int) -> void: sources_changed.emit())
	FileLogic.nickname_changed.connect(func(_f : FileData) -> void: sources_changed.emit())
	ClipLogic.selected.connect(_on_clip_selected)
	ClipLogic.added.connect(func(_c : ClipData) -> void: sources_changed.emit())
	ClipLogic.deleted.connect(func(clip_id : int) -> void:
		if selected_clip_id == clip_id: selected_clip_id = -1
		sources_changed.emit())

	_dock_timer = Timer.new()
	_dock_timer.wait_time = 0.25
	_dock_timer.autostart = true
	_dock_timer.timeout.connect(_try_auto_dock)
	add_child(_dock_timer)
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
	var existing : Node = host.get_node_or_null("AudioAIRuntime")
	if existing != null:
		instance = existing
		return
	var rt : Node = (load("res://modules/gozen_audio/Scripts/AudioAIRuntime.gd") as GDScript).new() as Node
	rt.name = "AudioAIRuntime"
	host.add_child.call_deferred(rt)


func get_audio_capable_files() -> Array[FileData]:
	var result : Array[FileData] = []
	for f : FileData in FileLogic.files.values():
		if f != null && !f.path.is_empty() && !f.path.begins_with("temp://") && (f.type & Type.GROUP_AUDIO) != 0:
			result.append(f)
	result.sort_custom(func(a : FileData, b : FileData) -> bool: return a.nickname.naturalnocasecmp_to(b.nickname) < 0)
	return result


func get_selected_audio_clip() -> ClipData:
	if selected_clip_id != -1 && ClipLogic.has(selected_clip_id):
		var tracked : ClipData = ClipLogic.get_data(selected_clip_id)
		if _is_audio_clip(tracked): return tracked
	for i : int in range(ClipLogic.active_clips.size() - 1, -1, -1):
		var clip : ClipData = ClipLogic.active_clips[i]
		if _is_audio_clip(clip):
			selected_clip_id = clip.id
			return clip
	return null


func register_generated_file(output_path : String, src : Dictionary) -> void:
	if output_path.is_empty() || src.is_empty(): return
	_origins[output_path] = {
		"path": str(src["path"]), "stream_index": int(src.get("stream_index", -1)),
		"start_sec": float(src.get("start_sec", 0.0)), "duration_sec": float(src.get("duration_sec", -1.0)),
		"base_name": str(src.get("base_name", "audio")),
	}
	var abs_p : String = ProjectSettings.globalize_path(ORIGINS_PATH)
	DirAccess.make_dir_recursive_absolute(abs_p.get_base_dir())
	var f : FileAccess = FileAccess.open(abs_p, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_origins, "\t"))
		f.close()


func resolve_original_source(src : Dictionary) -> Dictionary:
	var res : Dictionary = src.duplicate()
	var orig : Dictionary = _origins.get(str(res.get("path", "")), {}) as Dictionary
	var orig_path : String = str(orig.get("path", ""))
	if !orig_path.is_empty() && FileAccess.file_exists(orig_path):
		res["path"] = orig_path
		res["stream_index"] = int(orig.get("stream_index", -1))
		res["start_sec"] = float(orig.get("start_sec", 0.0)) + float(res.get("start_sec", 0.0))
		if float(res.get("duration_sec", -1.0)) <= 0.0: res["duration_sec"] = float(orig.get("duration_sec", -1.0))
		res["base_name"] = str(orig.get("base_name", res.get("base_name", "audio")))
		res["traced_from_generated"] = true
	return res


func get_output_dir(subfolder : String) -> String:
	var proj : String = Project.data.project_path if Project.data != null else ""
	var base : String = proj.get_base_dir().path_join("gozen_audio_out") if !proj.is_empty() else ProjectSettings.globalize_path("user://gozen_audio/output")
	var dir : String = base.path_join(subfolder)
	DirAccess.make_dir_recursive_absolute(dir)
	return dir


func _is_audio_clip(clip : ClipData) -> bool:
	if clip == null || !FileLogic.has(clip.file): return false
	var f : FileData = FileLogic.get_data(clip.file)
	return f != null && (f.type & Type.GROUP_AUDIO) != 0


func _on_clip_selected(clip : ClipData) -> void:
	if _is_audio_clip(clip): selected_clip_id = clip.id
	elif clip == null: selected_clip_id = -1
	selection_changed.emit(get_selected_audio_clip())


func _try_auto_dock() -> void:
	if !bool(Settings.get_module_setting(MODULE_FOLDER, "auto_dock_right", true)):
		_dock_timer.stop()
		return
	var panel : Control = WorkspaceManager.active_panels.get("AudioAI") as Control
	var anchor : Control = WorkspaceManager.active_panels.get("EffectsPanel") as Control
	if anchor == null || !is_instance_valid(anchor) || !anchor.is_inside_tree():
		anchor = WorkspaceManager.active_panels.get("MarkersPanel") as Control
	if panel == null || !is_instance_valid(panel) || anchor == null || !is_instance_valid(anchor) || !anchor.is_inside_tree():
		return
	if !anchor.tree_entered.is_connected(_try_auto_dock):
		anchor.tree_entered.connect(_try_auto_dock, CONNECT_DEFERRED)
	if panel.is_inside_tree():
		_dock_timer.stop()
		return
	var tabs : TabContainer = anchor.get_parent() as TabContainer
	if tabs == null: return
	var prev_tab : int = tabs.current_tab
	if panel.get_parent() != null: panel.get_parent().remove_child(panel)
	tabs.add_child(panel)
	tabs.tabs_visible = true
	if prev_tab >= 0 && prev_tab < tabs.get_tab_count(): tabs.current_tab = prev_tab
	_dock_timer.stop()
