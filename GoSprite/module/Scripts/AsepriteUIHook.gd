extends Node


const MODULE_FOLDER : String = "gosprite"
const MENU_IMPORT_ID : int = 4201
const TREE_BUTTON_ID : int = 4202
const PROPERTIES_SCENE_PATH : String = "res://modules/gosprite/Scenes/AsepriteProperties.tscn"

var _file_panel : Control = null
var _file_tree : Tree = null
var _hooked : bool = false
var _props_icon : Texture2D = null
var _import_section : FoldableContainer = null
var _import_widget : Control = null
var _press_pos : Vector2 = Vector2.ZERO
var _press_file_id : int = -1


func _ready() -> void:
	var img := Image.create_empty(14, 14, false, Image.FORMAT_RGBA8)
	var rows : Array[int] = [3, 7, 11]
	var knobs : Array[int] = [5, 9, 4]
	for i : int in 3:
		img.fill_rect(Rect2i(2, rows[i], 10, 1), Color(0.82, 0.86, 0.94, 0.95))
		img.fill_rect(Rect2i(knobs[i] - 1, rows[i] - 1, 3, 3), Color(0.45, 0.78, 1.0, 1.0))
	_props_icon = ImageTexture.create_from_image(img)

	Project.project_ready.connect(_try_hook_file_panel)
	ClipLogic.added.connect(rename_clip_effect)
	ClipLogic.selected.connect(func(clip : ClipData) -> void:
		if clip != null: hide_in_effects_panel()
		rename_clip_effect(clip)
		_update_clip_labels.call_deferred(clip))
	_try_hook_file_panel.call_deferred()


func attach_tree_button(file_id : int) -> void:
	_try_hook_file_panel()
	_attach_tree_button_now.call_deferred(file_id)


func set_tree_icon(file_id : int, tex : Texture2D) -> bool:
	var item : TreeItem = _get_tree_item(file_id)
	if item == null: return false
	item.set_icon(0, tex)
	item.set_icon_modulate(0, Color.WHITE)
	return true


func show_in_effects_panel(file_id : int) -> void:
	if !_ensure_import_section(): return
	ClipLogic.selected.emit(null)
	var ep : Control = _effects_panel()
	if ep != null && ep.get_parent() is TabContainer:
		var tabs : TabContainer = ep.get_parent() as TabContainer
		var idx : int = tabs.get_tab_idx_from_control(ep)
		if idx != -1: tabs.current_tab = idx
	_import_section.visible = true
	_import_section.folded = false
	_import_widget.call("load_file", file_id)


func hide_in_effects_panel() -> void:
	if _import_section != null && is_instance_valid(_import_section):
		_import_section.visible = false


func rename_clip_effect(clip : ClipData) -> void:
	if clip == null || !bool(get_parent().call("is_aseprite_file", FileLogic.get_data(clip.file))): return
	for e : Effect in clip.effects.video:
		if e.id == "scene_effect_params":
			e.nickname = "Aseprite Parameters"
			break


func _effects_panel() -> Control:
	var ep : Control = WorkspaceManager.active_panels.get("EffectsPanel") as Control
	return ep if (ep != null && is_instance_valid(ep)) else null


func _get_tree_item(file_id : int) -> TreeItem:
	if _file_panel == null || !is_instance_valid(_file_panel): return null
	var items : Variant = _file_panel.get("file_items")
	if !(items is Dictionary) || !(items as Dictionary).has(file_id): return null
	var item : TreeItem = (items as Dictionary)[file_id] as TreeItem
	return item if is_instance_valid(item) else null


