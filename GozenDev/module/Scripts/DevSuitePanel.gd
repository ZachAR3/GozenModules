extends PanelContainer


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")
const DevSuiteRuntime = preload("res://modules/gozen_dev/Scripts/DevSuiteRuntime.gd")
const DevCodeRenderer = preload("res://modules/gozen_dev/Scripts/DevCodeRenderer.gd")
const DevMathRenderer = preload("res://modules/gozen_dev/Scripts/DevMathRenderer.gd")
const DevAlgoRenderer = preload("res://modules/gozen_dev/Scripts/DevAlgoRenderer.gd")
const DevGameRenderer = preload("res://modules/gozen_dev/Scripts/DevGameRenderer.gd")


# Constants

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


# Internal variables

var _selected_file_id : int = -1

@onready var _status_label : Label = %StatusLabel
@onready var _update_btn : Button = %UpdateBtn
@onready var _add_btn : Button = %AddBtn
@onready var _theme_option : OptionButton = %ThemeOption
@onready var _duration_spin : SpinBox = %DurationSpin
@onready var _tabs : TabContainer = %Tabs

# Code & Diff controls
@onready var _code_mode : OptionButton = %CodeModeOption
@onready var _code_lang : OptionButton = %CodeLangOption
@onready var _code_hint : Label = %CodeHint
@onready var _code_title : LineEdit = %CodeTitleEdit
@onready var _code_font : SpinBox = %CodeFontSpin
@onready var _code_reveal : OptionButton = %CodeRevealOption
@onready var _code_focus : LineEdit = %CodeFocusEdit
@onready var _code_nums : CheckBox = %CodeNumsCheck
@onready var _code_collapse : CheckBox = %CodeCollapseCheck
@onready var _code_before_lbl : Label = %CodeBeforeLabel
@onready var _code_before : CodeEdit = %CodeBeforeEdit
@onready var _code_after_lbl : Label = %CodeAfterLabel
@onready var _code_after : CodeEdit = %CodeAfterEdit

# Math controls
@onready var _math_mode : OptionButton = %MathModeOption
@onready var _math_hint : Label = %MathHint
@onready var _math_title : LineEdit = %MathTitleEdit
@onready var _math_expr_box : VBoxContainer = %MathExprBox
@onready var _math_expr : TextEdit = %MathExprEdit
@onready var _math_xmin : SpinBox = %MathXMin
@onready var _math_xmax : SpinBox = %MathXMax
@onready var _math_ymin : SpinBox = %MathYMin
@onready var _math_ymax : SpinBox = %MathYMax
@onready var _math_vec_box : VBoxContainer = %MathVecBox
@onready var _math_vec : TextEdit = %MathVecEdit
@onready var _math_sum_check : CheckBox = %MathSumCheck
@onready var _math_mat_check : CheckBox = %MathMatCheck
@onready var _math_mat_row : HBoxContainer = %MatRow
@onready var _math_mat_a : SpinBox = %MathMatA
@onready var _math_mat_b : SpinBox = %MathMatB
@onready var _math_mat_c : SpinBox = %MathMatC
@onready var _math_mat_d : SpinBox = %MathMatD
@onready var _math_formula_box : VBoxContainer = %MathFormulaBox
@onready var _math_subtitle : LineEdit = %MathSubtitleEdit
@onready var _math_formula : TextEdit = %MathFormulaEdit

# Diagrams & Memory controls
@onready var _algo_mode : OptionButton = %AlgoModeOption
@onready var _algo_hint : Label = %AlgoHint
@onready var _algo_title : LineEdit = %AlgoTitleEdit
@onready var _algo_graph_box : VBoxContainer = %AlgoGraphBox
@onready var _algo_layout : OptionButton = %AlgoLayoutOption
@onready var _algo_active_path : LineEdit = %AlgoActivePathEdit
@onready var _algo_graph : TextEdit = %AlgoGraphEdit
@onready var _algo_struct_box : VBoxContainer = %AlgoStructBox
@onready var _algo_struct_style : OptionButton = %AlgoStructStyleOption
@onready var _algo_struct : TextEdit = %AlgoStructEdit
@onready var _algo_grid_box : VBoxContainer = %AlgoGridBox
@onready var _algo_grid_solver : OptionButton = %AlgoGridSolverOption
@onready var _algo_grid : CodeEdit = %AlgoGridEdit

