extends PanelContainer


const ThemeRuntime = preload("res://modules/gozen_theme/Scripts/ThemeRuntime.gd")
const ThemeCatalog = preload("res://modules/gozen_theme/Scripts/ThemeCatalog.gd")
const ThemeStore = preload("res://modules/gozen_theme/Scripts/ThemeStore.gd")

const MODULE_FOLDER : String = "gozen_theme"
const MAX_UNDO : int = 30
const FILE_DELETE_ID : int = 7
const KIND_LABELS : PackedStringArray = ["Color", "StyleBox", "Constant", "Font Size"]

var _working_theme : Theme = null
var _loaded_path : String = ""
var _last_settings_theme_path : String = ""
var _installed_entries : Array[Dictionary] = []
var _adv_types : Array[String] = []
var _palette_pickers : Dictionary = {}
var _clip_pickers : Dictionary = {}
var _timeline_color_pickers : Array[Dictionary] = []
var _timeline_grids : Array[GridContainer] = []
var _timeline_bg_picker : ColorPickerButton = null
var _ruler_bg_picker : ColorPickerButton = null

var _undo_stack : Array[Theme] = []
var _redo_stack : Array[Theme] = []
var _syncing_ui : bool = false
var _gesture_dirty : bool = false
var _preview_active : bool = false

var _gesture_timer : Timer = null
var _icon_refresh_timer : Timer = null
var _file_dialog : FileDialog = null
var _dialog_action : String = ""
var _confirm_dialog : ConfirmationDialog = null
var _pending_confirm : Callable = Callable()


func _init() -> void:
	ThemeRuntime.ensure_initialized()


func _ready() -> void:
	focus_mode = Control.FOCUS_CLICK
	%LivePreviewCheck.button_pressed = bool(Settings.get_module_setting(MODULE_FOLDER, "live_preview_default", true))
	_gesture_timer = _make_timer(0.45, func() -> void: _gesture_dirty = false)
	_icon_refresh_timer = _make_timer(0.12, func() -> void:
		if %LivePreviewCheck.button_pressed && is_visible_in_tree():
			Settings.on_theme_updated.emit())
	_build_palette_grid()
	_build_timeline_grid()
	_wire_ui()
	resized.connect(_update_grid_columns)
	visibility_changed.connect(_on_visibility_changed)
	_refresh_installed_dropdown()
	_load_active_theme()
	_update_grid_columns()


func _exit_tree() -> void:
	if _preview_active:
		on_closed()


func on_opened() -> void:
	if Settings.get_theme_path() != _last_settings_theme_path:
		_load_active_theme()
	else:
		_refresh_installed_dropdown(_loaded_path)
	if %LivePreviewCheck.button_pressed:
		_apply_live_preview(true)
	_update_grid_columns()
	grab_focus()


func on_closed() -> void:
	# Always restore GoZen's saved theme when closing or hidden so unsaved previews do not stick.
	_preview_active = false
	Settings.apply_theme()
	Settings.on_theme_updated.emit()


func _on_visibility_changed() -> void:
	if !is_visible_in_tree():
		visible = false
		if _preview_active:
			on_closed()


func _make_timer(wait : float, cb : Callable) -> Timer:
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = wait
	t.timeout.connect(cb)
	add_child(t)
	return t


func _update_grid_columns() -> void:
	%TopBar.vertical = size.x < 720.0
	%PaletteColorsGrid.columns = 3 if size.x >= 680.0 else 2
	%ClipColorsGrid.columns = 2
	var tl_cols : int = 3 if size.x >= 960.0 else 2
	for grid : GridContainer in _timeline_grids:
		if is_instance_valid(grid):
			grid.columns = tl_cols


func _input(event : InputEvent) -> void:
	if !is_visible_in_tree() || !PopupManager._open_popups.is_empty():
		return
	var vp : Viewport = get_viewport()
	if handle_shortcut(event, vp, false) && vp != null:
		vp.set_input_as_handled()


func _gui_input(event : InputEvent) -> void:
	# Stop wheel/pan zoom gestures from leaking through to ViewPanel behind ThemeMaker.
	if event is InputEventMouseButton || event is InputEventMagnifyGesture || event is InputEventPanGesture:
		if event is InputEventMouseButton && (event as InputEventMouseButton).pressed:
			grab_focus()
		accept_event()


func handle_shortcut(event : InputEvent, vp : Viewport, from_popup : bool = false) -> bool:
	var ke : InputEventKey = event as InputEventKey
	var is_undo : bool = event.is_action_pressed("ui_undo", true, true)
	var is_redo : bool = event.is_action_pressed("ui_redo", true, true)
	if ke != null && ke.pressed && ke.is_command_or_control_pressed() && !ke.alt_pressed:
		if ke.keycode == KEY_Z && !ke.shift_pressed:
			is_undo = true
		elif (ke.keycode == KEY_Z && ke.shift_pressed) || (ke.keycode == KEY_Y && !ke.shift_pressed):
			is_redo = true
	if !is_undo && !is_redo:
		return false

	# Only intercept Ctrl+Z / Ctrl+Y when focus is inside Theme Maker (or one of its color popups).
	var focus : Control = vp.gui_get_focus_owner() if vp != null else null
	if !from_popup && (focus == null || (focus != self && !is_ancestor_of(focus))):
		return false

	# Handle text field undo/redo directly and consume the event so GoZen's InputManager never undoes the timeline.
	if focus is TextEdit:
		var te : TextEdit = focus as TextEdit
		if is_redo:
			te.redo()
		else:
			te.undo()
		return true
	if focus is LineEdit && !(focus.get_parent() is SpinBox) && (focus as LineEdit).is_editing():
		(focus as LineEdit).menu_option(LineEdit.MENU_REDO if is_redo else LineEdit.MENU_UNDO)
		return true

	# Consume undo/redo while focus is inside ThemeMaker so extra Ctrl+Z never leaks to timeline.
	if is_redo:
		if !_redo_stack.is_empty():
			_on_redo_pressed()
		else:
			_set_status("Nothing left to redo.")
		return true
	if !_undo_stack.is_empty():
		_on_undo_pressed()
	else:
		_set_status("Nothing left to undo.")
	return true


