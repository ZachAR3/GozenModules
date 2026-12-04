extends Node


# Constants

const MODULE_FOLDER : String = "gosprite"
const MENU_IMPORT_ID : int = 4201
const TREE_BUTTON_ID : int = 4202
const DRAG_THRESHOLD_PX : float = 6.0
const PROPERTIES_SCENE_PATH : String = "res://modules/gosprite/Scenes/AsepriteProperties.tscn"


# Internal variables

var _file_panel : Control = null
var _file_tree : Tree = null
var _hooked := false
var _props_icon : Texture2D = null

var _import_section : FoldableContainer = null
var _import_widget : Control = null

var _press_pos : Vector2 = Vector2.ZERO
var _press_file_id : int = -1


# Godot functions

func _ready() -> void:
	_props_icon = _create_icon()
	Project.project_ready.connect(_try_hook_file_panel)
	ClipLogic.added.connect(rename_clip_effect)
	ClipLogic.selected.connect(_on_clip_selected)
	_try_hook_file_panel.call_deferred()


# Public helpers

func attach_tree_button(file_id : int) -> void:
	_try_hook_file_panel()
	_attach_tree_button_now.call_deferred(file_id)


func set_tree_icon(file_id : int, tex : Texture2D) -> bool:
	var item : TreeItem = _get_tree_item(file_id)
	if item == null:
		return false
	item.set_icon(0, tex)
	item.set_icon_modulate(0, Color.WHITE)
	return true


func show_in_effects_panel(file_id : int) -> void:
	if !_ensure_import_section():
		return

	# Clear any active timeline clip so the right side switches cleanly to Media import properties
	ClipLogic.selected.emit(null)

	var effects_panel : Control = WorkspaceManager.active_panels.get("EffectsPanel")
	if effects_panel != null && effects_panel.get_parent() is TabContainer:
		var tabs : TabContainer = effects_panel.get_parent() as TabContainer
		var idx : int = tabs.get_tab_idx_from_control(effects_panel)
		if idx != -1:
			tabs.current_tab = idx

	_import_section.visible = true
	_import_section.folded = false
	_import_widget.call("load_file", file_id)


func hide_in_effects_panel() -> void:
	if _import_section != null && is_instance_valid(_import_section):
		_import_section.visible = false


func rename_clip_effect(clip : ClipData) -> void:
	if clip == null || !_runtime().call("is_aseprite_file", FileLogic.get_data(clip.file)):
		return
	for effect : Effect in clip.effects.video:
		if effect.id == "scene_effect_params":
			effect.nickname = "Aseprite Parameters"
			break


# Internal helpers

func _runtime() -> Node:
	return get_parent()


func _get_tree_item(file_id : int) -> TreeItem:
	if _file_panel == null || !is_instance_valid(_file_panel):
		return null
	var items : Variant = _file_panel.get("file_items")
	if !(items is Dictionary) || !(items as Dictionary).has(file_id):
		return null
	var item : TreeItem = (items as Dictionary)[file_id] as TreeItem
	return item if is_instance_valid(item) else null


func _try_hook_file_panel() -> void:
	if _hooked:
		return
	var panel : Control = WorkspaceManager.active_panels.get("FilePanel")
	if panel == null || !is_instance_valid(panel):
		return

	_file_panel = panel
	var tree_var : Variant = panel.get("tree")
	if tree_var is Tree:
		_file_tree = tree_var as Tree
		_file_tree.item_selected.connect(_on_tree_item_selected)
		_file_tree.item_activated.connect(_on_tree_item_activated)
		_file_tree.button_clicked.connect(_on_tree_button_clicked)
		_file_tree.gui_input.connect(_on_tree_gui_input)

	var menu_btn : Variant = panel.get("file_menu_button")
	if menu_btn is MenuButton:
		var popup : PopupMenu = (menu_btn as MenuButton).get_popup()
		if popup.get_item_index(MENU_IMPORT_ID) == -1:
			popup.add_separator()
			popup.add_item("Import Aseprite ...", MENU_IMPORT_ID)
		popup.id_pressed.connect(func(id : int) -> void:
			if id == MENU_IMPORT_ID: _runtime().call("open_import_dialog"))

	_hooked = true


func _attach_tree_button_now(file_id : int) -> void:
	var item : TreeItem = _get_tree_item(file_id)
	if item == null:
		return
	for i : int in item.get_button_count(0):
		if item.get_button_id(0, i) == TREE_BUTTON_ID:
			return
	item.add_button(0, _props_icon, TREE_BUTTON_ID, false, "Aseprite Import Properties")


