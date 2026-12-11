extends PanelContainer


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")
const DevSuiteRuntime = preload("res://modules/gozen_dev/Scripts/DevSuiteRuntime.gd")
const DevCodeRenderer = preload("res://modules/gozen_dev/Scripts/DevCodeRenderer.gd")
const DevMathRenderer = preload("res://modules/gozen_dev/Scripts/DevMathRenderer.gd")
const DevAlgoRenderer = preload("res://modules/gozen_dev/Scripts/DevAlgoRenderer.gd")
const DevGameRenderer = preload("res://modules/gozen_dev/Scripts/DevGameRenderer.gd")
const DevShaderCompiler = preload("res://modules/gozen_dev/Scripts/DevShaderCompiler.gd")
const DevShaderStore = preload("res://modules/gozen_dev/Scripts/DevShaderStore.gd")

const DEFAULT_CODE_BEFORE : String = """extends CharacterBody2D

@export var speed : float = 280.0

func _physics_process(delta : float) -> void:
\tvar dir : float = Input.get_axis("ui_left", "ui_right")
\tvelocity.x = dir * speed
\tmove_and_slide()"""

const DEFAULT_CODE_AFTER : String = """extends CharacterBody2D

@export var speed : float = 280.0
@export var accel : float = 1800.0

func _physics_process(delta : float) -> void:
\tvar dir : float = Input.get_axis("ui_left", "ui_right")
\tvelocity.x = move_toward(velocity.x, dir * speed, accel * delta)
\tmove_and_slide()"""

const TAB_CATEGORIES : PackedStringArray = ["code", "math", "algo", "gamedev"]

# [config_key, unique_node_name, default_val, strip_or_int] (strip_or_int: 0=raw, 1=strip, 2=int)
const FIELDS_BY_CAT : Dictionary = {
	"code": [
		["mode", "CodeModeOption", 0, 0], ["language", "CodeLangOption", 0, 0], ["title", "CodeTitleEdit", "code.gd", 1],
		["font_size", "CodeFontSpin", 28, 2], ["reveal_mode", "CodeRevealOption", 0, 0], ["focus_lines", "CodeFocusEdit", "", 1],
		["show_line_numbers", "CodeNumsCheck", true, 0], ["collapse_removed", "CodeCollapseCheck", false, 0],
		["code", "CodeBeforeEdit", "", 0], ["code_after", "CodeAfterEdit", "", 0],
	],
	"math": [
		["mode", "MathModeOption", 0, 0], ["title", "MathTitleEdit", "Math Visualizer", 1], ["expressions", "MathExprEdit", null, 0],
		["x_min", "MathXMin", -6.0, 0], ["x_max", "MathXMax", 6.0, 0], ["y_min", "MathYMin", -3.5, 0], ["y_max", "MathYMax", 3.5, 0],
		["vectors_spec", "MathVecEdit", null, 0], ["show_sum", "MathSumCheck", true, 0], ["show_matrix", "MathMatCheck", false, 0],
		["mat_a", "MathMatA", 1.2, 0], ["mat_b", "MathMatB", 0.5, 0], ["mat_c", "MathMatC", -0.3, 0], ["mat_d", "MathMatD", 1.1, 0],
		["subtitle", "MathSubtitleEdit", "", 0], ["formula", "MathFormulaEdit", null, 0],
	],
	"algo": [
		["mode", "AlgoModeOption", 0, 0], ["title", "AlgoTitleEdit", "Diagram", 1], ["graph_layout", "AlgoLayoutOption", 0, 0],
		["active_path", "AlgoActivePathEdit", "", 1], ["graph_spec", "AlgoGraphEdit", null, 0], ["struct_style", "AlgoStructStyleOption", 0, 0],
		["struct_spec", "AlgoStructEdit", null, 0], ["grid_solver", "AlgoGridSolverOption", 0, 0], ["grid_spec", "AlgoGridEdit", null, 0],
	],
	"gamedev": [
		["mode", "GameModeOption", 0, 0], ["title", "GameTitleEdit", "Overlay", 1], ["keys", "GameKeysEdit", null, 0],
		["caption", "GameCaptionEdit", null, 0], ["show_grid", "GameGridCheck", true, 0], ["shapes_spec", "GameShapesEdit", null, 0],
		["chart_type", "GameChartTypeOption", 0, 0], ["unit", "GameUnitEdit", "FPS", 0], ["metrics_spec", "GameMetricsEdit", null, 0],
	],
}

