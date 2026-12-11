class_name ThemeCatalog
extends RefCounted

# Starter palettes, GoZen theme mappings, and ThemeDB property helpers.

# [name, accent, background, surface, control, text, text_muted, icons, border, warning, radius]
const PRESET_SPECS : Array[Array] = [
	["GoZen Default", "#a61af2", "#2a2a2a", "#222222", "#333333", "#f2f2f2", "#bbbbbb", "#808080", "#616161", "#ff4040", 7],
	["Midnight OLED", "#a61af2", "#050505", "#121212", "#1c1c1c", "#f2f2f2", "#a8a8a8", "#e6e6e6", "#383838", "#ff4747", 7],
	["Clean Light", "#9424e0", "#e8e9ec", "#f6f7f9", "#e0e2e6", "#212429", "#616670", "#2e3038", "#bdbfc7", "#d12424", 7],
	["Godot Modern", "#699ce8", "#252b34", "#1e232b", "#333b47", "#e8edf5", "#a6b0bf", "#e0e8f2", "#4a5463", "#ff6161", 5],
	["Catppuccin Mocha", "#cba6f7", "#181825", "#1e1e2e", "#313244", "#cdd6f4", "#a6adc8", "#bac2de", "#45475a", "#f38ba8", 7],
	["Nord Frost", "#88c0d0", "#2e3440", "#363d4b", "#434c5e", "#eceff4", "#b8c0cf", "#d8dee9", "#525c6f", "#bf616a", 6],
	["Dracula", "#bd93f9", "#20222c", "#282a36", "#44475a", "#f8f8f2", "#adb3d1", "#e6e6f0", "#6272a4", "#ff5555", 7],
	["Gruvbox Dark", "#fabd2f", "#1d2021", "#282828", "#3c3836", "#ebdbb2", "#a89984", "#d5c4a1", "#504945", "#fb4934", 5],
	["Solarized Dark", "#2aa198", "#00232c", "#002b36", "#073642", "#93a1a1", "#657b83", "#93a1a1", "#244d58", "#dc322f", 6],
	["Rose Pine", "#ebbcba", "#191724", "#1f1d2e", "#26233a", "#e0def4", "#908caa", "#c4a7e7", "#403d52", "#eb6f92", 7],
]

# [key, label, edit_alpha]
const PALETTE_COLOR_ROWS : Array[Array] = [
	["accent", "Accent", false],
	["warning", "Warning", false],
	["background", "Background", false],
	["surface", "Surface", false],
	["control", "Controls", false],
	["border", "Borders", false],
	["text", "Text", false],
	["text_muted", "Muted Text", false],
	["icons", "Icons", false],
]

# [label, normal_style, focus_style]
const TIMELINE_CLIP_STYLES : Array[Array] = [
	["Video", "ClipVideoNormal", "ClipVideoFocus"],
	["Audio", "ClipAudioNormal", "ClipAudioFocus"],
	["Image", "ClipImageNormal", "ClipImageFocus"],
	["Color", "ClipColorNormal", "ClipColorFocus"],
	["Text", "ClipTextNormal", "ClipTextFocus"],
	["Scene", "ClipSceneNormal", "ClipSceneFocus"],
	["Drag Preview", "ClipPreview", ""],
	["Invalid Drop", "ClipInvalid", ""],
]