# Overlays & Charts controls
@onready var _game_mode : OptionButton = %GameModeOption
@onready var _game_hint : Label = %GameHint
@onready var _game_title : LineEdit = %GameTitleEdit
@onready var _game_keys_box : VBoxContainer = %GameKeysBox
@onready var _game_keys : LineEdit = %GameKeysEdit
@onready var _game_caption : LineEdit = %GameCaptionEdit
@onready var _game_canvas_box : VBoxContainer = %GameCanvasBox
@onready var _game_grid_check : CheckBox = %GameGridCheck
@onready var _game_shapes : CodeEdit = %GameShapesEdit
@onready var _game_bench_box : VBoxContainer = %GameBenchBox
@onready var _game_chart_type : OptionButton = %GameChartTypeOption
@onready var _game_unit : LineEdit = %GameUnitEdit
@onready var _game_metrics : TextEdit = %GameMetricsEdit


# Godot functions

func _init() -> void:
	DevSuiteRuntime.ensure_initialized()


func _ready() -> void:
	DevSuiteRuntime.ensure_initialized()
	_populate_options()
	_code_before.text = DEFAULT_CODE_BEFORE
	_code_after.text = DEFAULT_CODE_AFTER
	_connect_signals()
	_refresh_mode_visibility()
	call_deferred("_bind_runtime")


# Public API

func build_current_config() -> Dictionary:
	var theme_idx : int = _theme_option.selected
	match _tabs.current_tab:
		1:
			return {
				"category": "math",
				"theme": theme_idx,
				"mode": _math_mode.selected,
				"title": _math_title.text.strip_edges(),
				"expressions": _math_expr.text,
				"x_min": _math_xmin.value,
				"x_max": _math_xmax.value,
				"y_min": _math_ymin.value,
				"y_max": _math_ymax.value,
				"show_grid": true,
				"vectors_spec": _math_vec.text,
				"show_sum": _math_sum_check.button_pressed,
				"show_matrix": _math_mat_check.button_pressed,
				"mat_a": _math_mat_a.value,
				"mat_b": _math_mat_b.value,
				"mat_c": _math_mat_c.value,
				"mat_d": _math_mat_d.value,
				"subtitle": _math_subtitle.text,
				"formula": _math_formula.text,
			}
		2:
			return {
				"category": "algo",
				"theme": theme_idx,
				"mode": _algo_mode.selected,
				"title": _algo_title.text.strip_edges(),
				"graph_layout": _algo_layout.selected,
				"active_path": _algo_active_path.text.strip_edges(),
				"graph_spec": _algo_graph.text,
				"struct_style": _algo_struct_style.selected,
				"struct_spec": _algo_struct.text,
				"grid_solver": _algo_grid_solver.selected,
				"grid_spec": _algo_grid.text,
			}
		3:
			return {
				"category": "gamedev",
				"theme": theme_idx,
				"mode": _game_mode.selected,
				"title": _game_title.text.strip_edges(),
				"keys": _game_keys.text,
				"caption": _game_caption.text,
				"show_grid": _game_grid_check.button_pressed,
				"shapes_spec": _game_shapes.text,
				"chart_type": _game_chart_type.selected,
				"unit": _game_unit.text,
				"metrics_spec": _game_metrics.text,
			}
		_:
			return {
				"category": "code",
				"theme": theme_idx,
				"mode": _code_mode.selected,
				"language": _code_lang.selected,
				"title": _code_title.text.strip_edges(),
				"font_size": int(_code_font.value),
				"reveal_mode": _code_reveal.selected,
				"focus_lines": _code_focus.text.strip_edges(),
				"show_line_numbers": _code_nums.button_pressed,
				"collapse_removed": _code_collapse.button_pressed,
				"code": _code_before.text,
				"code_after": _code_after.text,
			}