func _bind_picker_shortcuts(picker : ColorPickerButton) -> void:
	picker.picker_created.connect(func() -> void:
		var popup : PopupPanel = picker.get_popup()
		if popup != null:
			popup.window_input.connect(func(ev : InputEvent) -> void:
				if handle_shortcut(ev, popup, true):
					popup.set_input_as_handled()))


func _wire_ui() -> void:
	%UndoBtn.pressed.connect(_on_undo_pressed)
	%RedoBtn.pressed.connect(_on_redo_pressed)
	%CloseBtn.pressed.connect(func() -> void:
		if ThemeRuntime.instance != null:
			ThemeRuntime.instance.call("close_theme_maker")
		else:
			visible = false)
	%InstalledOption.item_selected.connect(_on_installed_selected)
	%SaveApplyBtn.pressed.connect(_on_save_apply_pressed)
	%LivePreviewCheck.toggled.connect(_on_live_preview_toggled)

	var file_popup : PopupMenu = %FileMenuBtn.get_popup()
	file_popup.clear()
	for item : Array in [
		["New Dark Theme", 0], ["New Light Theme", 1], ["Duplicate Active Theme", 2], [],
		["Import Theme (.tres / .gzmodule)...", 3], ["Export Theme File (.tres)...", 4], ["Export Theme Module (.gzmodule)...", 5], [],
		["Revert to Saved Theme", 6], ["Delete Custom Theme", FILE_DELETE_ID],
	]:
		if item.is_empty():
			file_popup.add_separator()
		else:
			file_popup.add_item(str(item[0]), int(item[1]))
	file_popup.id_pressed.connect(_on_file_menu_selected)

	%PresetOption.clear()
	%PresetOption.add_item("Choose preset...")
	for spec : Array in ThemeCatalog.PRESET_SPECS:
		%PresetOption.add_item(str(spec[0]))
	%PresetOption.item_selected.connect(_on_preset_selected)

	for pair : Array in [[%RadiusSpin, "corner_radius"], [%FontSizeSpin, "font_size"], [%MarginSpin, "panel_margin"]]:
		var key : String = str(pair[1])
		(pair[0] as SpinBox).value_changed.connect(func(v : float) -> void:
			if !_syncing_ui:
				_apply_palette_edit(key, int(v), true))

	_bind_picker_shortcuts(%ClipBorderPicker)
	%ClipBorderPicker.color_changed.connect(_on_clip_border_changed)
	%ClipRadiusSpin.value_changed.connect(_on_clip_radius_changed)

	%CategoryOption.clear()
	for cat : Array in ThemeCatalog.ADVANCED_CATEGORIES:
		%CategoryOption.add_item(str(cat[0]))
	%CategoryOption.item_selected.connect(func(_i : int) -> void: _refresh_advanced_types())
	%TypeList.item_selected.connect(func(_i : int) -> void:
		if !%AdvSearchEdit.text.is_empty():
			%AdvSearchEdit.text = ""
		_rebuild_advanced_props())
	%AdvSearchEdit.text_changed.connect(func(_t : String) -> void: _rebuild_advanced_props())
	%Tabs.tab_changed.connect(_on_tab_changed)
	%AddKindOption.item_selected.connect(func(_i : int) -> void: _populate_add_prop_list())
	%AddPropBtn.pressed.connect(_on_add_advanced_prop)


func _build_palette_grid() -> void:
	_clear_children(%PaletteColorsGrid)
	_palette_pickers.clear()
	for row_def : Array in ThemeCatalog.PALETTE_COLOR_ROWS:
		var key : String = str(row_def[0])
		_palette_pickers[key] = _make_swatch_cell(%PaletteColorsGrid, str(row_def[1]), bool(row_def[2]), func(c : Color) -> void:
			if !_syncing_ui:
				_apply_palette_edit(key, c, true))


func _build_timeline_grid() -> void:
	_clear_children(%ClipColorsGrid)
	_clip_pickers.clear()
	for entry : Array in ThemeCatalog.TIMELINE_CLIP_STYLES:
		var normal_style : String = str(entry[1])
		var focus_style : String = str(entry[2])
		_clip_pickers[normal_style] = _make_swatch_cell(%ClipColorsGrid, str(entry[0]), focus_style.is_empty(), func(c : Color) -> void:
			if !_syncing_ui:
				_apply_clip_color(normal_style, focus_style, c))

	_clear_children(%TimelineSectionsBox)
	_timeline_color_pickers.clear()
	_timeline_grids.clear()
	for sec : Array in ThemeCatalog.TIMELINE_COLOR_SECTIONS:
		var title : String = str(sec[0])
		var fold := FoldableContainer.new()
		fold.title = title
		fold.folded = title != "Timeline & Ruler"
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 8)
		grid.add_theme_constant_override("v_separation", 5)
		fold.add_child(grid)
		%TimelineSectionsBox.add_child(fold)
		_timeline_grids.append(grid)

		if title == "Timeline & Ruler":
			_timeline_bg_picker = _make_swatch_cell(grid, "Timeline Background", false, _edit_style_bg.bind("timeline_panel", "panel"))
			_ruler_bg_picker = _make_swatch_cell(grid, "Ruler Background", false, _edit_style_bg.bind("timestamps_panel", "panel"))

		for item : Array in sec[1]:
			var type_name : String = str(item[1])
			var color_name : String = str(item[2])
			var picker : ColorPickerButton = _make_swatch_cell(grid, str(item[0]), bool(item[3]), func(c : Color) -> void:
				if !_syncing_ui && _working_theme != null:
					_begin_gesture_edit()
					_working_theme.set_color(color_name, type_name, c)
					_apply_live_preview(false))
			_timeline_color_pickers.append({ "picker": picker, "type": type_name, "name": color_name })