# [section_name, entries: [label, type_name, color_name, edit_alpha]]
const TIMELINE_COLOR_SECTIONS : Array[Array] = [
	[
		"Timeline & Ruler",
		[
			["Playhead", "Timeline", "playhead", true],
			["Track Line", "Timeline", "track_line", true],
			["Clip Text", "Timeline", "clip_text", false],
			["Audio Waveform", "Timeline", "audio_wave", true],
			["Muted Waveform", "Timeline", "audio_wave_muted", true],
			["Render Region", "TimeStamps", "render_region", false],
			["Ruler Text", "TimeStamps", "text_color", true],
			["Ruler Ticks", "TimeStamps", "tick_color", true],
			["Box Select Border", "Timeline", "box_select_border", true],
			["Box Select Fill", "Timeline", "box_select_fill", true],
			["Split Line", "Timeline", "split", true],
			["Track Muted Tint", "Timeline", "track_muted", true],
			["Track Locked Tint", "Timeline", "track_locked", true],
			["Fade Area", "Timeline", "fade_area", true],
			["Fade Line", "Timeline", "fade_line", true],
			["Fade Handle", "Timeline", "fade_handle", true],
			["Speed Tint", "Timeline", "speed_tint", true],
			["Clip Resize Tint", "Timeline", "resizing", true],
		],
	],
	[
		"Keyframes & Effects",
		[
			["Keyframe Background", "KeyframeTrack", "bg_color", true],
			["Keyframe Track Bar", "KeyframeTrack", "track_bar_color", true],
			["Keyframe Dot", "KeyframeTrack", "keyframe_color", false],
			["Selected Keyframe", "KeyframeTrack", "selected_color", false],
			["Effect Drop Line", "EffectsPanel", "drop_line_color", false],
			["Dock Tab Overlay", "DockableTab", "overlay_color", true],
			["Proxy Loading Bar", "FileTree", "proxy_loading_color", true],
			["Wave Loading Bar", "FileTree", "wave_loading_color", true],
			["Replace-Audio Wave", "ATOWave", "wave_color", true],
			["Replace-Audio Playhead", "ATOWave", "playhead_color", true],
		],
	],
]

# [category_name, type_names]
const ADVANCED_CATEGORIES : Array[Array] = [
	["Panels & Popups", ["background", "PanelContainer", "TabContainer", "box", "PopupMenu", "TooltipPanel", "overlay_background", "FoldableContainer", "MarginContainer"]],
	["Buttons & Tabs", ["Button", "main_button", "workspace_button", "side_bar_button", "file_tab_button", "render_profile_button", "CheckButton", "CheckBox", "OptionButton", "MenuButton"]],
	["Text & Inputs", ["Label", "title_label", "info_label", "warning_label", "LineEdit", "TextEdit", "SpinBox", "TooltipLabel", "MenuBar", "HSeparator", "VSeparator"]],
	["Timeline & Lists", ["Timeline", "TimeStamps", "timeline_panel", "timestamps_panel", "TrackControlPanel", "TrackControlPanelMuted", "KeyframeTrack", "Tree", "ItemList", "FileTree"]],
	["Effects & Other", ["accent", "icons", "EffectsPanel", "EffectContainer", "EffectAudioButton", "EffectVisualButton", "DockableTab", "ATOWave", "ProgressOverlay", "StartupScreen", "MuteButton", "LockButton", "VisibilityButton"]],
]

const TYPE_LABELS : Dictionary = {
	"background": "Window Background",
	"PanelContainer": "Panels",
	"TabContainer": "Tab Containers",
	"box": "Card / Box",
	"PopupMenu": "Popup Menus",
	"TooltipPanel": "Tooltip Panel",
	"TooltipLabel": "Tooltip Text",
	"overlay_background": "Modal Overlay",
	"FoldableContainer": "Foldable Sections",
	"MarginContainer": "Panel Padding",
	"Button": "Buttons",
	"main_button": "Primary Button",
	"workspace_button": "Workspace Tabs",
	"side_bar_button": "Sidebar Buttons",
	"file_tab_button": "File Tab Buttons",
	"render_profile_button": "Render Profile Button",
	"title_label": "Section Titles",
	"info_label": "Muted / Info Text",
	"warning_label": "Warning Text",
	"timeline_panel": "Timeline Background",
	"timestamps_panel": "Ruler Background",
	"TrackControlPanel": "Track Header",
	"TrackControlPanelMuted": "Muted Track Header",
	"accent": "Accent Color",
	"icons": "Icon Tint",
	"ATOWave": "Replace-Audio Wave",
}