func load_config(cfg : Dictionary) -> void:
	if cfg.is_empty():
		return
	_theme_option.select(clampi(int(cfg.get("theme", 0)), 0, _theme_option.item_count - 1))
	var cat : String = str(cfg.get("category", "code"))
	match cat:
		"math":
			_tabs.current_tab = 1
			_math_mode.select(clampi(int(cfg.get("mode", 0)), 0, _math_mode.item_count - 1))
			_math_title.text = str(cfg.get("title", "Math Visualizer"))
			_math_expr.text = str(cfg.get("expressions", _math_expr.text))
			_math_xmin.value = float(cfg.get("x_min", -6.0))
			_math_xmax.value = float(cfg.get("x_max", 6.0))
			_math_ymin.value = float(cfg.get("y_min", -3.5))
			_math_ymax.value = float(cfg.get("y_max", 3.5))
			_math_vec.text = str(cfg.get("vectors_spec", _math_vec.text))
			_math_sum_check.button_pressed = bool(cfg.get("show_sum", true))
			_math_mat_check.button_pressed = bool(cfg.get("show_matrix", false))
			_math_mat_a.value = float(cfg.get("mat_a", 1.2))
			_math_mat_b.value = float(cfg.get("mat_b", 0.5))
			_math_mat_c.value = float(cfg.get("mat_c", -0.3))
			_math_mat_d.value = float(cfg.get("mat_d", 1.1))
			_math_subtitle.text = str(cfg.get("subtitle", ""))
			_math_formula.text = str(cfg.get("formula", _math_formula.text))
		"algo":
			_tabs.current_tab = 2
			_algo_mode.select(clampi(int(cfg.get("mode", 0)), 0, _algo_mode.item_count - 1))
			_algo_title.text = str(cfg.get("title", "Diagram"))
			_algo_layout.select(clampi(int(cfg.get("graph_layout", 0)), 0, _algo_layout.item_count - 1))
			_algo_active_path.text = str(cfg.get("active_path", ""))
			_algo_graph.text = str(cfg.get("graph_spec", _algo_graph.text))
			_algo_struct_style.select(clampi(int(cfg.get("struct_style", 0)), 0, _algo_struct_style.item_count - 1))
			_algo_struct.text = str(cfg.get("struct_spec", _algo_struct.text))
			_algo_grid_solver.select(clampi(int(cfg.get("grid_solver", 0)), 0, _algo_grid_solver.item_count - 1))
			_algo_grid.text = str(cfg.get("grid_spec", _algo_grid.text))
		"gamedev":
			_tabs.current_tab = 3
			_game_mode.select(clampi(int(cfg.get("mode", 0)), 0, _game_mode.item_count - 1))
			_game_title.text = str(cfg.get("title", "Overlay"))
			_game_keys.text = str(cfg.get("keys", _game_keys.text))
			_game_caption.text = str(cfg.get("caption", _game_caption.text))
			_game_grid_check.button_pressed = bool(cfg.get("show_grid", true))
			_game_shapes.text = str(cfg.get("shapes_spec", _game_shapes.text))
			_game_chart_type.select(clampi(int(cfg.get("chart_type", 0)), 0, _game_chart_type.item_count - 1))
			_game_unit.text = str(cfg.get("unit", "FPS"))
			_game_metrics.text = str(cfg.get("metrics_spec", _game_metrics.text))
		_:
			_tabs.current_tab = 0
			_code_mode.select(clampi(int(cfg.get("mode", 0)), 0, _code_mode.item_count - 1))
			_code_lang.select(clampi(int(cfg.get("language", 0)), 0, _code_lang.item_count - 1))
			_code_title.text = str(cfg.get("title", "code.gd"))
			_code_font.value = float(cfg.get("font_size", 28))
			_code_reveal.select(clampi(int(cfg.get("reveal_mode", 0)), 0, _code_reveal.item_count - 1))
			_code_focus.text = str(cfg.get("focus_lines", ""))
			_code_nums.button_pressed = bool(cfg.get("show_line_numbers", true))
			_code_collapse.button_pressed = bool(cfg.get("collapse_removed", false))
			_code_before.text = str(cfg.get("code", ""))
			_code_after.text = str(cfg.get("code_after", ""))
	_refresh_mode_visibility()


# Internal functions

func _populate_options() -> void:
	for t : String in DevTheme.THEME_NAMES:
		_theme_option.add_item(t)

	_code_mode.add_item("Single Code Block (Recommended)")
	_code_mode.add_item("Animated Before -> After Diff")
	for lang : String in DevCodeRenderer.LANGUAGES:
		_code_lang.add_item(lang)
	for rev : String in DevCodeRenderer.REVEAL_MODES:
		_code_reveal.add_item(rev)

	for m : String in DevMathRenderer.MODES:
		_math_mode.add_item(m)

	for m : String in DevAlgoRenderer.MODES:
		_algo_mode.add_item(m)
	for l : String in DevAlgoRenderer.GRAPH_LAYOUTS:
		_algo_layout.add_item(l)
	for s : String in DevAlgoRenderer.STRUCT_STYLES:
		_algo_struct_style.add_item(s)
	for g : String in DevAlgoRenderer.GRID_SOLVERS:
		_algo_grid_solver.add_item(g)

	for m : String in DevGameRenderer.MODES:
		_game_mode.add_item(m)
	for c : String in DevGameRenderer.CHART_TYPES:
		_game_chart_type.add_item(c)