func _make_swatch_cell(parent : Control, label_text : String, edit_alpha : bool, on_change : Callable, expand : bool = true, tip : String = "") -> ColorPickerButton:
	var cell := HBoxContainer.new()
	if expand:
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cell.add_theme_constant_override("separation", 5)
	var picker := ColorPickerButton.new()
	picker.custom_minimum_size = Vector2(30, 22)
	picker.edit_alpha = edit_alpha
	picker.tooltip_text = tip if !tip.is_empty() else label_text
	_bind_picker_shortcuts(picker)
	picker.color_changed.connect(on_change)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.tooltip_text = picker.tooltip_text
	if expand:
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.clip_text = true
		lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	cell.add_child(picker)
	cell.add_child(lbl)
	parent.add_child(cell)
	return picker


# --- Theme lifecycle ---

func _refresh_installed_dropdown(select_path : String = "") -> void:
	_syncing_ui = true
	%InstalledOption.clear()
	_installed_entries.clear()
	var seen_paths : Dictionary = {}
	var themes : Dictionary = Settings.get_themes()
	var selected_idx : int = -1
	for theme_name : String in themes.keys():
		if theme_name.is_empty():
			continue
		var path : String = str(themes[theme_name])
		if !select_path.is_empty() && path == select_path:
			selected_idx = _installed_entries.size()
		seen_paths[path] = true
		_installed_entries.append({ "name": theme_name, "path": path })
		%InstalledOption.add_item(theme_name)

	# Include any local user .tres files shadowed by an installed module of the same name.
	var user_dir : String = Settings.get_themes_path()
	if DirAccess.dir_exists_absolute(user_dir):
		var local_files : PackedStringArray = DirAccess.get_files_at(user_dir)
		local_files.sort()
		for fname : String in local_files:
			if !fname.to_lower().ends_with(".tres") || fname.begins_with("."):
				continue
			var full_path : String = user_dir.path_join(fname)
			if seen_paths.has(full_path):
				continue
			var local_name : String = fname.get_basename().replace("_", " ").strip_edges()
			if !select_path.is_empty() && full_path == select_path:
				selected_idx = _installed_entries.size()
			seen_paths[full_path] = true
			_installed_entries.append({ "name": local_name, "path": full_path })
			%InstalledOption.add_item(local_name + " (Local)")

	if selected_idx >= 0:
		%InstalledOption.select(selected_idx)
	else:
		%InstalledOption.select(-1)
		%InstalledOption.text = "(Unsaved)"
	_syncing_ui = false
	_update_delete_menu_item()


func _load_active_theme() -> void:
	var active_path : String = Settings.get_theme_path()
	var res : Dictionary = ThemeStore.load_theme_copy(active_path)
	if !bool(res.get("ok", false)):
		res = ThemeStore.load_theme_copy(Library.THEME_DEFAULT)
	if !bool(res.get("ok", false)):
		_set_status(str(res.get("error", "Failed to load theme.")))
		return
	_working_theme = res["theme"] as Theme
	_loaded_path = str(res.get("path", ""))
	_last_settings_theme_path = Settings.get_theme_path()
	_clear_history()
	var display_name : String = _name_for_path(_loaded_path, str(res.get("name", "Custom Theme")))
	%ThemeNameEdit.text = _editable_name_for(display_name, _loaded_path)
	_refresh_installed_dropdown(_loaded_path)
	_sync_all_controls()
	_set_status("Loaded '%s'." % display_name)


func load_theme_from_path(path : String, display_name : String = "") -> bool:
	var res : Dictionary = ThemeStore.import_file(path)
	if !bool(res.get("ok", false)):
		_set_status(str(res.get("error", "Failed to load theme.")))
		return false
	_working_theme = res["theme"] as Theme
	_loaded_path = path if ThemeStore.is_user_theme_path(path) || path.begins_with("uid://") || path.begins_with("res://") else ""
	_clear_history()
	var chosen : String = display_name if !display_name.is_empty() else str(res.get("name", "Custom Theme"))
	%ThemeNameEdit.text = _editable_name_for(chosen, _loaded_path)
	_refresh_installed_dropdown(_loaded_path)
	_sync_all_controls()
	_apply_live_preview(true)
	_set_status("Loaded '%s'." % chosen)
	return true


func create_new_theme(preset_index : int = 0, theme_name : String = "Custom Theme") -> void:
	var base : Dictionary = ThemeStore.load_theme_copy(Library.THEME_DEFAULT)
	if !bool(base.get("ok", false)):
		_set_status(str(base.get("error", "Failed to create base theme.")))
		return
	_working_theme = base["theme"] as Theme
	if preset_index >= 0 && preset_index < ThemeCatalog.PRESET_SPECS.size():
		ThemeCatalog.apply_palette(_working_theme, ThemeCatalog.get_preset(preset_index))
	_loaded_path = ""
	_clear_history()
	var unique_name : String = _unique_theme_name(theme_name)
	%ThemeNameEdit.text = unique_name
	_refresh_installed_dropdown("")
	_sync_all_controls()
	_apply_live_preview(true)
	_set_status("Created new theme '%s'." % unique_name)


func _on_installed_selected(idx : int) -> void:
	if !_syncing_ui && idx >= 0 && idx < _installed_entries.size():
		load_theme_from_path(str(_installed_entries[idx]["path"]), str(_installed_entries[idx]["name"]))


func _on_file_menu_selected(id : int) -> void:
	match id:
		0: create_new_theme(0, "My Dark Theme")
		1: create_new_theme(2, "My Light Theme")
		2:
			var src : String = Settings.get_theme_path() if !Settings.get_theme_path().is_empty() else Library.THEME_DEFAULT
			if load_theme_from_path(src, _unique_theme_name("Custom Copy")):
				_loaded_path = ""
				_refresh_installed_dropdown("")
		3: _open_file_dialog("import")
		4: _open_file_dialog("export_tres")
		5: _open_file_dialog("export_gzmodule")
		6: _on_revert_pressed()
		FILE_DELETE_ID: _on_delete_pressed()