var _selected_file_id : int = -1
var _selected_visual_clip_id : int = -1
var _active_shader_effect_id : String = ""
var _loaded_shader_source : String = "" # Editor text last loaded or applied; anything else is unsaved work.
var _watched_shader_path : String = ""
var _watched_shader_mtime : int = 0
var _watched_effect_id : String = "" # Shader the watched file feeds once it has been added to a clip.
var _last_tab : int = 0
var _shader_dialog : FileDialog = null
var _shader_dialog_action : String = ""
var _watch_timer : Timer = null

@onready var _status_label : Label = %StatusLabel
@onready var _update_btn : Button = %UpdateBtn
@onready var _theme_option : OptionButton = %ThemeOption
@onready var _duration_spin : SpinBox = %DurationSpin
@onready var _tabs : TabContainer = %Tabs


func _init() -> void:
	DevSuiteRuntime.ensure_initialized()


func _ready() -> void:
	_populate_options()
	_setup_shader_tab()
	%CodeBeforeEdit.text = DEFAULT_CODE_BEFORE
	%CodeAfterEdit.text = DEFAULT_CODE_AFTER
	%AddBtn.pressed.connect(_on_add_pressed)
	_update_btn.pressed.connect(_on_update_pressed)
	_tabs.tab_changed.connect(_on_tab_changed)
	for opt : OptionButton in [%CodeModeOption, %MathModeOption, %AlgoModeOption, %GameModeOption]:
		opt.item_selected.connect(func(_i : int) -> void: _refresh_mode_visibility())
	%MathMatCheck.toggled.connect(func(_v : bool) -> void: _refresh_mode_visibility())
	_refresh_mode_visibility()
	_on_tab_changed(_tabs.current_tab)
	_bind_runtime.call_deferred()


func _input(event : InputEvent) -> void:
	# GoZen's InputManager sends Ctrl+Z / Ctrl+Y to the timeline unless a LineEdit is focused,
	# so undo text edits in this panel's code boxes ourselves.
	var focused : Control = get_viewport().gui_get_focus_owner()
	if !(focused is TextEdit) || !is_ancestor_of(focused):
		return
	if event.is_action_pressed("ui_undo", false, true):
		(focused as TextEdit).undo()
	elif event.is_action_pressed("ui_redo", false, true):
		(focused as TextEdit).redo()
	else:
		return
	get_viewport().set_input_as_handled()


func build_current_config() -> Dictionary:
	var cat : String = TAB_CATEGORIES[clampi(_tabs.current_tab, 0, TAB_CATEGORIES.size() - 1)]
	var cfg : Dictionary = { "category": cat, "theme": _theme_option.selected }
	if cat == "math": cfg["show_grid"] = true
	for f : Array in FIELDS_BY_CAT[cat]:
		var val : Variant = _read_ctrl(get_node("%" + str(f[1])))
		if int(f[3]) == 1: val = str(val).strip_edges()
		elif int(f[3]) == 2: val = int(val)
		cfg[str(f[0])] = val
	return cfg


func load_config(cfg : Dictionary) -> void:
	if cfg.is_empty(): return
	_theme_option.select(clampi(int(cfg.get("theme", 0)), 0, _theme_option.item_count - 1))
	var cat : String = str(cfg.get("category", "code"))
	var tab_idx : int = TAB_CATEGORIES.find(cat)
	if tab_idx == -1:
		tab_idx = 0
		cat = "code"
	# Stay on the Shaders tab when a Dev clip is selected so a shader can be added to it.
	if _tabs.current_tab < TAB_CATEGORIES.size():
		_tabs.current_tab = tab_idx
	for f : Array in FIELDS_BY_CAT[cat]:
		var ctrl : Node = get_node("%" + str(f[1]))
		var fallback : Variant = _read_ctrl(ctrl) if f[2] == null else f[2]
		_write_ctrl(ctrl, cfg.get(str(f[0]), fallback))
	_refresh_mode_visibility()


func _read_ctrl(ctrl : Node) -> Variant:
	if ctrl is OptionButton: return (ctrl as OptionButton).selected
	if ctrl is SpinBox: return (ctrl as SpinBox).value
	if ctrl is CheckBox: return (ctrl as CheckBox).button_pressed
	if ctrl is LineEdit: return (ctrl as LineEdit).text
	if ctrl is TextEdit: return (ctrl as TextEdit).text
	return null


