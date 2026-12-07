extends Node


const KeyToolManager = preload("res://modules/gozen_key/Scripts/KeyToolManager.gd")
const KeyJobRunner = preload("res://modules/gozen_key/Scripts/KeyJobRunner.gd")


# Constants

const MODULE_FOLDER : String = "gozen_key"


# Signals

signal sources_changed
signal selection_changed(clip : ClipData)


# Static instance

static var instance : Node = null


# Public references

var tools : Node = null
var runner : Node = null
var selected_clip_id : int = -1
var ignore_selection : bool = false # Set while applying keyed outputs so the new cutout clip doesn't become the source


# Internal variables

var _dock_timer : Timer = null


# Godot functions

func _ready() -> void:
	instance = self

	tools = KeyToolManager.new()
	tools.name = "KeyToolManager"
	add_child(tools)

	runner = KeyJobRunner.new()
	runner.name = "KeyJobRunner"
	add_child(runner)

	Project.project_ready.connect(_on_project_ready)
	FileLogic.added.connect(func(_f : FileData) -> void: sources_changed.emit())
	FileLogic.deleted.connect(func(_id : int) -> void: sources_changed.emit())
	FileLogic.nickname_changed.connect(func(_f : FileData) -> void: sources_changed.emit())
	ClipLogic.selected.connect(_on_clip_selected)
	ClipLogic.added.connect(func(_c : ClipData) -> void: sources_changed.emit())
	ClipLogic.deleted.connect(_on_clip_deleted)

	_dock_timer = Timer.new()
	_dock_timer.wait_time = 0.25
	_dock_timer.autostart = true
	_dock_timer.timeout.connect(_try_auto_dock)
	add_child(_dock_timer)
	_try_auto_dock.call_deferred()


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

	var existing : Node = host.get_node_or_null("KeyRuntime")
	if existing != null:
		instance = existing
		return

	var script_res : GDScript = load("res://modules/gozen_key/Scripts/KeyRuntime.gd") as GDScript
	var runtime : Node = script_res.new() as Node
	runtime.name = "KeyRuntime"
	host.add_child.call_deferred(runtime)


func get_video_files() -> Array[FileData]:
	var result : Array[FileData] = []
	for file : FileData in FileLogic.files.values():
		if file == null || file.path.is_empty() || file.path.begins_with("temp://"):
			continue
		if file.type == Type.VIDEO:
			result.append(file)
	result.sort_custom(func(a : FileData, b : FileData) -> bool:
		return a.nickname.naturalnocasecmp_to(b.nickname) < 0)
	return result


func get_selected_video_clip() -> ClipData:
	if selected_clip_id != -1 && ClipLogic.has(selected_clip_id):
		var tracked : ClipData = ClipLogic.get_data(selected_clip_id)
		if _is_video_clip(tracked):
			return tracked

	for i : int in range(ClipLogic.active_clips.size() - 1, -1, -1):
		var clip : ClipData = ClipLogic.active_clips[i]
		if _is_video_clip(clip):
			selected_clip_id = clip.id
			return clip
	return null


func get_output_dir(subfolder : String) -> String:
	var project_path : String = Project.data.project_path if Project.data != null else ""
	var dir : String = (
			project_path.get_base_dir().path_join("gozen_key_out").path_join(subfolder)
			if !project_path.is_empty()
			else ProjectSettings.globalize_path("user://gozen_key/output").path_join(subfolder))
	DirAccess.make_dir_recursive_absolute(dir)
	return dir


# Internal functions

func _is_video_clip(clip : ClipData) -> bool:
	if clip == null || !FileLogic.has(clip.file):
		return false
	var file : FileData = FileLogic.get_data(clip.file)
	return file != null && file.type == Type.VIDEO && !file.path.begins_with("temp://")


func _try_auto_dock() -> void:
	if !bool(Settings.get_module_setting(MODULE_FOLDER, "auto_dock_right", true)):
		if _dock_timer != null: _dock_timer.stop()
		return

	var panel : Control = WorkspaceManager.active_panels.get("CorridorKey") as Control
	if panel == null || !is_instance_valid(panel):
		return

	var anchor : Control = WorkspaceManager.active_panels.get("EffectsPanel") as Control
	if anchor == null || !is_instance_valid(anchor) || !anchor.is_inside_tree():
		anchor = WorkspaceManager.active_panels.get("MarkersPanel") as Control
	if anchor == null || !is_instance_valid(anchor) || !anchor.is_inside_tree():
		return

	# Re-dock automatically whenever GoZen switches Render -> Edit and reloads EffectsPanel
	if !anchor.tree_entered.is_connected(_on_anchor_entered):
		anchor.tree_entered.connect(_on_anchor_entered)

	if panel.is_inside_tree():
		if _dock_timer != null: _dock_timer.stop()
		return

	var parent : Node = anchor.get_parent()
	if !(parent is TabContainer):
		return

	var tabs : TabContainer = parent as TabContainer
	var prev_tab : int = tabs.current_tab
	if panel.get_parent() != null:
		panel.get_parent().remove_child(panel)
	tabs.add_child(panel)
	tabs.tabs_visible = true
	if prev_tab >= 0 && prev_tab < tabs.get_tab_count():
		tabs.current_tab = prev_tab

	if _dock_timer != null:
		_dock_timer.stop()


# Signal functions

func _on_clip_selected(clip : ClipData) -> void:
	if ignore_selection:
		return
	if _is_video_clip(clip):
		selected_clip_id = clip.id
	elif clip == null:
		selected_clip_id = -1
	selection_changed.emit(get_selected_video_clip())


func _on_clip_deleted(clip_id : int) -> void:
	if selected_clip_id == clip_id:
		selected_clip_id = -1
	sources_changed.emit()


func _on_project_ready() -> void:
	sources_changed.emit()
	_try_auto_dock.call_deferred()


func _on_anchor_entered() -> void:
	_try_auto_dock.call_deferred()