func _on_preset_selected(idx : int) -> void:
	if _syncing_ui || _working_theme == null || idx <= 0 || idx > ThemeCatalog.PRESET_SPECS.size():
		return
	_push_undo_snapshot()
	var preset : Dictionary = ThemeCatalog.get_preset(idx - 1)
	ThemeCatalog.apply_palette(_working_theme, preset)
	_sync_all_controls()
	_apply_live_preview(true)
	_set_status("Applied preset '%s'." % str(preset["name"]))


func _on_save_apply_pressed() -> void:
	if _working_theme == null:
		return
	var target_name : String = %ThemeNameEdit.text.strip_edges()
	if target_name.is_empty():
		_set_status("Enter a theme name before saving.")
		return
	var reg_name : String = ThemeStore.sanitize_filename(target_name).replace("_", " ")
	var target_path : String = ThemeStore.get_save_path(target_name)
	if reg_name.to_lower() == "default" || (ThemeStore.is_reserved_theme_name(target_name) && !FileAccess.file_exists(target_path)):
		_set_status("'%s' is reserved by a built-in or module theme. Choose a different name." % reg_name)
		return
	if FileAccess.file_exists(target_path) && target_path != _loaded_path:
		_ask_confirm("Overwrite Theme", "A custom theme named '%s' already exists. Overwrite it?" % reg_name, _perform_save)
		return
	_perform_save()


func _perform_save() -> void:
	if _working_theme == null:
		return
	var res : Dictionary = ThemeStore.save_to_gozen(_working_theme, %ThemeNameEdit.text)
	if !bool(res.get("ok", false)):
		_set_status(str(res.get("error", "Save failed.")))
		return
	_loaded_path = str(res["path"])
	%ThemeNameEdit.text = str(res["name"])
	_preview_active = false
	Settings.set_theme_path(_loaded_path)
	Settings.save()
	_last_settings_theme_path = _loaded_path
	_refresh_installed_dropdown(_loaded_path)
	if bool(res.get("shadowed", false)):
		_set_status("Saved '%s' (note: an installed module uses the same name)." % str(res["name"]))
	else:
		_set_status("Saved and applied '%s'." % str(res["name"]))


func _on_delete_pressed() -> void:
	if !ThemeStore.is_user_theme_path(_loaded_path) || !FileAccess.file_exists(_loaded_path):
		_set_status("Only user themes currently being edited can be deleted.")
		return
	var theme_name : String = _name_for_path(_loaded_path, _loaded_path.get_file().get_basename().replace("_", " "))
	_ask_confirm("Delete Custom Theme", "Delete '%s' permanently from GoZen's themes folder?" % theme_name, _perform_delete.bind(_loaded_path, theme_name))


func _perform_delete(path : String, theme_name : String) -> void:
	var res : Dictionary = ThemeStore.delete_user_theme_path(path)
	if !bool(res.get("ok", false)):
		_set_status(str(res.get("error", "Could not delete theme.")))
		return
	# Re-apply GoZen's active theme even if the deleted theme was only being live-previewed.
	_preview_active = false
	Settings.apply_theme()
	Settings.on_theme_updated.emit()
	_refresh_installed_dropdown(Settings.get_theme_path())
	_load_active_theme()
	_set_status("Deleted theme '%s'." % theme_name)


func _ask_confirm(title_text : String, body_text : String, on_confirmed : Callable) -> void:
	if _confirm_dialog == null:
		_confirm_dialog = ConfirmationDialog.new()
		_confirm_dialog.confirmed.connect(func() -> void:
			if _pending_confirm.is_valid():
				var cb : Callable = _pending_confirm
				_pending_confirm = Callable()
				cb.call())
		add_child(_confirm_dialog)
	_pending_confirm = on_confirmed
	_confirm_dialog.title = title_text
	_confirm_dialog.dialog_text = body_text
	_confirm_dialog.popup_centered()


func _on_revert_pressed() -> void:
	_preview_active = false
	Settings.apply_theme()
	Settings.on_theme_updated.emit()
	_load_active_theme()
	_set_status("Reverted to GoZen's saved theme.")


func _on_live_preview_toggled(enabled : bool) -> void:
	if enabled:
		_apply_live_preview(true)
	else:
		_preview_active = false
		Settings.apply_theme()
		Settings.on_theme_updated.emit()
	_set_status("Live preview enabled." if enabled else "Live preview paused.")


func _open_file_dialog(action : String) -> void:
	if _file_dialog == null:
		_file_dialog = FileDialog.new()
		_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_file_dialog.use_native_dialog = true
		_file_dialog.file_selected.connect(_on_file_dialog_selected)
		add_child(_file_dialog)

	_dialog_action = action
	var stem : String = ThemeStore.sanitize_filename(%ThemeNameEdit.text)
	var specs : Dictionary = {
		"import": [FileDialog.FILE_MODE_OPEN_FILE, "Import GoZen Theme", "*.tres,*.gzmodule ; GoZen Themes (.tres, .gzmodule)", ""],
		"export_tres": [FileDialog.FILE_MODE_SAVE_FILE, "Export Theme File (.tres)", "*.tres ; Godot Theme (.tres)", stem + ".tres"],
		"export_gzmodule": [FileDialog.FILE_MODE_SAVE_FILE, "Export Theme Module (.gzmodule)", "*.gzmodule ; GoZen Module (.gzmodule)", ThemeStore.get_module_id(%ThemeNameEdit.text) + ".gzmodule"],
	}
	var cfg : Array = specs[action]
	_file_dialog.file_mode = cfg[0]
	_file_dialog.title = str(cfg[1])
	_file_dialog.filters = PackedStringArray([str(cfg[2])])
	_file_dialog.current_file = str(cfg[3])
	_file_dialog.popup_centered_ratio(0.6)