func _write_ctrl(ctrl : Node, val : Variant) -> void:
	if ctrl is OptionButton: (ctrl as OptionButton).select(clampi(int(val), 0, (ctrl as OptionButton).item_count - 1))
	elif ctrl is SpinBox: (ctrl as SpinBox).value = float(val)
	elif ctrl is CheckBox: (ctrl as CheckBox).button_pressed = bool(val)
	elif ctrl is LineEdit: (ctrl as LineEdit).text = str(val)
	elif ctrl is TextEdit: (ctrl as TextEdit).text = str(val)


func _populate_options() -> void:
	var table : Dictionary = {
		_theme_option: DevTheme.THEME_NAMES,
		%CodeModeOption: PackedStringArray(["Single Code Block (Recommended)", "Animated Before -> After Diff"]),
		%CodeLangOption: DevCodeRenderer.LANGUAGES,
		%CodeRevealOption: DevCodeRenderer.REVEAL_MODES,
		%MathModeOption: DevMathRenderer.MODES,
		%AlgoModeOption: DevAlgoRenderer.MODES,
		%AlgoLayoutOption: DevAlgoRenderer.GRAPH_LAYOUTS,
		%AlgoStructStyleOption: DevAlgoRenderer.STRUCT_STYLES,
		%AlgoGridSolverOption: DevAlgoRenderer.GRID_SOLVERS,
		%GameModeOption: DevGameRenderer.MODES,
		%GameChartTypeOption: DevGameRenderer.CHART_TYPES,
	}
	for opt : OptionButton in table.keys():
		for item : String in table[opt]: opt.add_item(item)


func _bind_runtime() -> void:
	if DevSuiteRuntime.instance == null:
		get_tree().create_timer(0.15).timeout.connect(_bind_runtime)
		return
	var rt : Node = DevSuiteRuntime.instance
	if !rt.selection_changed.is_connected(_on_selection_changed):
		rt.selection_changed.connect(_on_selection_changed)
	if !rt.visual_clip_selected.is_connected(_on_visual_clip_selected):
		rt.visual_clip_selected.connect(_on_visual_clip_selected)
	_theme_option.select(clampi(int(rt.call("get_setting", "default_theme", 0)), 0, _theme_option.item_count - 1))
	_duration_spin.value = float(rt.call("get_setting", "default_duration_sec", 5.0))
	_on_visual_clip_selected(int(rt.call("get_selected_visual_clip_id")))


func _refresh_mode_visibility() -> void:
	var is_diff : bool = %CodeModeOption.selected == 1
	%CodeAfterLabel.visible = is_diff
	%CodeAfterEdit.visible = is_diff
	%CodeCollapseCheck.visible = is_diff
	%CodeRevealOption.visible = !is_diff
	%CodeFocusEdit.visible = !is_diff
	%CodeBeforeLabel.text = "Before Code" if is_diff else "Code"
	%CodeHint.text = "Animates line removals (-) and additions (+) between Before and After." if is_diff else "Syntax-highlighted editor card. Tip: keyframe Focus Line in Effects to spotlight lines."

	var groups : Array = [
		[%MathModeOption.selected, %MathHint, [%MathExprBox, %MathVecBox, %MathFormulaBox], [
			"Plots up to 4 curves using Godot Expression (supports x, t, sin, cos, pow, sqrt, lerp, PI).",
			"Draws custom 2D vectors, optional A + B & dot product, and any custom 2x2 matrix transform.",
			"Clean equation card. Auto-formats ^2, sqrt, pi, theta, ->, <=, >=, != into crisp Unicode math.",
		]],
		[%AlgoModeOption.selected, %AlgoHint, [%AlgoGraphBox, %AlgoStructBox, %AlgoGridBox], [
			"Build any flowchart or state graph with 'From -> To : label' lines and optional active path.",
			"One step per line: [a, b, c] | hi=0,1 | swap=1,2 | ok=0 | ptr=0:i | Caption.",
			"Draw any grid: . empty, # wall, S start, G goal, ~ water, X highlight. Optional A*/BFS solver.",
		]],
		[%GameModeOption.selected, %GameHint, [%GameKeysBox, %GameCanvasBox, %GameBenchBox], [
			"Animated mechanical keycaps. Tip: set Background Opacity to 0 in Effects for transparent overlay.",
			"Custom animated shapes on 12x7 grid: rect/circle/arrow/line/label Name | coords [-> end] | color.",
			"Horizontal bar, vertical bar, or line chart from any 'Label : Value' rows.",
		]],
	]
	for g : Array in groups:
		var m : int = int(g[0])
		var boxes : Array = g[2] as Array
		for i : int in boxes.size(): (boxes[i] as Control).visible = (i == m)
		(g[1] as Label).text = str((g[3] as Array)[clampi(m, 0, 2)])
	%MatRow.visible = %MathModeOption.selected == 1 && %MathMatCheck.button_pressed