func _ensure_import_section() -> bool:
	if _import_section != null && is_instance_valid(_import_section):
		return true

	var effects_panel : Control = WorkspaceManager.active_panels.get("EffectsPanel")
	if effects_panel == null || !is_instance_valid(effects_panel):
		return false
	var vbox : Variant = effects_panel.get("vbox_sections")
	if !(vbox is VBoxContainer):
		return false

	var section := FoldableContainer.new()
	section.name = "AsepriteImportContainer"
	section.title = "Aseprite Import Properties"
	section.visible = false
	section.add_theme_font_size_override("font_size", 12)

	var ref_sec : Variant = effects_panel.get("section_module")
	if ref_sec is FoldableContainer:
		var style : StyleBox = (ref_sec as FoldableContainer).get_theme_stylebox("panel")
		if style != null:
			section.add_theme_stylebox_override("panel", style)

	var margin := MarginContainer.new()
	for side : String in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 6)
	section.add_child(margin)

	var widget : Control = (load(PROPERTIES_SCENE_PATH) as PackedScene).instantiate() as Control
	margin.add_child(widget)

	# Mount as sibling of vbox_sections so EffectsPanel._load_effects() never deletes our widget
	(vbox as VBoxContainer).get_parent().add_child(section)
	widget.call("set_embedded_mode", true)

	_import_section = section
	_import_widget = widget
	return true


func _update_clip_labels(clip : ClipData) -> void:
	var effects_panel : Control = WorkspaceManager.active_panels.get("EffectsPanel")
	if effects_panel == null || !is_instance_valid(effects_panel):
		return
	var sec_var : Variant = effects_panel.get("section_module")
	if !(sec_var is FoldableContainer):
		return
	var section : FoldableContainer = sec_var as FoldableContainer
	var is_ase : bool = clip != null && bool(_runtime().call("is_aseprite_file", FileLogic.get_data(clip.file)))
	section.title = "Aseprite" if is_ase else "Scene"
	if is_ase:
		section.folded = false
		if section.get_child_count() > 0 && section.get_child(0) is FoldableContainer:
			(section.get_child(0) as FoldableContainer).title = "Aseprite Parameters"
			(section.get_child(0) as FoldableContainer).folded = false


func _create_icon() -> Texture2D:
	var img := Image.create_empty(14, 14, false, Image.FORMAT_RGBA8)
	var rows : Array[int] = [3, 7, 11]
	var knobs : Array[int] = [5, 9, 4]
	for idx : int in rows.size():
		for x : int in range(2, 12):
			img.set_pixel(x, rows[idx], Color(0.82, 0.86, 0.94, 0.95))
		for dy : int in range(-1, 2):
			for dx : int in range(-1, 2):
				img.set_pixel(knobs[idx] + dx, rows[idx] + dy, Color(0.45, 0.78, 1.0, 1.0))
	return ImageTexture.create_from_image(img)


func _selected_aseprite_id(item : TreeItem) -> int:
	if item == null:
		return -1
	var meta : Variant = item.get_metadata(0)
	if !str(meta).is_valid_int():
		return -1
	var fid : int = int(meta)
	return fid if bool(_runtime().call("is_aseprite_file", FileLogic.get_data(fid))) else -1


# Signal functions

func _on_clip_selected(clip : ClipData) -> void:
	if clip != null:
		hide_in_effects_panel()
	rename_clip_effect(clip)
	_update_clip_labels.call_deferred(clip)


func _on_tree_item_selected() -> void:
	var fid : int = _selected_aseprite_id(_file_tree.get_selected() if _file_tree != null else null)
	if fid != -1:
		_runtime().file_selected.emit(fid)
	else:
		hide_in_effects_panel()


func _on_tree_item_activated() -> void:
	var fid : int = _selected_aseprite_id(_file_tree.get_selected() if _file_tree != null else null)
	if fid != -1:
		_runtime().call("show_properties_for_file", fid, true)


func _on_tree_button_clicked(item : TreeItem, _col : int, id : int, _btn : int) -> void:
	if id != TREE_BUTTON_ID:
		return
	var fid : int = _selected_aseprite_id(item)
	if fid != -1:
		_runtime().call("show_properties_for_file", fid, true)


func _on_tree_gui_input(event : InputEvent) -> void:
	if !(event is InputEventMouseButton) || (event as InputEventMouseButton).button_index != MOUSE_BUTTON_LEFT:
		return
	var mb : InputEventMouseButton = event as InputEventMouseButton
	if mb.pressed:
		_press_pos = mb.position
		_press_file_id = _selected_aseprite_id(_file_tree.get_item_at_position(mb.position))
	else:
		if _press_file_id != -1 && mb.position.distance_to(_press_pos) <= DRAG_THRESHOLD_PX:
			var auto_open : bool = bool(Settings.get_module_setting(MODULE_FOLDER, "auto_open_inspector", true))
			_runtime().call("show_properties_for_file", _press_file_id, auto_open)
		_press_file_id = -1