func _on_file_dialog_selected(path : String) -> void:
	if _dialog_action == "import":
		load_theme_from_path(path)
		return
	var res : Dictionary = ThemeStore.export_tres(_working_theme, %ThemeNameEdit.text, path) if _dialog_action == "export_tres" else ThemeStore.export_gzmodule(_working_theme, %ThemeNameEdit.text, "", "", path)
	_set_status(("Exported %s" % str(res["path"]).get_file()) if bool(res.get("ok", false)) else str(res.get("error", "Export failed.")))


# --- Editing & Undo/Redo ---

func _begin_gesture_edit() -> void:
	if !_gesture_dirty:
		_push_undo_snapshot()
		_gesture_dirty = true
	_gesture_timer.start()


func _clear_history() -> void:
	_undo_stack.clear()
	_redo_stack.clear()
	_gesture_dirty = false
	if _gesture_timer != null:
		_gesture_timer.stop()
	_update_undo_buttons()


func _push_undo_snapshot() -> void:
	if _working_theme == null:
		return
	_undo_stack.append(ThemeStore.clone_shallow_assets(_working_theme))
	if _undo_stack.size() > MAX_UNDO:
		_undo_stack.remove_at(0)
	_redo_stack.clear()
	_update_undo_buttons()


func _on_undo_pressed() -> void:
	_step_history(_undo_stack, _redo_stack)


func _on_redo_pressed() -> void:
	_step_history(_redo_stack, _undo_stack)


func _step_history(from_stack : Array[Theme], to_stack : Array[Theme]) -> void:
	if from_stack.is_empty():
		return
	if _working_theme != null:
		to_stack.append(ThemeStore.clone_shallow_assets(_working_theme))
	_working_theme = from_stack.pop_back()
	_gesture_dirty = false
	_gesture_timer.stop()
	_update_undo_buttons()
	_sync_all_controls()
	_apply_live_preview(true)


func _update_undo_buttons() -> void:
	%UndoBtn.disabled = _undo_stack.is_empty()
	%RedoBtn.disabled = _redo_stack.is_empty()


func _apply_palette_edit(key : String, value : Variant, refresh_timeline : bool) -> void:
	if _working_theme == null:
		return
	_begin_gesture_edit()
	ThemeCatalog.apply_palette_field(_working_theme, key, value)
	if refresh_timeline:
		_sync_timeline_controls()
	if %Tabs.current_tab == 2:
		_rebuild_advanced_props()
	_apply_live_preview(key == "icons")


func _apply_clip_color(normal_style : String, focus_style : String, color : Color) -> void:
	if _working_theme == null:
		return
	_begin_gesture_edit()
	var normal_sb : StyleBoxFlat = ThemeCatalog._set_flat_bg(_working_theme, "Timeline", normal_style, color)
	if !focus_style.is_empty():
		var had_focus_flat : bool = ThemeCatalog._get_flat(_working_theme, "Timeline", focus_style) != null
		var focus_sb : StyleBoxFlat = ThemeCatalog._set_flat_bg(_working_theme, "Timeline", focus_style, color)
		var has_border : bool = focus_sb.border_width_left > 0 || focus_sb.border_width_top > 0 || focus_sb.border_width_right > 0 || focus_sb.border_width_bottom > 0
		if !had_focus_flat || !has_border:
			focus_sb.set_border_width_all(2)
			focus_sb.border_color = %ClipBorderPicker.color
			focus_sb.set_corner_radius_all(normal_sb.corner_radius_top_left)
	_apply_live_preview(false)


func _edit_style_bg(color : Color, type_name : String, style_name : String) -> void:
	if _syncing_ui || _working_theme == null:
		return
	_begin_gesture_edit()
	ThemeCatalog._set_flat_bg(_working_theme, type_name, style_name, color)
	_apply_live_preview(false)


func _on_clip_border_changed(color : Color) -> void:
	if _syncing_ui || _working_theme == null:
		return
	_begin_gesture_edit()
	for entry : Array in ThemeCatalog.TIMELINE_CLIP_STYLES:
		var sb : StyleBoxFlat = ThemeCatalog._get_flat(_working_theme, "Timeline", str(entry[2]))
		if sb != null:
			sb.border_color = color
	_apply_live_preview(false)


func _on_clip_radius_changed(v : float) -> void:
	if _syncing_ui || _working_theme == null:
		return
	_begin_gesture_edit()
	var r : int = clampi(int(v), 0, 12)
	for entry : Array in ThemeCatalog.TIMELINE_CLIP_STYLES:
		for s : String in [str(entry[1]), str(entry[2])]:
			var sb : StyleBoxFlat = ThemeCatalog._get_flat(_working_theme, "Timeline", s)
			if sb != null:
				sb.set_corner_radius_all(r)
	_apply_live_preview(false)


func _apply_live_preview(refresh_icons : bool) -> void:
	if _working_theme == null || !%LivePreviewCheck.button_pressed || !is_visible_in_tree():
		return
	var preview : Theme = ThemeStore.clone_shallow_assets(_working_theme)
	get_tree().root.theme = preview
	if PopupManager != null && PopupManager.control != null:
		PopupManager.control.theme = preview
	_preview_active = true
	if refresh_icons:
		_icon_refresh_timer.start()


# --- UI synchronization ---

func _on_tab_changed(tab_idx : int) -> void:
	if tab_idx == 0:
		_sync_palette_controls()
	elif tab_idx == 1:
		_sync_timeline_controls()
	elif tab_idx == 2:
		_refresh_advanced_types()


func _sync_all_controls() -> void:
	_sync_palette_controls()
	_sync_timeline_controls()
	_refresh_advanced_types()


func _sync_palette_controls() -> void:
	if _working_theme == null:
		return
	_syncing_ui = true
	var pal : Dictionary = ThemeCatalog.extract_palette(_working_theme)
	for key : String in _palette_pickers.keys():
		(_palette_pickers[key] as ColorPickerButton).color = pal[key] as Color
	%RadiusSpin.value = int(pal["corner_radius"])
	%FontSizeSpin.value = int(pal["font_size"])
	%MarginSpin.value = int(pal["panel_margin"])
	%PresetOption.select(0)
	_syncing_ui = false