func _current_clip_title(cfg : Dictionary) -> String:
	var t : String = str(cfg.get("title", "")).strip_edges()
	return t if !t.is_empty() else "GoZen Dev (%s)" % str(cfg.get("category", "code")).capitalize()


func _on_add_pressed() -> void:
	if DevSuiteRuntime.instance == null: return
	var cfg : Dictionary = build_current_config()
	DevSuiteRuntime.instance.call("create_clip_on_timeline", _current_clip_title(cfg), cfg, _duration_spin.value)


func _on_update_pressed() -> void:
	if DevSuiteRuntime.instance == null || _selected_file_id == -1: return
	var cfg : Dictionary = build_current_config()
	if bool(DevSuiteRuntime.instance.call("update_file_config", _selected_file_id, _current_clip_title(cfg), cfg)):
		NotificationManager.info("Updated selected GoZen Dev clip.")


func _on_selection_changed(file_id : int, _clip_id : int) -> void:
	_selected_file_id = file_id
	_update_btn.disabled = file_id == -1
	if file_id == -1:
		_status_label.text = "New Clip"
		return
	var file : FileData = FileLogic.get_data(file_id)
	_status_label.text = "Editing: " + (file.nickname if file != null else "Dev Clip")
	if DevSuiteRuntime.instance != null:
		load_config(DevSuiteRuntime.instance.call("get_config", file_id) as Dictionary)


# --- Shaders Tab ---

func _on_tab_changed(tab_idx : int) -> void:
	var is_shader_tab : bool = tab_idx >= TAB_CATEGORIES.size()
	var left_shader_tab : bool = _last_tab >= TAB_CATEGORIES.size() && !is_shader_tab
	_last_tab = tab_idx
	%TopBar.visible = !is_shader_tab
	%GlobalRow.visible = !is_shader_tab
	# A Dev clip selected on the Shaders tab only had its settings loaded, so open its own category
	# when leaving, instead of showing (and updating it with) another category's old fields.
	if left_shader_tab && _selected_file_id != -1 && DevSuiteRuntime.instance != null:
		load_config(DevSuiteRuntime.instance.call("get_config", _selected_file_id) as Dictionary)


func _setup_shader_tab() -> void:
	%ShaderPresetOption.clear()
	for spec : Array in DevShaderCompiler.PRESETS:
		%ShaderPresetOption.add_item(str(spec[0]))
	%ShaderPresetOption.item_selected.connect(_on_shader_preset_selected)
	%ShaderImportBtn.pressed.connect(func() -> void: _open_shader_dialog("import"))
	%ShaderApplyBtn.pressed.connect(func() -> void: _apply_shader(false))
	%ShaderAddNewBtn.pressed.connect(func() -> void: _apply_shader(true))
	%ShaderBodyScroll.resized.connect(_update_shader_code_height)
	if !EffectsHandler.effects_updated.is_connected(_refresh_clip_shaders_list):
		EffectsHandler.effects_updated.connect(_refresh_clip_shaders_list)
	if !Project.project_ready.is_connected(_on_project_ready):
		Project.project_ready.connect(_on_project_ready)

	var exp_popup : PopupMenu = %ShaderExportBtn.get_popup()
	exp_popup.clear()
	exp_popup.add_item("Export Shader Source (.gdshader / .glsl)...", 0)
	exp_popup.add_item("Export GoZen Effect Module (.gzmodule)...", 1)
	exp_popup.id_pressed.connect(func(id : int) -> void:
		_open_shader_dialog("export_source" if id == 0 else "export_gzmodule"))

	var hl := CodeHighlighter.new()
	hl.number_color = Color("#b5cea8")
	hl.symbol_color = Color("#d4d4d4")
	hl.function_color = Color("#dcdcaa")
	hl.member_variable_color = Color("#9cdcfe")
	hl.add_color_region("//", "", Color("#6a9955"), true)
	hl.add_color_region("/*", "*/", Color("#6a9955"))
	for kw : String in ["shader_type", "render_mode", "uniform", "const", "void", "return", "if", "else", "for", "while", "break", "continue", "in", "out", "inout", "layout", "true", "false"]:
		hl.add_keyword_color(kw, Color("#c586c0"))
	for ty : String in ["float", "int", "uint", "bool", "vec2", "vec3", "vec4", "ivec2", "ivec3", "ivec4", "mat2", "mat3", "mat4", "sampler2D", "image2D", "hint_range", "source_color"]:
		hl.add_keyword_color(ty, Color("#4ec9b0"))
	for bi : String in ["UV", "COLOR", "TEXTURE", "TEXTURE_PIXEL_SIZE", "FRAGCOORD", "TIME", "PI", "TAU", "E", "source_image", "output_image", "params", "gl_GlobalInvocationID"]:
		hl.add_keyword_color(bi, Color("#9cdcfe"))
	%ShaderCodeEdit.syntax_highlighter = hl

	_watch_timer = Timer.new()
	_watch_timer.wait_time = 0.5
	_watch_timer.autostart = true
	_watch_timer.timeout.connect(_poll_watched_shader)
	add_child(_watch_timer)

	_on_shader_preset_selected(0)
	_update_shader_code_height.call_deferred()