# [type_name, style_name, mode] (mode: 0=all, 1=left, 2=top)
const ROUNDED_STYLES : Array[Array] = [
	["Button", "normal", 0], ["Button", "hover", 0], ["Button", "pressed", 0],
	["PanelContainer", "panel", 0], ["TabContainer", "panel", 0], ["Tree", "panel", 0],
	["box", "panel", 0], ["main_button", "normal", 0], ["main_button", "hover", 0], ["main_button", "pressed", 0], ["render_profile_button", "pressed", 0],
	["LineEdit", "normal", 0], ["LineEdit", "focus", 0], ["LineEdit", "read_only", 0],
	["TextEdit", "normal", 0], ["TextEdit", "focus", 0], ["TextEdit", "read_only", 0],
	["side_bar_button", "normal", 1], ["side_bar_button", "hover", 1], ["side_bar_button", "pressed", 1],
	["file_tab_button", "pressed", 2],
	["TabContainer", "tab_selected", 2], ["TabContainer", "tab_unselected", 2], ["TabContainer", "tab_hovered", 2],
]

const PALETTE_APPLY_ORDER : PackedStringArray = [
	"background", "surface", "control", "accent",
	"text", "text_muted", "icons", "border", "warning",
	"corner_radius", "font_size", "panel_margin",
]

static var _default_theme_cache : Theme = null


static func get_preset(index : int) -> Dictionary:
	var s : Array = PRESET_SPECS[clampi(index, 0, PRESET_SPECS.size() - 1)]
	return {
		"name": str(s[0]),
		"accent": Color(str(s[1])),
		"background": Color(str(s[2])),
		"surface": Color(str(s[3])),
		"control": Color(str(s[4])),
		"text": Color(str(s[5])),
		"text_muted": Color(str(s[6])),
		"icons": Color(str(s[7])),
		"border": Color(str(s[8])),
		"warning": Color(str(s[9])),
		"corner_radius": int(s[10]),
		"font_size": 14,
		"panel_margin": 7,
	}


static func get_type_label(type_name : String) -> String:
	return str(TYPE_LABELS.get(type_name, type_name))


static func format_prop_name(raw_name : String) -> String:
	var out : PackedStringArray = []
	for w : String in raw_name.replace("_", " ").split(" ", false):
		var low : String = w.to_lower()
		out.append("Background" if low == "bg" else ("Horizontal" if low == "h" else ("Vertical" if low == "v" else w.capitalize())))
	return " ".join(out)


static func get_available_properties(theme : Theme, type_name : String, kind : int) -> Array[String]:
	if theme == null || type_name.is_empty():
		return []
	var candidates : Dictionary = {}
	var dt : Theme = ThemeDB.get_default_theme()
	var base : String = String(theme.get_type_variation_base(type_name))
	var lookup : String = base if !base.is_empty() else type_name
	if dt != null:
		for p : String in _list_props(dt, lookup, kind):
			candidates[p] = true
		if lookup != type_name:
			for p : String in _list_props(dt, type_name, kind):
				candidates[p] = true
	var gz : Theme = _get_gozen_default_theme()
	if gz != null:
		for p : String in _list_props(gz, type_name, kind):
			candidates[p] = true

	var existing : Dictionary = {}
	for p : String in _list_props(theme, type_name, kind):
		existing[p] = true

	var out : Array[String] = []
	for p : String in candidates.keys():
		if !existing.has(p):
			out.append(p)
	out.sort()
	return out


static func get_default_property_value(theme : Theme, type_name : String, kind : int, prop_name : String) -> Variant:
	var gz : Theme = _get_gozen_default_theme()
	if gz != null && _list_props(gz, type_name, kind).has(prop_name):
		return _read_prop_copy(gz, type_name, kind, prop_name)
	var dt : Theme = ThemeDB.get_default_theme()
	var base : String = String(theme.get_type_variation_base(type_name)) if theme != null else ""
	var lookup : String = base if !base.is_empty() else type_name
	if dt != null && _list_props(dt, lookup, kind).has(prop_name):
		return _read_prop_copy(dt, lookup, kind, prop_name)
	if kind == 0:
		return Color.WHITE
	if kind == 1:
		return _make_flat(Color(0.2, 0.2, 0.2, 1.0), 5)
	return 4 if kind == 2 else 14