func _try_hook_file_panel() -> void:
	if _hooked: return
	var panel : Control = WorkspaceManager.active_panels.get("FilePanel") as Control
	if panel == null || !is_instance_valid(panel): return
	_file_panel = panel
	var tree_var : Variant = panel.get("tree")
	if tree_var is Tree:
		_file_tree = tree_var as Tree
		_file_tree.item_selected.connect(func() -> void:
			var fid : int = _selected_aseprite_id(_file_tree.get_selected())
			if fid != -1: get_parent().file_selected.emit(fid)
			else: hide_in_effects_panel())
		_file_tree.item_activated.connect(func() -> void: _open_props(_file_tree.get_selected()))
		_file_tree.button_clicked.connect(func(item : TreeItem, _c : int, id : int, _b : int) -> void:
			if id == TREE_BUTTON_ID: _open_props(item))
		_file_tree.gui_input.connect(_on_tree_gui_input)
	var menu_btn : Variant = panel.get("file_menu_button")
	if menu_btn is MenuButton:
		var popup : PopupMenu = (menu_btn as MenuButton).get_popup()
		if popup.get_item_index(MENU_IMPORT_ID) == -1:
			popup.add_separator()
			popup.add_item("Import Aseprite ...", MENU_IMPORT_ID)
		popup.id_pressed.connect(func(id : int) -> void:
			if id == MENU_IMPORT_ID: get_parent().call("open_import_dialog"))
	_hooked = true


func _open_props(item : TreeItem) -> void:
	var fid : int = _selected_aseprite_id(item)
	if fid != -1: get_parent().call("show_properties_for_file", fid, true)


func _attach_tree_button_now(file_id : int) -> void:
	var item : TreeItem = _get_tree_item(file_id)
	if item == null: return
	for i : int in item.get_button_count(0):
		if item.get_button_id(0, i) == TREE_BUTTON_ID: return
	item.add_button(0, _props_icon, TREE_BUTTON_ID, false, "Aseprite Import Properties")


func _ensure_import_section() -> bool:
	if _import_section != null && is_instance_valid(_import_section): return true
	var ep : Control = _effects_panel()
	if ep == null || !(ep.get("vbox_sections") is VBoxContainer): return false

	var section := FoldableContainer.new()
	section.name = "AsepriteImportContainer"
	section.title = "Aseprite Import Properties"
	section.visible = false
	section.add_theme_font_size_override("font_size", 12)
	var ref_sec : Variant = ep.get("section_module")
	if ref_sec is FoldableContainer && (ref_sec as FoldableContainer).get_theme_stylebox("panel") != null:
		section.add_theme_stylebox_override("panel", (ref_sec as FoldableContainer).get_theme_stylebox("panel"))

	var margin := MarginContainer.new()
	for side : String in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 6)
	section.add_child(margin)
	var widget : Control = (load(PROPERTIES_SCENE_PATH) as PackedScene).instantiate() as Control
	margin.add_child(widget)
	(ep.get("vbox_sections") as VBoxContainer).get_parent().add_child(section)
	widget.call("set_embedded_mode", true)
	_import_section = section
	_import_widget = widget
	return true


func _update_clip_labels(clip : ClipData) -> void:
	var ep : Control = _effects_panel()
	if ep == null || !(ep.get("section_module") is FoldableContainer): return
	var sec : FoldableContainer = ep.get("section_module") as FoldableContainer
	var is_ase : bool = clip != null && bool(get_parent().call("is_aseprite_file", FileLogic.get_data(clip.file)))
	sec.title = "Aseprite" if is_ase else "Scene"
	if is_ase:
		sec.folded = false
		if sec.get_child_count() > 0 && sec.get_child(0) is FoldableContainer:
			var sub : FoldableContainer = sec.get_child(0) as FoldableContainer
			sub.title = "Aseprite Parameters"
			sub.folded = false


func _selected_aseprite_id(item : TreeItem) -> int:
	if item == null: return -1
	var meta : Variant = item.get_metadata(0)
	if !str(meta).is_valid_int(): return -1
	var fid : int = int(meta)
	return fid if bool(get_parent().call("is_aseprite_file", FileLogic.get_data(fid))) else -1


func _on_tree_gui_input(event : InputEvent) -> void:
	if !(event is InputEventMouseButton) || (event as InputEventMouseButton).button_index != MOUSE_BUTTON_LEFT: return
	var mb : InputEventMouseButton = event as InputEventMouseButton
	if mb.pressed:
		_press_pos = mb.position
		_press_file_id = _selected_aseprite_id(_file_tree.get_item_at_position(mb.position))
	else:
		if _press_file_id != -1 && mb.position.distance_to(_press_pos) <= 6.0:
			get_parent().call("show_properties_for_file", _press_file_id, bool(Settings.get_module_setting(MODULE_FOLDER, "auto_open_inspector", true)))
		_press_file_id = -1