func _update_shader_code_height() -> void:
	var h : float = maxf(220.0, %ShaderBodyScroll.size.y - 4.0)
	if !is_equal_approx(%ShaderCodeEdit.custom_minimum_size.y, h):
		%ShaderCodeEdit.custom_minimum_size.y = h


func _on_shader_preset_selected(idx : int) -> void:
	if idx < 0 || idx >= DevShaderCompiler.PRESETS.size():
		return
	var spec : Array = DevShaderCompiler.PRESETS[idx]
	var preset_label : String = str(spec[0])
	var paren : int = preset_label.find(" (")
	%ShaderNameEdit.text = preset_label.substr(0, paren) if paren != -1 else preset_label
	%ShaderCodeEdit.text = str(spec[2])
	_loaded_shader_source = %ShaderCodeEdit.text
	%ShaderPassesSpin.value = 1
	_active_shader_effect_id = ""
	_clear_watched_shader()
	_refresh_clip_shaders_list()
	%ShaderStatusLabel.text = "Loaded preset '%s'. Click + Add to Clip to attach to selected clip." % %ShaderNameEdit.text


func _on_visual_clip_selected(clip_id : int) -> void:
	_selected_visual_clip_id = clip_id
	if clip_id == -1 || !ClipLogic.has(clip_id):
		# Keep the active shader, so reselecting its clip still recompiles it.
		%ShaderTargetLabel.text = "Select a visual clip on the timeline to apply a shader."
		_refresh_clip_shaders_list()
		return
	var clip : ClipData = ClipLogic.clips[clip_id]
	var file : FileData = FileLogic.get_data(clip.file)
	%ShaderTargetLabel.text = "Target clip: %s" % (file.nickname if file != null else ("Clip #%d" % clip_id))
	var shaders : Array[Dictionary] = DevSuiteRuntime.instance.call("get_clip_dev_shaders", clip_id) as Array[Dictionary] if DevSuiteRuntime.instance != null else []
	var active_rec : Dictionary = {}
	for rec : Dictionary in shaders:
		if str(rec.get("effect_id", "")) == _active_shader_effect_id:
			active_rec = rec
	if %ShaderCodeEdit.text != _loaded_shader_source:
		# Keep unsaved code in the editor. It recompiles the active shader if this clip has it,
		# otherwise it is added to this clip as a new shader.
		if active_rec.is_empty():
			_active_shader_effect_id = ""
		%ShaderStatusLabel.text = "Kept your unsaved shader code." + ("" if !active_rec.is_empty() else " Click + Add to Clip to attach it to this clip.")
	elif !shaders.is_empty():
		_load_shader_record(active_rec if !active_rec.is_empty() else shaders[0])
	else:
		_active_shader_effect_id = ""
	_refresh_clip_shaders_list()


func _load_shader_record(rec : Dictionary) -> void:
	# A watched file that is not on a clip yet belongs to the editor's new code, not to this shader.
	if _watched_effect_id.is_empty():
		_clear_watched_shader()
	_active_shader_effect_id = str(rec.get("effect_id", ""))
	%ShaderNameEdit.text = str(rec.get("name", "Custom Shader"))
	%ShaderCodeEdit.text = str(rec.get("source", ""))
	_loaded_shader_source = %ShaderCodeEdit.text
	%ShaderPassesSpin.value = int(rec.get("passes", 1))
	%ShaderStatusLabel.text = "Editing shader '%s' (#%d in clip draw order)." % [%ShaderNameEdit.text, int(rec.get("effect_index", 0)) + 1]