static func get_types_for_category(theme : Theme, cat_idx : int) -> Array[String]:
	if theme == null || cat_idx < 0 || cat_idx >= ADVANCED_CATEGORIES.size():
		return []
	var all_types : PackedStringArray = theme.get_type_list()
	var result : Array[String] = []
	for t : String in ADVANCED_CATEGORIES[cat_idx][1]:
		if all_types.has(t):
			result.append(t)
	if cat_idx == ADVANCED_CATEGORIES.size() - 1:
		var known : Dictionary = {}
		for cat : Array in ADVANCED_CATEGORIES:
			for t : String in cat[1]:
				known[t] = true
		var extras : Array[String] = []
		for t : String in all_types:
			if !known.has(t):
				extras.append(t)
		extras.sort()
		result.append_array(extras)
	return result


static func extract_palette(theme : Theme) -> Dictionary:
	var fb : Dictionary = get_preset(0)
	var surface : Color = _read_style_bg(theme, "PanelContainer", "panel", fb["surface"])
	var def_text : Color = Color(0.15, 0.15, 0.15, 1.0) if surface.get_luminance() > 0.5 else Color(0.95, 0.95, 0.95, 1.0)
	var btn_sb : StyleBoxFlat = _get_flat(theme, "Button", "normal")
	return {
		"accent": _read_color(theme, "accent", "color", fb["accent"]),
		"background": _read_style_bg(theme, "background", "panel", fb["background"]),
		"surface": surface,
		"control": _read_style_bg(theme, "Button", "normal", fb["control"]),
		"text": _read_color(theme, "Label", "font_color", _read_color(theme, "Tree", "font_color", def_text)),
		"text_muted": _read_color(theme, "info_label", "font_color", fb["text_muted"]),
		"icons": _read_color(theme, "icons", "color", fb["icons"]),
		"border": _read_color(theme, "Timeline", "track_line", fb["border"]),
		"warning": _read_color(theme, "warning_label", "font_color", fb["warning"]),
		"corner_radius": clampi(btn_sb.corner_radius_top_left if btn_sb != null else 7, 0, 16),
		"font_size": clampi(theme.default_font_size if theme.default_font_size > 0 else 14, 10, 24),
		"panel_margin": clampi(theme.get_constant("margin_left", "MarginContainer") if theme.has_constant("margin_left", "MarginContainer") else 7, 0, 16),
	}


static func apply_palette(theme : Theme, pal : Dictionary) -> void:
	for key : String in PALETTE_APPLY_ORDER:
		if pal.has(key):
			apply_palette_field(theme, key, pal[key])


static func apply_palette_field(theme : Theme, key : String, value : Variant) -> void:
	match key:
		"accent":
			_apply_accent(theme, value as Color)
		"background":
			_set_flat_bg(theme, "background", "panel", value as Color)
			var c : Color = value as Color
			_set_flat_bg(theme, "overlay_background", "panel", Color(c.r, c.g, c.b, 0.72))
		"surface":
			_apply_surface(theme, value as Color)
		"control":
			_apply_control(theme, value as Color)
		"text":
			_apply_text(theme, value as Color)
		"text_muted":
			_apply_text_muted(theme, value as Color)
		"icons":
			theme.set_color("color", "icons", value as Color)
		"border":
			_apply_border(theme, value as Color)
		"warning":
			for pair : Array in [["warning_label", "font_color"], ["ProgressOverlay", "error_color"], ["VisibilityButton", "hidden_modulate"], ["MuteButton", "font_pressed_color"]]:
				theme.set_color(str(pair[1]), str(pair[0]), value as Color)
		"corner_radius":
			_apply_corner_radius(theme, int(value))
		"font_size":
			theme.default_font_size = clampi(int(value), 8, 28)
		"panel_margin":
			var m : int = clampi(int(value), 0, 24)
			for side : String in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
				theme.set_constant(side, "MarginContainer", m)


