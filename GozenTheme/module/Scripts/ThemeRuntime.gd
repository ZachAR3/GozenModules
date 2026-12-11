extends Node


const PANEL_SCENE_PATH : String = "res://modules/gozen_theme/Scenes/ThemeMakerPanel.tscn"
const PANEL_NAME : String = "ThemeMaker"
const MENU_ITEM_ID : int = 9001

static var instance : Node = null

var _init_timer : Timer = null
var _menu_hooked : bool = false
var _panel : Control = null


func _ready() -> void:
	if instance != null && instance != self && is_instance_valid(instance):
		queue_free()
		return
	instance = self
	_claim_registered_panel()
	if !OS.has_feature("lite"):
		var cmd_mgr : Node = get_tree().root.get_node_or_null("CommandManager")
		if cmd_mgr != null && cmd_mgr.has_method("register"):
			cmd_mgr.call("register", CommandManager.Command.new("Open theme maker", toggle_theme_maker, ""))
	_init_timer = Timer.new()
	_init_timer.wait_time = 0.25
	_init_timer.autostart = true
	_init_timer.timeout.connect(_try_attach_menu)
	add_child(_init_timer)
	_try_attach_menu.call_deferred()


func _exit_tree() -> void:
	if _panel != null && is_instance_valid(_panel):
		_panel.queue_free()
	_panel = null
	if instance == self:
		instance = null


static func ensure_initialized() -> void:
	if instance != null && is_instance_valid(instance):
		instance.call_deferred("_claim_registered_panel")
		return
	var loop : MainLoop = Engine.get_main_loop()
	if !(loop is SceneTree):
		return
	var root : Window = (loop as SceneTree).root
	var host : Node = root.get_node_or_null("WorkspaceManager")
	if host == null:
		host = root
	var existing : Node = host.get_node_or_null("ThemeRuntime")
	if existing != null:
		instance = existing
		existing.call_deferred("_claim_registered_panel")
		return
	var rt : Node = (load("res://modules/gozen_theme/Scripts/ThemeRuntime.gd") as GDScript).new() as Node
	rt.name = "ThemeRuntime"
	instance = rt
	host.add_child.call_deferred(rt)


func open_theme_maker() -> void:
	var panel : Control = get_panel()
	if panel == null || !panel.is_inside_tree():
		return
	panel.visible = true
	panel.move_to_front()
	if panel.has_method("on_opened"):
		panel.call("on_opened")


func close_theme_maker() -> void:
	if _panel != null && is_instance_valid(_panel):
		_panel.visible = false
		if _panel.has_method("on_closed"):
			_panel.call("on_closed")


func toggle_theme_maker() -> void:
	if _panel != null && is_instance_valid(_panel) && _panel.is_visible_in_tree():
		close_theme_maker()
	else:
		open_theme_maker()


func get_panel() -> Control:
	var host : Control = _find_viewport_host()
	if host == null:
		return null
	if _panel == null || !is_instance_valid(_panel):
		var scene : PackedScene = load(PANEL_SCENE_PATH) as PackedScene
		if scene == null:
			return null
		_panel = scene.instantiate() as Control
		_panel.visible = false
	if _panel.get_parent() != host:
		if _panel.get_parent() != null:
			_panel.get_parent().remove_child(_panel)
		_panel.mouse_filter = Control.MOUSE_FILTER_STOP
		_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		host.add_child(_panel)
	return _panel


func _claim_registered_panel() -> void:
	# Keep ThemeMaker out of WorkspaceManager tabs and prevent duplicates on mid-session updates.
	if !WorkspaceManager.active_panels.has(PANEL_NAME):
		return
	var p : Control = WorkspaceManager.active_panels[PANEL_NAME] as Control
	WorkspaceManager.active_panels.erase(PANEL_NAME)
	if p == null || !is_instance_valid(p):
		return
	if p.get_parent() != null:
		p.get_parent().remove_child(p)
	p.visible = false
	if _panel != null && is_instance_valid(_panel) && _panel != p:
		p.queue_free()
	else:
		_panel = p


func _try_attach_menu() -> void:
	_claim_registered_panel()
	if _menu_hooked:
		_init_timer.stop()
		return
	var pref_menu : PopupMenu = _find_preferences_menu()
	if pref_menu == null:
		return
	if pref_menu.get_item_index(MENU_ITEM_ID) == -1:
		pref_menu.add_separator()
		var icon : Texture2D = load(Library.ICON_FILE_COLOR) as Texture2D
		if icon != null:
			pref_menu.add_icon_item(icon, "Theme maker", MENU_ITEM_ID)
		else:
			pref_menu.add_item("Theme maker", MENU_ITEM_ID)
	if !pref_menu.id_pressed.is_connected(_on_pref_menu_id_pressed):
		pref_menu.id_pressed.connect(_on_pref_menu_id_pressed)
	_menu_hooked = true
	_init_timer.stop()


func _find_preferences_menu() -> PopupMenu:
	var root : Window = get_tree().root
	if root == null:
		return null
	var direct : PopupMenu = root.get_node_or_null("Editor/VBox/MenuBarHBox/MenuBar/Preferences") as PopupMenu
	return direct if direct != null else root.find_child("Preferences", true, false) as PopupMenu


func _on_pref_menu_id_pressed(id : int) -> void:
	if id == MENU_ITEM_ID:
		toggle_theme_maker()


func _find_viewport_host() -> Control:
	var view_panel : Control = WorkspaceManager.active_panels.get("ViewPanel") as Control
	if view_panel != null && is_instance_valid(view_panel) && view_panel.is_visible_in_tree():
		var overlay : Control = view_panel.get_node_or_null("Margin/VBox/EffectOverlay") as Control
		return overlay if overlay != null && overlay.is_visible_in_tree() else view_panel
	var root : Window = get_tree().root if get_tree() != null else null
	if root != null:
		var editor : Control = root.get_node_or_null("Editor") as Control
		if editor != null && editor.is_visible_in_tree():
			return editor
	return null
