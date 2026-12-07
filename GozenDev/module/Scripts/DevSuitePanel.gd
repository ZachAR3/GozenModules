extends PanelContainer


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")
const DevSuiteRuntime = preload("res://modules/gozen_dev/Scripts/DevSuiteRuntime.gd")
const DevCodeRenderer = preload("res://modules/gozen_dev/Scripts/DevCodeRenderer.gd")
const DevMathRenderer = preload("res://modules/gozen_dev/Scripts/DevMathRenderer.gd")
const DevAlgoRenderer = preload("res://modules/gozen_dev/Scripts/DevAlgoRenderer.gd")
const DevGameRenderer = preload("res://modules/gozen_dev/Scripts/DevGameRenderer.gd")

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

@onready var _status_label : Label = %StatusLabel
@onready var _update_btn : Button = %UpdateBtn
@onready var _theme_option : OptionButton = %ThemeOption
@onready var _duration_spin : SpinBox = %DurationSpin
@onready var _tabs : TabContainer = %Tabs


func _init() -> void:
	DevSuiteRuntime.ensure_initialized()


func _ready() -> void:
	DevSuiteRuntime.ensure_initialized()
	_populate_options()
	%CodeBeforeEdit.text = DEFAULT_CODE_BEFORE
	%CodeAfterEdit.text = DEFAULT_CODE_AFTER
	%AddBtn.pressed.connect(_on_add_pressed)
	_update_btn.pressed.connect(_on_update_pressed)
	for opt : OptionButton in [%CodeModeOption, %MathModeOption, %AlgoModeOption, %GameModeOption]:
		opt.item_selected.connect(func(_i : int) -> void: _refresh_mode_visibility())
	%MathMatCheck.toggled.connect(func(_v : bool) -> void: _refresh_mode_visibility())
	_refresh_mode_visibility()
	_bind_runtime.call_deferred()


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
	_theme_option.select(clampi(int(rt.call("get_setting", "default_theme", 0)), 0, _theme_option.item_count - 1))
	_duration_spin.value = float(rt.call("get_setting", "default_duration_sec", 5.0))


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