static func _apply_accent(theme : Theme, c : Color) -> void:
	var is_bright : bool = c.get_luminance() > 0.52
	var on_accent : Color = Color(0.08, 0.08, 0.08, 1.0) if is_bright else Color.WHITE
	var hover_bg : Color = c.darkened(0.09) if is_bright else c.lightened(0.12)
	var pressed_bg : Color = c.darkened(0.18) if is_bright else c.darkened(0.15)
	var existing_main : StyleBoxFlat = _get_flat(theme, "main_button", "normal")
	var fallback_r : int = existing_main.corner_radius_top_left if existing_main != null else _read_button_radius(theme)
	theme.set_color("color", "accent", c)
	theme.set_color("drop_line_color", "EffectsPanel", c)
	theme.set_color("render_region", "TimeStamps", c)
	theme.set_color("overlay_color", "DockableTab", Color(c.r, c.g, c.b, 0.4))
	theme.set_color("box_select_border", "Timeline", Color(c.r, c.g, c.b, 0.6))
	theme.set_color("box_select_fill", "Timeline", Color(c.r, c.g, c.b, 0.2))
	theme.set_color("font_hover_color", "workspace_button", c)
	for prop : String in ["font_pressed_color", "font_hover_pressed_color"]:
		theme.set_color(prop, "workspace_button", on_accent)
	for prop : String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		theme.set_color(prop, "main_button", on_accent)
	theme.set_color("font_disabled_color", "main_button", Color(on_accent.r, on_accent.g, on_accent.b, 0.55))
	for pair : Array in [["normal", c], ["hover", hover_bg], ["pressed", pressed_bg]]:
		var st_name : String = str(pair[0])
		var existed : bool = _get_flat(theme, "main_button", st_name) != null
		var sb : StyleBoxFlat = _set_flat_bg(theme, "main_button", st_name, pair[1] as Color)
		_ensure_padding(sb, 7.0, 2.0)
		if !existed:
			sb.set_corner_radius_all(fallback_r)
	_set_flat_bg(theme, "workspace_button", "pressed", c)


static func _apply_surface(theme : Theme, c : Color) -> void:
	var is_light : bool = c.get_luminance() > 0.5
	for t : String in ["PanelContainer", "TabContainer", "Tree", "ItemList", "timeline_panel"]:
		_set_flat_bg(theme, t, "panel", c)
	_set_flat_bg(theme, "file_tab_button", "pressed", c)
	_set_flat_bg(theme, "TooltipPanel", "panel", c.darkened(0.04 if is_light else 0.15))

	var field_bg : Color = c.darkened(0.06 if is_light else 0.18)
	var field_ro_bg : Color = c.darkened(0.03 if is_light else 0.12)
	var field_border : Color = c.darkened(0.25) if is_light else c.lightened(0.18)
	var focus_border : Color = c.darkened(0.45) if is_light else c.lightened(0.35)
	for field_type : String in ["LineEdit", "TextEdit"]:
		for spec : Array in [["normal", field_bg, field_border], ["focus", field_bg, focus_border], ["read_only", field_ro_bg, field_border]]:
			var sb : StyleBoxFlat = _set_flat_bg(theme, field_type, str(spec[0]), spec[1] as Color)
			sb.border_color = spec[2] as Color
			sb.border_width_bottom = maxi(sb.border_width_bottom, 2)
			_ensure_padding(sb, 6.0, 3.0)

	_ensure_padding(_set_flat_bg(theme, "FoldableContainer", "panel", c.darkened(0.05) if is_light else c.lightened(0.04)), 6.0, 4.0)
	_style_tab(theme, "tab_selected", c)


static func _apply_control(theme : Theme, c : Color) -> void:
	var is_light : bool = c.get_luminance() > 0.5
	var hover : Color = c.darkened(0.08) if is_light else c.lightened(0.10)
	var pressed : Color = c.darkened(0.15 if is_light else 0.18)
	var popup_bg : Color = c.lightened(0.04 if is_light else 0.08)

	for t : String in ["Button", "side_bar_button"]:
		_set_flat_bg(theme, t, "normal", c)
		_set_flat_bg(theme, t, "hover", hover)
		_set_flat_bg(theme, t, "pressed", pressed)
	_set_flat_bg(theme, "workspace_button", "normal", c)
	_set_flat_bg(theme, "workspace_button", "hover", hover)
	_set_flat_bg(theme, "render_profile_button", "pressed", c)
	_set_flat_bg(theme, "box", "panel", popup_bg)
	_set_flat_bg(theme, "PopupMenu", "panel", popup_bg)
	_ensure_padding(_set_flat_bg(theme, "PopupMenu", "hover", hover), 6.0, 3.0)
	for pair : Array in [["ItemList", "hovered", hover], ["ItemList", "selected", pressed], ["ItemList", "selected_focus", pressed], ["Tree", "selected", pressed], ["Tree", "selected_focus", pressed]]:
		_set_flat_bg(theme, str(pair[0]), str(pair[1]), pair[2] as Color)
	_set_flat_bg(theme, "timestamps_panel", "panel", c)
	_ensure_padding(_set_flat_bg(theme, "FoldableContainer", "title_panel", hover), 6.0, 4.0)
	_ensure_padding(_set_flat_bg(theme, "FoldableContainer", "title_collapsed_panel", c), 6.0, 4.0)
	_style_tab(theme, "tab_unselected", c)
	_style_tab(theme, "tab_hovered", hover)