func _sync_timeline_controls() -> void:
	if _working_theme == null:
		return
	_syncing_ui = true
	for entry : Array in ThemeCatalog.TIMELINE_CLIP_STYLES:
		var sb : StyleBoxFlat = ThemeCatalog._get_flat(_working_theme, "Timeline", str(entry[1]))
		var picker : ColorPickerButton = _clip_pickers.get(str(entry[1])) as ColorPickerButton
		if picker != null && sb != null:
			picker.color = sb.bg_color

	var focus_sb : StyleBoxFlat = ThemeCatalog._get_flat(_working_theme, "Timeline", "ClipVideoFocus")
	if focus_sb != null:
		%ClipBorderPicker.color = focus_sb.border_color
		%ClipRadiusSpin.value = focus_sb.corner_radius_top_left

	for pair : Array in [[_timeline_bg_picker, "timeline_panel"], [_ruler_bg_picker, "timestamps_panel"]]:
		var sb : StyleBoxFlat = ThemeCatalog._get_flat(_working_theme, str(pair[1]), "panel")
		if pair[0] != null && sb != null:
			(pair[0] as ColorPickerButton).color = sb.bg_color

	for item : Dictionary in _timeline_color_pickers:
		if _working_theme.has_color(str(item["name"]), str(item["type"])):
			(item["picker"] as ColorPickerButton).color = _working_theme.get_color(str(item["name"]), str(item["type"]))
	_syncing_ui = false


# --- Advanced Tab Inspector ---

func _refresh_advanced_types() -> void:
	if _working_theme == null:
		return
	var prev_type : String = _selected_advanced_type()
	_adv_types = ThemeCatalog.get_types_for_category(_working_theme, maxi(0, %CategoryOption.selected))
	_syncing_ui = true
	%TypeList.clear()
	var sel_idx : int = 0
	for i : int in _adv_types.size():
		%TypeList.add_item(ThemeCatalog.get_type_label(_adv_types[i]))
		if _adv_types[i] == prev_type:
			sel_idx = i
	if %TypeList.item_count > 0:
		%TypeList.select(sel_idx)
	_syncing_ui = false
	_rebuild_advanced_props()


func _selected_advanced_type() -> String:
	var sel : PackedInt32Array = %TypeList.get_selected_items()
	if !sel.is_empty() && sel[0] >= 0 && sel[0] < _adv_types.size():
		return _adv_types[sel[0]]
	return _adv_types[0] if !_adv_types.is_empty() else ""


func _rebuild_advanced_props() -> void:
	_clear_children(%AdvPropsBox)
	if _working_theme == null:
		return
	var query : String = %AdvSearchEdit.text.strip_edges().to_lower()
	if !query.is_empty():
		%AdvAddRow.visible = false
		_build_advanced_search_results(query)
		return
	var type_name : String = _selected_advanced_type()
	if type_name.is_empty():
		%AdvAddRow.visible = false
		return
	_add_adv_type_banner(type_name)
	_render_prop_groups(
		type_name,
		_working_theme.get_color_list(type_name),
		_working_theme.get_stylebox_list(type_name),
		_working_theme.get_constant_list(type_name),
		_working_theme.get_font_size_list(type_name),
		true
	)
	_refresh_add_prop_options()


func _build_advanced_search_results(query : String) -> void:
	var hits : int = 0
	var all_types : Array[String] = []
	all_types.assign(_working_theme.get_type_list())
	all_types.sort()

	for type_name : String in all_types:
		var label : String = ThemeCatalog.get_type_label(type_name)
		var type_hit : bool = type_name.to_lower().contains(query) || label.to_lower().contains(query)
		var colors : PackedStringArray = _filter_props(_working_theme.get_color_list(type_name), query, type_hit)
		var styles : PackedStringArray = _filter_props(_working_theme.get_stylebox_list(type_name), query, type_hit)
		var consts : PackedStringArray = _filter_props(_working_theme.get_constant_list(type_name), query, type_hit)
		var sizes : PackedStringArray = _filter_props(_working_theme.get_font_size_list(type_name), query, type_hit)
		if colors.is_empty() && styles.is_empty() && consts.is_empty() && sizes.is_empty():
			continue
		%AdvPropsBox.add_child(_make_label("%s (%s)" % [label, type_name] if label != type_name else type_name, &"title_label"))
		_render_prop_groups(type_name, colors, styles, consts, sizes, false)
		hits += 1
		if hits >= 16:
			%AdvPropsBox.add_child(_make_label("Showing first 16 matching types. Refine search to narrow.", &"info_label"))
			break
	if hits == 0:
		%AdvPropsBox.add_child(_make_label("No matching types or properties for '%s'." % query, &"info_label"))


func _render_prop_groups(type_name : String, colors : PackedStringArray, styles : PackedStringArray, consts : PackedStringArray, sizes : PackedStringArray, show_headers : bool) -> void:
	if !colors.is_empty():
		if show_headers:
			%AdvPropsBox.add_child(_make_label("Colors", &"title_label"))
		var c_grid : GridContainer = _make_adv_grid()
		for c_name : String in colors:
			_add_adv_color_row(c_grid, type_name, c_name)
	if !styles.is_empty():
		if show_headers:
			%AdvPropsBox.add_child(_make_label("StyleBoxes", &"title_label"))
		for sb_name : String in styles:
			_add_adv_stylebox_row(type_name, sb_name)
	if !consts.is_empty() || !sizes.is_empty():
		if show_headers:
			%AdvPropsBox.add_child(_make_label("Spacing & Sizes", &"title_label"))
		var n_grid : GridContainer = _make_adv_grid()
		for k_name : String in consts:
			_add_adv_int_row(n_grid, type_name, k_name, false)
		for s_name : String in sizes:
			_add_adv_int_row(n_grid, type_name, s_name, true)
	if show_headers && colors.is_empty() && styles.is_empty() && consts.is_empty() && sizes.is_empty():
		%AdvPropsBox.add_child(_make_label("No overrides on '%s'." % ThemeCatalog.get_type_label(type_name), &"info_label"))