func _refresh_clip_shaders_list() -> void:
	for child : Node in %ClipShadersBox.get_children():
		%ClipShadersBox.remove_child(child)
		child.queue_free()
	var shaders : Array[Dictionary] = []
	if DevSuiteRuntime.instance != null && _selected_visual_clip_id != -1 && ClipLogic.has(_selected_visual_clip_id):
		shaders = DevSuiteRuntime.instance.call("get_clip_dev_shaders", _selected_visual_clip_id) as Array[Dictionary]

	# Clear active id if that shader was removed from the clip (e.g. via Effects panel or Undo).
	if !_active_shader_effect_id.is_empty() && _selected_visual_clip_id != -1:
		var still_on_clip : bool = shaders.any(func(r : Dictionary) -> bool: return str(r.get("effect_id", "")) == _active_shader_effect_id)
		if !still_on_clip:
			_active_shader_effect_id = ""

	%ClipShadersBox.visible = !shaders.is_empty()
	if !shaders.is_empty():
		var hdr := Label.new()
		hdr.theme_type_variation = &"info_label"
		hdr.text = "Shaders on Clip (top = front, drag to reorder):"
		%ClipShadersBox.add_child(hdr)

	# Display top-to-bottom as front-to-back (highest effect_index on top, index 0 at bottom).
	for ri : int in range(shaders.size() - 1, -1, -1):
		var rec : Dictionary = shaders[ri]
		var eid : String = str(rec["effect_id"])
		var idx : int = int(rec["effect_index"])
		var is_active : bool = eid == _active_shader_effect_id
		var use_orig : bool = bool(rec.get("use_original", false))
		var bypassed : bool = bool(rec.get("bypassed", false))

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 3)

		var sel_btn := Button.new()
		sel_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sel_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		sel_btn.clip_text = true
		sel_btn.toggle_mode = true
		sel_btn.button_pressed = is_active
		var suffix : String = " (skipped)" if bypassed else ""
		sel_btn.text = "::  %s%s" % [str(rec["name"]), suffix]
		sel_btn.tooltip_text = "Click to edit '%s' or drag up/down to reorder" % str(rec["name"])
		if bypassed:
			sel_btn.modulate = Color(1.0, 1.0, 1.0, 0.55)
		sel_btn.pressed.connect(func() -> void:
			_load_shader_record(rec)
			_refresh_clip_shaders_list())
		row.add_child(sel_btn)

		var orig_btn := Button.new()
		orig_btn.toggle_mode = true
		orig_btn.button_pressed = use_orig
		orig_btn.text = "Orig"
		orig_btn.tooltip_text = "Use original clip as source (bypass shaders below this one)"
		orig_btn.toggled.connect(func(pressed : bool) -> void: _toggle_shader_original(eid, pressed))
		row.add_child(orig_btn)

		var rm_btn := Button.new()
		rm_btn.text = "x"
		rm_btn.tooltip_text = "Remove '%s' from clip" % str(rec["name"])
		rm_btn.pressed.connect(func() -> void: _remove_shader(eid))
		row.add_child(rm_btn)

		var drag_cb : Callable = func(_pos : Vector2) -> Variant:
			var preview := Label.new()
			preview.text = "  %s  " % str(rec["name"])
			sel_btn.set_drag_preview(preview)
			return { "type": "dev_shader_row", "effect_id": eid, "effect_index": idx }
		var can_drop_cb : Callable = func(_pos : Vector2, data : Variant) -> bool:
			return data is Dictionary && str(data.get("type", "")) == "dev_shader_row" && str(data.get("effect_id", "")) != eid
		var drop_cb : Callable = func(_pos : Vector2, data : Variant) -> void:
			if data is Dictionary:
				_move_shader_to(str(data["effect_id"]), idx)
		row.set_drag_forwarding(drag_cb, can_drop_cb, drop_cb)
		sel_btn.set_drag_forwarding(drag_cb, can_drop_cb, drop_cb)

		%ClipShadersBox.add_child(row)

	var editing_attached : bool = !_active_shader_effect_id.is_empty()
	%ShaderApplyBtn.text = "Recompile" if editing_attached else "+ Add to Clip"
	%ShaderAddNewBtn.visible = editing_attached


func _on_shader_apply_pressed() -> void:
	_apply_shader(false)