static func _apply_text(theme : Theme, c : Color) -> void:
	var hover : Color = c.darkened(0.35) if c.get_luminance() < 0.5 else Color.WHITE
	var disabled : Color = Color(c.r, c.g, c.b, 0.45)

	theme.set_color("font_color", "Label", c)
	theme.set_color("font_color", "TooltipLabel", c)
	theme.set_color("clip_text", "Timeline", c)
	theme.set_color("font_color", "SpinBox", c)

	for t : String in ["Button", "CheckButton", "CheckBox", "OptionButton", "MenuBar", "MenuButton", "workspace_button"]:
		theme.set_color("font_color", t, c)
		theme.set_color("font_focus_color", t, c)
		theme.set_color("font_disabled_color", t, disabled)
		if t != "workspace_button":
			for p : String in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
				theme.set_color(p, t, hover)

	for t : String in ["LineEdit", "TextEdit"]:
		theme.set_color("font_color", t, c)
		theme.set_color("caret_color", t, c)
		theme.set_color("font_placeholder_color", t, Color(c.r, c.g, c.b, 0.5))
		theme.set_color("font_uneditable_color", t, disabled)

	theme.set_color("font_color", "PopupMenu", c)
	theme.set_color("font_hover_color", "PopupMenu", hover)
	theme.set_color("font_disabled_color", "PopupMenu", disabled)
	theme.set_color("font_color", "Tree", c)
	theme.set_color("font_selected_color", "Tree", hover)
	theme.set_color("title_button_color", "Tree", c)
	theme.set_color("font_color", "ItemList", c)
	theme.set_color("font_hovered_color", "ItemList", hover)
	theme.set_color("font_selected_color", "ItemList", hover)
	theme.set_color("font_selected_color", "TabContainer", hover)
	theme.set_color("font_unselected_color", "TabContainer", Color(c.r, c.g, c.b, 0.65))
	for t : String in ["FoldableContainer", "EffectContainer"]:
		theme.set_color("font_color", t, c)
		theme.set_color("collapsed_font_color", t, c)


static func _apply_text_muted(theme : Theme, c : Color) -> void:
	for pair : Array in [["info_label", "font_color"], ["title_label", "font_color"], ["MuteButton", "font_color"], ["MuteButton", "font_hover_color"], ["PopupMenu", "font_accelerator_color"]]:
		theme.set_color(str(pair[1]), str(pair[0]), c)
	theme.set_color("text_color", "TimeStamps", Color(c.r, c.g, c.b, 0.72))


static func _apply_border(theme : Theme, c : Color) -> void:
	theme.set_color("track_line", "Timeline", c)
	theme.set_color("tick_color", "TimeStamps", Color(c.r, c.g, c.b, 0.6))
	for t : String in ["PopupMenu", "TrackControlPanel", "TrackControlPanelMuted"]:
		var sb : StyleBoxFlat = _get_flat(theme, t, "panel")
		if sb != null:
			sb.border_color = c
	for sep_type : String in ["HSeparator", "VSeparator"]:
		var sb : StyleBox = theme.get_stylebox("separator", sep_type) if theme.has_stylebox("separator", sep_type) else null
		if sb is StyleBoxLine:
			(sb as StyleBoxLine).color = Color(c.r, c.g, c.b, 0.78)