func _connect_signals() -> void:
	_add_btn.pressed.connect(_on_add_pressed)
	_update_btn.pressed.connect(_on_update_pressed)
	_code_mode.item_selected.connect(func(_i : int) -> void: _refresh_mode_visibility())
	_math_mode.item_selected.connect(func(_i : int) -> void: _refresh_mode_visibility())
	_math_mat_check.toggled.connect(func(_v : bool) -> void: _refresh_mode_visibility())
	_algo_mode.item_selected.connect(func(_i : int) -> void: _refresh_mode_visibility())
	_game_mode.item_selected.connect(func(_i : int) -> void: _refresh_mode_visibility())


func _bind_runtime() -> void:
	if DevSuiteRuntime.instance == null:
		get_tree().create_timer(0.15).timeout.connect(_bind_runtime)
		return
	var rt : Node = DevSuiteRuntime.instance
	if !rt.selection_changed.is_connected(_on_selection_changed):
		rt.selection_changed.connect(_on_selection_changed)
	var def_theme : int = int(rt.call("get_setting", "default_theme", 0))
	_theme_option.select(clampi(def_theme, 0, _theme_option.item_count - 1))
	_duration_spin.value = float(rt.call("get_setting", "default_duration_sec", 5.0))


func _refresh_mode_visibility() -> void:
	# Code tab
	var is_diff : bool = _code_mode.selected == 1
	_code_after_lbl.visible = is_diff
	_code_after.visible = is_diff
	_code_collapse.visible = is_diff
	_code_reveal.visible = !is_diff
	_code_focus.visible = !is_diff
	_code_before_lbl.text = "Before Code" if is_diff else "Code"
	_code_hint.text = "Animates line removals (-) and additions (+) between Before and After." if is_diff else "Syntax-highlighted editor card. Tip: keyframe Focus Line in Effects to spotlight lines."

	# Math tab
	var mm : int = _math_mode.selected
	_math_expr_box.visible = mm == 0
	_math_vec_box.visible = mm == 1
	_math_mat_row.visible = mm == 1 && _math_mat_check.button_pressed
	_math_formula_box.visible = mm == 2
	match mm:
		1: _math_hint.text = "Draws custom 2D vectors, optional A + B & dot product, and any custom 2x2 matrix transform."
		2: _math_hint.text = "Clean equation card. Auto-formats ^2, sqrt, pi, theta, ->, <=, >=, != into crisp Unicode math."
		_: _math_hint.text = "Plots up to 4 curves using Godot Expression (supports x, t, sin, cos, pow, sqrt, lerp, PI)."

	# Diagrams tab
	var am : int = _algo_mode.selected
	_algo_graph_box.visible = am == 0
	_algo_struct_box.visible = am == 1
	_algo_grid_box.visible = am == 2
	match am:
		1: _algo_hint.text = "One step per line: [a, b, c] | hi=0,1 | swap=1,2 | ok=0 | ptr=0:i | Caption."
		2: _algo_hint.text = "Draw any grid: . empty, # wall, S start, G goal, ~ water, X highlight. Optional A*/BFS solver."
		_: _algo_hint.text = "Build any flowchart or state graph with 'From -> To : label' lines and optional active path."

	# Overlays tab
	var gm : int = _game_mode.selected
	_game_keys_box.visible = gm == 0
	_game_canvas_box.visible = gm == 1
	_game_bench_box.visible = gm == 2
	match gm:
		1: _game_hint.text = "Custom animated shapes on 12x7 grid: rect/circle/arrow/line/label Name | coords [-> end] | color."
		2: _game_hint.text = "Horizontal bar, vertical bar, or line chart from any 'Label : Value' rows."
		_: _game_hint.text = "Animated mechanical keycaps. Tip: set Background Opacity to 0 in Effects for transparent overlay."


func _current_clip_title(cfg : Dictionary) -> String:
	var t : String = str(cfg.get("title", "")).strip_edges()
	if !t.is_empty():
		return t
	return "GoZen Dev (%s)" % str(cfg.get("category", "code")).capitalize()


# Signal functions

func _on_add_pressed() -> void:
	if DevSuiteRuntime.instance == null:
		return
	var cfg : Dictionary = build_current_config()
	DevSuiteRuntime.instance.call("create_clip_on_timeline", _current_clip_title(cfg), cfg, _duration_spin.value)


func _on_update_pressed() -> void:
	if DevSuiteRuntime.instance == null || _selected_file_id == -1:
		return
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
		var cfg : Dictionary = DevSuiteRuntime.instance.call("get_config", file_id) as Dictionary
		load_config(cfg)