func _apply_shader(force_new : bool) -> void:
	if DevSuiteRuntime.instance == null:
		return
	var has_clip : bool = _selected_visual_clip_id != -1 && ClipLogic.has(_selected_visual_clip_id)
	if !has_clip && (force_new || _active_shader_effect_id.is_empty()):
		%ShaderStatusLabel.text = "Select a visual clip on the timeline first."
		return
	var name_txt : String = %ShaderNameEdit.text.strip_edges()
	var target_eid : String = "" if force_new else _active_shader_effect_id
	var res : Dictionary = DevSuiteRuntime.instance.call(
		"apply_shader_to_clip",
		_selected_visual_clip_id,
		name_txt,
		%ShaderCodeEdit.text,
		"",
		int(%ShaderPassesSpin.value),
		target_eid
	) as Dictionary
	if !bool(res.get("ok", false)):
		%ShaderStatusLabel.text = "Compile error: " + str(res.get("error", "Unknown error"))
		return
	_active_shader_effect_id = str(res.get("effect_id", ""))
	_loaded_shader_source = %ShaderCodeEdit.text
	if !_watched_shader_path.is_empty() && _watched_effect_id.is_empty():
		_watched_effect_id = _active_shader_effect_id
	_refresh_clip_shaders_list()
	var pcount : int = int(res.get("param_count", 0))
	var fmt : String = str(res.get("format", "gdshader"))
	if bool(res.get("attached", false)):
		%ShaderStatusLabel.text = "Applied '%s' [%s] (%d uniform%s in Effects panel)." % [name_txt, fmt, pcount, "" if pcount == 1 else "s"]
	else:
		%ShaderStatusLabel.text = "Recompiled '%s' [%s] (%d uniforms) on every clip that uses it." % [name_txt, fmt, pcount]


func _move_shader_to(effect_id : String, target_index : int) -> void:
	if DevSuiteRuntime.instance == null || _selected_visual_clip_id == -1:
		return
	if bool(DevSuiteRuntime.instance.call("move_shader_to_index", _selected_visual_clip_id, effect_id, target_index)):
		_refresh_clip_shaders_list()


func _toggle_shader_original(effect_id : String, use_orig : bool) -> void:
	if DevSuiteRuntime.instance == null || _selected_visual_clip_id == -1:
		return
	DevSuiteRuntime.instance.call("set_shader_use_original", _selected_visual_clip_id, effect_id, use_orig)
	_refresh_clip_shaders_list()


func _remove_shader(effect_id : String) -> void:
	if DevSuiteRuntime.instance == null || _selected_visual_clip_id == -1 || effect_id.is_empty():
		return
	if bool(DevSuiteRuntime.instance.call("remove_shader_from_clip", _selected_visual_clip_id, effect_id)):
		if _active_shader_effect_id == effect_id:
			_active_shader_effect_id = ""
		_refresh_clip_shaders_list()
		%ShaderStatusLabel.text = "Removed shader from selected clip."


func _open_shader_dialog(action : String) -> void:
	if _shader_dialog == null:
		_shader_dialog = FileDialog.new()
		_shader_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_shader_dialog.use_native_dialog = true
		_shader_dialog.file_selected.connect(_on_shader_dialog_selected)
		add_child(_shader_dialog)
	_shader_dialog_action = action
	var fmt : String = DevShaderCompiler.detect_format(%ShaderCodeEdit.text)
	var mod_id : String = DevShaderStore.get_module_id(%ShaderNameEdit.text)
	var specs : Dictionary = {
		"import": [FileDialog.FILE_MODE_OPEN_FILE, "Import Shader (.gdshader / .glsl / .gzmodule)", "*.gdshader,*.glsl,*.gzmodule ; Shaders & Modules", ""],
		"export_source": [FileDialog.FILE_MODE_SAVE_FILE, "Export Shader Source", "*.gdshader,*.glsl ; Shader Source", mod_id + ("." + fmt)],
		"export_gzmodule": [FileDialog.FILE_MODE_SAVE_FILE, "Export GoZen Effect Module (.gzmodule)", "*.gzmodule ; GoZen Module (.gzmodule)", mod_id + ".gzmodule"],
	}
	var cfg : Array = specs[action]
	_shader_dialog.file_mode = cfg[0]
	_shader_dialog.title = str(cfg[1])
	_shader_dialog.filters = PackedStringArray([str(cfg[2])])
	_shader_dialog.current_file = str(cfg[3])
	_shader_dialog.popup_centered_ratio(0.6)