static func _apply_corner_radius(theme : Theme, radius : int) -> void:
	var r : int = clampi(radius, 0, 20)
	for entry : Array in ROUNDED_STYLES:
		var sb : StyleBoxFlat = _get_flat(theme, str(entry[0]), str(entry[1]))
		if sb == null:
			continue
		var mode : int = int(entry[2])
		sb.set_corner_radius_all(r if mode == 0 else 0)
		if mode == 1:
			sb.corner_radius_top_left = r
			sb.corner_radius_bottom_left = r
		elif mode == 2:
			sb.corner_radius_top_left = r
			sb.corner_radius_top_right = r
	for st : String in ["panel", "hover"]:
		var popup_sb : StyleBoxFlat = _get_flat(theme, "PopupMenu", st)
		if popup_sb != null:
			popup_sb.set_corner_radius_all(mini(r, 6 if st == "panel" else 4))


static func _get_gozen_default_theme() -> Theme:
	if _default_theme_cache == null && ResourceLoader.exists(Library.THEME_DEFAULT):
		_default_theme_cache = load(Library.THEME_DEFAULT) as Theme
	return _default_theme_cache


static func _list_props(theme : Theme, type_name : String, kind : int) -> PackedStringArray:
	if kind == 0:
		return theme.get_color_list(type_name)
	if kind == 1:
		return theme.get_stylebox_list(type_name)
	if kind == 2:
		return theme.get_constant_list(type_name)
	return theme.get_font_size_list(type_name) if kind == 3 else PackedStringArray()


static func _read_prop_copy(theme : Theme, type_name : String, kind : int, prop_name : String) -> Variant:
	if kind == 0:
		return theme.get_color(prop_name, type_name)
	if kind == 1:
		var sb : StyleBox = theme.get_stylebox(prop_name, type_name)
		var dup : StyleBox = sb.duplicate(true) as StyleBox if sb != null else null
		if dup != null:
			dup.resource_path = ""
			return dup
		return _make_flat(Color(0.2, 0.2, 0.2, 1.0), 5)
	return theme.get_constant(prop_name, type_name) if kind == 2 else theme.get_font_size(prop_name, type_name)


static func _read_color(theme : Theme, type_name : String, color_name : String, fallback : Color) -> Color:
	return theme.get_color(color_name, type_name) if theme.has_color(color_name, type_name) else fallback


static func _read_style_bg(theme : Theme, type_name : String, style_name : String, fallback : Color) -> Color:
	var sb : StyleBoxFlat = _get_flat(theme, type_name, style_name)
	return sb.bg_color if sb != null else fallback


static func _get_flat(theme : Theme, type_name : String, style_name : String) -> StyleBoxFlat:
	if !theme.has_stylebox(style_name, type_name):
		return null
	return theme.get_stylebox(style_name, type_name) as StyleBoxFlat


static func _make_flat(bg : Color, radius : int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(radius)
	return sb


static func _set_flat_bg(theme : Theme, type_name : String, style_name : String, bg : Color) -> StyleBoxFlat:
	var sb : StyleBoxFlat = _get_flat(theme, type_name, style_name)
	if sb != null:
		sb.bg_color = bg
		return sb
	sb = _make_flat(bg, 5)
	theme.set_stylebox(style_name, type_name, sb)
	return sb


static func _read_button_radius(theme : Theme) -> int:
	var btn_sb : StyleBoxFlat = _get_flat(theme, "Button", "normal")
	return clampi(btn_sb.corner_radius_top_left, 0, 20) if btn_sb != null else 7


static func _style_tab(theme : Theme, style_name : String, bg : Color) -> void:
	var sb : StyleBoxFlat = _set_flat_bg(theme, "TabContainer", style_name, bg)
	var r : int = _read_button_radius(theme)
	_ensure_padding(sb, 10.0, 4.0)
	sb.set_corner_radius_all(0)
	sb.corner_radius_top_left = r
	sb.corner_radius_top_right = r


static func _ensure_padding(sb : StyleBoxFlat, h : float, v : float) -> void:
	if sb.content_margin_left < 0.0:
		sb.content_margin_left = h
	if sb.content_margin_right < 0.0:
		sb.content_margin_right = h
	if sb.content_margin_top < 0.0:
		sb.content_margin_top = v
	if sb.content_margin_bottom < 0.0:
		sb.content_margin_bottom = v