func _add_adv_type_banner(type_name : String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var label : String = ThemeCatalog.get_type_label(type_name)
	row.add_child(_make_label(label))
	if label != type_name:
		row.add_child(_make_label("(%s)" % type_name, &"info_label"))
	%AdvPropsBox.add_child(row)
	%AdvPropsBox.add_child(HSeparator.new())


func _make_adv_grid() -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 5)
	%AdvPropsBox.add_child(grid)
	return grid


func _add_adv_color_row(parent : Control, type_name : String, color_name : String) -> void:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 6)
	var picker : ColorPickerButton = _make_swatch_cell(row, ThemeCatalog.format_prop_name(color_name), true, func(c : Color) -> void:
		if !_syncing_ui && _working_theme != null:
			_gesture_change(func() -> void: _working_theme.set_color(color_name, type_name, c), type_name == "icons"),
		true, "%s (%s)" % [ThemeCatalog.format_prop_name(color_name), color_name])
	picker.color = _working_theme.get_color(color_name, type_name)
	row.add_child(_make_remove_btn("x", func() -> void:
		_push_undo_snapshot()
		_working_theme.clear_color(color_name, type_name)
		_sync_all_controls()
		_apply_live_preview(type_name == "icons")))
	parent.add_child(row)


func _add_adv_int_row(parent : Control, type_name : String, prop_name : String, is_font_size : bool) -> void:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 6)
	row.add_child(_make_label(ThemeCatalog.format_prop_name(prop_name), &"", true, prop_name))
	var cur : int = _working_theme.get_font_size(prop_name, type_name) if is_font_size else _working_theme.get_constant(prop_name, type_name)
	row.add_child(_make_spin(6 if is_font_size else -64, 64, cur, func(v : int) -> void:
		if !_syncing_ui && _working_theme != null:
			_gesture_change(func() -> void:
				if is_font_size:
					_working_theme.set_font_size(prop_name, type_name, v)
				else:
					_working_theme.set_constant(prop_name, type_name, v))))
	row.add_child(_make_remove_btn("x", func() -> void:
		_push_undo_snapshot()
		if is_font_size:
			_working_theme.clear_font_size(prop_name, type_name)
		else:
			_working_theme.clear_constant(prop_name, type_name)
		_sync_all_controls()
		_apply_live_preview(false)))
	parent.add_child(row)