func _on_shader_dialog_selected(path : String) -> void:
	if _shader_dialog_action == "import":
		import_shader_file(path)
		return
	var fmt : String = DevShaderCompiler.detect_format(%ShaderCodeEdit.text)
	if _shader_dialog_action == "export_source":
		var res : Dictionary = DevShaderStore.export_source(%ShaderCodeEdit.text, fmt, path)
		%ShaderStatusLabel.text = ("Exported %s" % str(res["path"]).get_file()) if bool(res.get("ok", false)) else str(res.get("error", "Export failed."))
		return
	var fps : float = maxf(1.0, Project.get_framerate()) if Project.is_loaded else 30.0
	var compiled : Dictionary = DevShaderCompiler.compile_to_shader_file(%ShaderCodeEdit.text, fmt, fps)
	if !bool(compiled.get("ok", false)):
		%ShaderStatusLabel.text = "Cannot export module (compile error): " + str(compiled.get("error", "Unknown error"))
		return
	var exp : Dictionary = DevShaderStore.export_gzmodule(
		%ShaderNameEdit.text, "", "",
		%ShaderCodeEdit.text, str(compiled["format"]), int(%ShaderPassesSpin.value),
		compiled.get("shader_file") as RDShaderFile,
		compiled["params"] as Array[Dictionary],
		path
	)
	%ShaderStatusLabel.text = ("Exported module %s (install via Preferences > Modules)." % str(exp["path"]).get_file()) if bool(exp.get("ok", false)) else str(exp.get("error", "Export failed."))


func import_shader_file(path : String) -> bool:
	var res : Dictionary = DevShaderStore.import_file(path)
	if !bool(res.get("ok", false)):
		%ShaderStatusLabel.text = str(res.get("error", "Import failed."))
		return false
	%ShaderNameEdit.text = str(res.get("name", "Custom Shader"))
	%ShaderCodeEdit.text = str(res.get("source", ""))
	%ShaderPassesSpin.value = int(res.get("passes", 1))
	_active_shader_effect_id = ""
	if path.to_lower().ends_with(".gdshader") || path.to_lower().ends_with(".glsl"):
		_watched_shader_path = path
		_watched_effect_id = ""
		_watched_shader_mtime = FileAccess.get_modified_time(path)
		%ShaderWatchCheck.disabled = false
	else:
		_clear_watched_shader()
	_refresh_clip_shaders_list()
	%ShaderStatusLabel.text = "Imported '%s' [%s]. Click + Add to Clip to attach." % [%ShaderNameEdit.text, str(res.get("format", "gdshader"))]
	return true


func _on_project_ready() -> void:
	_active_shader_effect_id = ""
	_clear_watched_shader()


func _clear_watched_shader() -> void:
	_watched_shader_path = ""
	_watched_effect_id = ""
	_watched_shader_mtime = 0
	%ShaderWatchCheck.button_pressed = false
	%ShaderWatchCheck.disabled = true


func _poll_watched_shader() -> void:
	if !%ShaderWatchCheck.button_pressed || _watched_shader_path.is_empty() || !FileAccess.file_exists(_watched_shader_path):
		return
	var mtime : int = FileAccess.get_modified_time(_watched_shader_path)
	if mtime == _watched_shader_mtime || DevSuiteRuntime.instance == null:
		return
	var res : Dictionary = DevShaderStore.import_file(_watched_shader_path)
	if !bool(res.get("ok", false)):
		return
	var source : String = str(res.get("source", ""))
	if !_watched_effect_id.is_empty():
		# Already on a clip: recompile that shader directly, whatever is selected now.
		var rec : Dictionary = DevSuiteRuntime.instance.call("get_shader_record", _watched_effect_id) as Dictionary
		if rec.is_empty():
			_clear_watched_shader()
			return
		var out : Dictionary = DevSuiteRuntime.instance.call("apply_shader_to_clip", -1, str(rec.get("name", %ShaderNameEdit.text)), source, "", int(rec.get("passes", 1)), _watched_effect_id) as Dictionary
		var applied : bool = bool(out.get("ok", false))
		if applied && _active_shader_effect_id == _watched_effect_id:
			%ShaderCodeEdit.text = source
			_loaded_shader_source = source
		%ShaderStatusLabel.text = ("Reloaded '%s' from %s." % [str(rec.get("name", "")), _watched_shader_path.get_file()]) if applied else ("Compile error: " + str(out.get("error", "Unknown error")))
	elif _active_shader_effect_id.is_empty() && _selected_visual_clip_id != -1:
		# First change since import: add it to the selected clip like + Add to Clip.
		%ShaderCodeEdit.text = source
		_apply_shader(false)
	else:
		# No clip to add it to yet: leave the change unseen so it is applied once a clip is selected.
		return
	_watched_shader_mtime = mtime