func _add_adv_stylebox_row(type_name : String, sb_name : String) -> void:
	var sb : StyleBox = _working_theme.get_stylebox(sb_name, type_name)
	var card := PanelContainer.new()
	card.theme_type_variation = &"box"
	var margin := MarginContainer.new()
	for side : String in ["margin_left", "margin_right"]:
		margin.add_theme_constant_override(side, 8)
	for side : String in ["margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 6)
	card.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	margin.add_child(vbox)
	%AdvPropsBox.add_child(card)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	top.add_child(_make_label(ThemeCatalog.format_prop_name(sb_name), &"", false, sb_name))
	top.add_child(_make_label(sb.get_class() if sb != null else "Empty", &"info_label", true))
	top.add_child(_make_remove_btn("Remove", func() -> void:
		_push_undo_snapshot()
		_working_theme.clear_stylebox(sb_name, type_name)
		_sync_all_controls()
		_apply_live_preview(false)))
	vbox.add_child(top)

	var controls := HFlowContainer.new()
	controls.add_theme_constant_override("h_separation", 12)
	controls.add_theme_constant_override("v_separation", 6)
	vbox.add_child(controls)

	if sb is StyleBoxFlat:
		var flat : StyleBoxFlat = sb as StyleBoxFlat
		var cur_bw : int = maxi(maxi(flat.border_width_left, flat.border_width_right), maxi(flat.border_width_top, flat.border_width_bottom))
		var cur_cr : int = maxi(maxi(flat.corner_radius_top_left, flat.corner_radius_top_right), maxi(flat.corner_radius_bottom_left, flat.corner_radius_bottom_right))
		var cur_pad : int = int(maxf(0.0, maxf(maxf(flat.content_margin_left, flat.content_margin_right), maxf(flat.content_margin_top, flat.content_margin_bottom))))
		_make_swatch_cell(controls, "Fill", true, func(c : Color) -> void: _gesture_change(func() -> void: flat.bg_color = c), false, "Background fill color").color = flat.bg_color
		_make_swatch_cell(controls, "Border", true, func(c : Color) -> void: _gesture_change(func() -> void: flat.border_color = c), false, "Border color").color = flat.border_color
		_add_labeled_spin(controls, "Border Width", 0, 12, cur_bw, func(v : int) -> void: _gesture_change(func() -> void: flat.set_border_width_all(v)))
		_add_labeled_spin(controls, "Corner Radius", 0, 24, cur_cr, func(v : int) -> void: _gesture_change(func() -> void: flat.set_corner_radius_all(v)))
		_add_labeled_spin(controls, "Padding", 0, 24, cur_pad, func(v : int) -> void: _gesture_change(func() -> void: flat.set_content_margin_all(float(v))))
	elif sb is StyleBoxLine:
		var line : StyleBoxLine = sb as StyleBoxLine
		_make_swatch_cell(controls, "Line Color", true, func(c : Color) -> void: _gesture_change(func() -> void: line.color = c), false, "Separator line color").color = line.color
		_add_labeled_spin(controls, "Thickness", 1, 12, line.thickness, func(v : int) -> void: _gesture_change(func() -> void: line.thickness = v))
	else:
		controls.add_child(_make_label("Empty style (transparent)", &"info_label"))
		var conv := Button.new()
		conv.text = "Convert to Flat Style"
		conv.pressed.connect(func() -> void:
			_push_undo_snapshot()
			_working_theme.set_stylebox(sb_name, type_name, ThemeCatalog._make_flat(Color(0.2, 0.2, 0.2, 1.0), 5))
			_rebuild_advanced_props()
			_apply_live_preview(false))
		controls.add_child(conv)


func _gesture_change(apply_fn : Callable, refresh_icons : bool = false) -> void:
	_begin_gesture_edit()
	apply_fn.call()
	_apply_live_preview(refresh_icons)


func _make_label(text : String, variation : StringName = &"", expand : bool = false, tip : String = "") -> Label:
	var lbl := Label.new()
	lbl.text = text
	if variation != &"":
		lbl.theme_type_variation = variation
	if !tip.is_empty():
		lbl.tooltip_text = tip
	if expand:
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.clip_text = true
		lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return lbl


func _make_spin(min_v : int, max_v : int, cur_v : int, on_change : Callable) -> SpinBox:
	var spin := SpinBox.new()
	spin.custom_minimum_size = Vector2(74, 0)
	spin.min_value = min_v
	spin.max_value = max_v
	spin.suffix = "px"
	spin.value = cur_v
	spin.value_changed.connect(func(v : float) -> void: on_change.call(int(v)))
	return spin


func _add_labeled_spin(parent : Control, label_text : String, min_v : int, max_v : int, cur_v : int, on_change : Callable) -> void:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	box.add_child(_make_label(label_text))
	box.add_child(_make_spin(min_v, max_v, cur_v, on_change))
	parent.add_child(box)


func _make_remove_btn(label_text : String, on_pressed : Callable) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.tooltip_text = "Remove this override"
	btn.pressed.connect(on_pressed)
	return btn


func _refresh_add_prop_options() -> void:
	if _working_theme == null:
		%AdvAddRow.visible = false
		return
	var type_name : String = _selected_advanced_type()
	var prev_kind : int = int(%AddKindOption.get_item_metadata(%AddKindOption.selected)) if %AddKindOption.selected >= 0 && %AddKindOption.selected < %AddKindOption.item_count else -1

	_syncing_ui = true
	%AddKindOption.clear()
	var sel_idx : int = 0
	for k : int in KIND_LABELS.size():
		if !ThemeCatalog.get_available_properties(_working_theme, type_name, k).is_empty():
			var idx : int = %AddKindOption.item_count
			%AddKindOption.add_item(KIND_LABELS[k])
			%AddKindOption.set_item_metadata(idx, k)
			if k == prev_kind:
				sel_idx = idx
	var has_any : bool = %AddKindOption.item_count > 0
	%AdvAddRow.visible = has_any
	if has_any:
		%AddKindOption.select(sel_idx)
	_syncing_ui = false
	if has_any:
		_populate_add_prop_list()


func _populate_add_prop_list() -> void:
	if _working_theme == null || %AddKindOption.selected < 0:
		return
	var kind : int = int(%AddKindOption.get_item_metadata(%AddKindOption.selected))
	_syncing_ui = true
	%AddPropOption.clear()
	for prop : String in ThemeCatalog.get_available_properties(_working_theme, _selected_advanced_type(), kind):
		var idx : int = %AddPropOption.item_count
		%AddPropOption.add_item(ThemeCatalog.format_prop_name(prop))
		%AddPropOption.set_item_metadata(idx, prop)
	if %AddPropOption.item_count > 0:
		%AddPropOption.select(0)
	_syncing_ui = false


func _on_add_advanced_prop() -> void:
	if _working_theme == null || %AddKindOption.selected < 0 || %AddPropOption.selected < 0:
		return
	var type_name : String = _selected_advanced_type()
	var prop_name : String = str(%AddPropOption.get_item_metadata(%AddPropOption.selected))
	if type_name.is_empty() || prop_name.is_empty():
		return
	var kind : int = int(%AddKindOption.get_item_metadata(%AddKindOption.selected))
	var val : Variant = ThemeCatalog.get_default_property_value(_working_theme, type_name, kind, prop_name)
	_push_undo_snapshot()
	if kind == 0:
		_working_theme.set_color(prop_name, type_name, val as Color)
	elif kind == 1:
		_working_theme.set_stylebox(prop_name, type_name, val as StyleBox)
	elif kind == 2:
		_working_theme.set_constant(prop_name, type_name, int(val))
	elif kind == 3:
		_working_theme.set_font_size(prop_name, type_name, int(val))
	_rebuild_advanced_props()
	_apply_live_preview(type_name == "icons")
	_set_status("Added %s to %s." % [ThemeCatalog.format_prop_name(prop_name), ThemeCatalog.get_type_label(type_name)])


# --- Helpers ---

func _filter_props(props : PackedStringArray, query : String, include_all : bool) -> PackedStringArray:
	if include_all:
		return props
	var out := PackedStringArray()
	for p : String in props:
		if p.to_lower().contains(query):
			out.append(p)
	return out


func _clear_children(node : Node) -> void:
	for child : Node in node.get_children():
		child.queue_free()


func _editable_name_for(display_name : String, path : String) -> String:
	if ThemeStore.is_user_theme_path(path):
		return display_name
	if ThemeStore.is_reserved_theme_name(display_name):
		return _unique_theme_name("My Custom Theme" if display_name.to_lower() == "default" else display_name + " Custom")
	return display_name


func _unique_theme_name(base : String) -> String:
	var candidate : String = base
	var n : int = 2
	while ThemeStore.is_reserved_theme_name(candidate) || FileAccess.file_exists(ThemeStore.get_save_path(candidate)):
		candidate = "%s %d" % [base, n]
		n += 1
	return candidate


func _name_for_path(path : String, fallback : String) -> String:
	for entry : Dictionary in _installed_entries:
		if str(entry["path"]) == path:
			return str(entry["name"])
	return fallback


func _update_delete_menu_item() -> void:
	var popup : PopupMenu = %FileMenuBtn.get_popup()
	var item_idx : int = popup.get_item_index(FILE_DELETE_ID)
	if item_idx != -1:
		popup.set_item_disabled(item_idx, !ThemeStore.is_user_theme_path(_loaded_path) || !FileAccess.file_exists(_loaded_path))


func _set_status(msg : String) -> void:
	%StatusLabel.text = msg
