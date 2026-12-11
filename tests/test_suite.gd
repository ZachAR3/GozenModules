extends Node


var _passed : int = 0
var _failed : int = 0
var _failures : Array[String] = []
var _work_dir : String = ""


func _assert(cond : bool, label : String) -> void:
	if cond:
		_passed += 1
		print("  [PASS] " + label)
	else:
		_failed += 1
		_failures.append(label)
		printerr("  [FAIL] " + label)


func _ready() -> void:
	_work_dir = OS.get_environment("GOZEN_TEST_DIR")
	if _work_dir.is_empty():
		_work_dir = "/tmp/gozen_modules_test_work"
	DirAccess.make_dir_recursive_absolute(_work_dir)

	var main_scene : PackedScene = load(str(ProjectSettings.get_setting("application/run/main_scene"))) as PackedScene
	get_tree().root.add_child.call_deferred(main_scene.instantiate())
	await get_tree().create_timer(1.2).timeout

	# Create a clean temporary GoZen project with 4 tracks
	var req := RequestProjectNew.new()
	req.project_path = _work_dir.path_join("test_project.gozen")
	req.resolution = Vector2i(1280, 720)
	req.framerate = 30.0
	req.track_amount = 4
	Project.new_project(req)
	await get_tree().create_timer(0.6).timeout

	await _test_gosprite()
	await _test_gozen_dev()
	await _test_gozen_audio()
	await _test_gozen_key()
	await _test_gozen_theme()

	print("=== ALL MODULES TEST RESULT: %d passed | %d failed ===" % [_passed, _failed])
	if !_failures.is_empty():
		printerr("FAILURES: ", _failures)
	get_tree().quit(0 if _failed == 0 else 1)


# =========================================================
# 1. GoSprite
# =========================================================

func _test_gosprite() -> void:
	print("--- GoSprite ---")
	var rt : Node = get_tree().root.get_node_or_null("WorkspaceManager/AsepriteRuntime")
	var panel : Control = WorkspaceManager.active_panels.get("AsepriteImporter") as Control
	var AseParser = load("res://modules/gosprite/Scripts/AsepriteParser.gd")
	_assert(rt != null && panel != null && AseParser != null, "GoSprite runtime, panel, and parser loaded")

	# Non-dict meta in unrelated JSON must return false without error
	var bad_json : String = _work_dir.path_join("bad_meta.json")
	var bf : FileAccess = FileAccess.open(bad_json, FileAccess.WRITE)
	bf.store_string("{\"frames\": [], \"meta\": \"not-a-dict\"}")
	bf.close()
	_assert(!AseParser.is_supported_file(bad_json), "AsepriteParser rejects JSON with non-dict meta")

	var ase_path : String = _work_dir.path_join("char.aseprite")
	_write_test_ase(ase_path)
	var json_path : String = _write_test_json_sheet(_work_dir)
	var imp_paths : Array[String] = [ase_path, json_path]
	var imported : Array[FileData] = rt.import_paths(imp_paths)
	_assert(imported.size() == 2, "Imported binary .aseprite and .json spritesheet")

	var f_ase : FileData = imported[0]
	var doc = rt.get_document(f_ase.id)
	var doc_json = rt.get_document(imported[1].id)
	_assert(doc != null && doc.get_frame_count() == 2 && doc.layers.size() == 2 && doc.tags.size() == 1 && doc.slices.size() == 1,
			"Binary .aseprite parsed frames=2, layers=2, tags=1, slices=1")
	_assert(doc_json != null && doc_json.get_frame_count() == 2 && doc_json.tags.size() == 1 && doc_json.slices.size() == 1,
			"JSON spritesheet parsed frames=2, tags=1, slices=1")

	# Composite checks: hidden layer exclusion/inclusion, slice crop, zlib cel, all 18 blend modes
	var img_vis : Image = doc.composite_frame(0, {}, false, "")
	var img_all : Image = doc.composite_frame(0, {}, true, "")
	var img_slice : Image = doc.composite_frame(0, {}, false, "Head")
	var img_f1 : Image = doc.composite_frame(1, {}, false, "")
	_assert(img_vis.get_pixel(3, 3).r > 0.9 && img_vis.get_pixel(3, 3).b < 0.1, "Frame 0 visible layer composites red pixel")
	_assert(img_all.get_pixel(3, 3) != img_vis.get_pixel(3, 3), "Including hidden multiply layer changes composite")
	_assert(img_slice.get_size() == Vector2i(4, 4), "Slice 'Head' crops to 4x4")
	_assert(img_f1.get_pixel(2, 2).g > 0.9, "Frame 1 zlib-compressed cel decodes green pixel")

	var blend_ok : bool = true
	for bm : int in 18:
		doc.layers[1]["blend_mode"] = bm
		var bi : Image = doc.composite_frame(0, { 1: true }, false, "")
		if bi == null || bi.is_empty():
			blend_ok = false
	doc.layers[1]["blend_mode"] = 1
	_assert(blend_ok, "All 18 Aseprite blend modes composite cleanly")

	# Playback sequences: Forward, Reverse, PingPong, PingPongReverse
	var s_fwd : Array[Dictionary] = doc.get_playback_sequence("Walk", 0)
	var s_rev : Array[Dictionary] = doc.get_playback_sequence("Walk", 1)
	var s_pp : Array[Dictionary] = doc.get_playback_sequence("Walk", 2)
	var s_ppr : Array[Dictionary] = doc.get_playback_sequence("Walk", 3)
	_assert(s_fwd.size() == 2 && s_rev.size() == 2 && int(s_rev[0]["frame_index"]) == 1 && s_pp.size() == 2 && s_ppr.size() == 2,
			"All 4 playback direction sequences valid")

	# AsepriteProperties before _ready, after mounting, and embedded in EffectsPanel
	var props : Control = panel.get_node("%PropertiesWidget")
	props.load_file(f_ase.id)
	_assert(props._file_id == f_ase.id, "AsepriteProperties queues load_file before _ready cleanly")
	if !panel.is_inside_tree():
		get_tree().root.add_child(panel)
		await get_tree().process_frame
	_assert(props._doc != null && props._settings != null, "AsepriteProperties hydrates doc & settings on _ready")
	rt._ui_hook.show_in_effects_panel(f_ase.id)
	await get_tree().process_frame
	rt._ui_hook.hide_in_effects_panel()

	# AsepriteScene render without anchor warnings
	var holder := Control.new()
	holder.set_meta("file_id", f_ase.id)
	var inst : Control = (load("res://modules/gosprite/Scenes/AsepriteScene.tscn") as PackedScene).instantiate() as Control
	holder.add_child(inst)
	get_tree().root.add_child(holder)
	inst.setup(30.0, Vector2i(320, 180))
	inst.update_frame(0, 60, { "single_frame": false, "frame_index": 0, "tag_override": "Walk", "speed_scale": 1.0, "frame_offset": 0, "flip_h": true, "flip_v": false, "tint": Color.WHITE })
	inst.update_frame(10, 60, { "single_frame": true, "frame_index": 1, "tag_override": "", "speed_scale": 1.0, "frame_offset": 0, "flip_h": false, "flip_v": true, "tint": Color.YELLOW })
	inst.cleanup()
	holder.queue_free()

	_assert(rt.split_tags_to_media(f_ase.id) == 1, "split_tags_to_media created 1 tag item")
	rt.reload_file(f_ase.id)
	_assert(rt.get_document(f_ase.id) != null, "reload_file succeeded cleanly")


# =========================================================
# 2. GoZen Dev
# =========================================================

func _test_gozen_dev() -> void:
	print("--- GoZen Dev ---")
	var rt : Node = get_tree().root.get_node_or_null("WorkspaceManager/DevSuiteRuntime")
	var panel : Control = WorkspaceManager.active_panels.get("DevSuite") as Control
	var DevCode = load("res://modules/gozen_dev/Scripts/DevCodeRenderer.gd")
	var DevMath = load("res://modules/gozen_dev/Scripts/DevMathRenderer.gd")
	var DevAlgo = load("res://modules/gozen_dev/Scripts/DevAlgoRenderer.gd")
	var DevGame = load("res://modules/gozen_dev/Scripts/DevGameRenderer.gd")
	var DevTheme = load("res://modules/gozen_dev/Scripts/DevTheme.gd")
	_assert(rt != null && panel != null, "GoZen Dev runtime & panel loaded")
	if !panel.is_inside_tree():
		get_tree().root.add_child(panel)
		await get_tree().process_frame

	# Diff tie-breaker must emit del before add; focus_line bounds must stay int
	var ops : Array[Dictionary] = DevCode._compute_line_diff(PackedStringArray(["a", "b"]), PackedStringArray(["a", "c"]))
	_assert(ops.size() == 3 && ops[1]["kind"] == "del" && ops[2]["kind"] == "add", "Diff tie-breaker orders del before add")
	var focus_int_ok : bool = false
	for p in rt._scene_template.params:
		if p.id == "focus_line":
			focus_int_ok = (p.min_value is int) && (p.max_value is int)
	_assert(focus_int_ok, "focus_line min/max bounds remain int")

	var vp := SubViewport.new()
	vp.size = Vector2i(640, 360)
	var inst : Control = (load("res://modules/gozen_dev/Scenes/DevClipScene.tscn") as PackedScene).instantiate() as Control
	vp.add_child(inst)
	get_tree().root.add_child(vp)
	inst.setup(30.0, Vector2i(640, 360))

	var tabs : TabContainer = panel.get_node("%Tabs") as TabContainer
	var upd_btn : Button = panel.get_node("%UpdateBtn") as Button
	var theme_opt : OptionButton = panel.get_node("%ThemeOption") as OptionButton
	var cases : Array = [
		[0, "%CodeModeOption", 0, "Code: Single"],
		[0, "%CodeModeOption", 1, "Code: Diff"],
		[1, "%MathModeOption", 0, "Math: Plot"],
		[1, "%MathModeOption", 1, "Math: Vectors"],
		[1, "%MathModeOption", 2, "Math: Formula"],
		[2, "%AlgoModeOption", 0, "Algo: Graph"],
		[2, "%AlgoModeOption", 1, "Algo: Struct"],
		[2, "%AlgoModeOption", 2, "Algo: Grid"],
		[3, "%GameModeOption", 0, "Game: Keys"],
		[3, "%GameModeOption", 1, "Game: Canvas"],
		[3, "%GameModeOption", 2, "Game: Chart"],
	]
	var created : int = 0
	for i : int in cases.size():
		var c : Array = cases[i]
		tabs.current_tab = int(c[0])
		theme_opt.select(i % 5)
		var mopt : OptionButton = panel.get_node(str(c[1])) as OptionButton
		if mopt != null && int(c[2]) < mopt.item_count:
			mopt.select(int(c[2]))
			mopt.item_selected.emit(int(c[2]))
		var cfg : Dictionary = panel.build_current_config()
		var res : Dictionary = rt.create_clip_on_timeline(str(c[3]), cfg, 2.0)
		var fid : int = int(res.get("file_id", -1))
		var cid : int = int(res.get("clip_id", -1))
		if fid != -1 && cid != -1:
			created += 1
			var clip : ClipData = ClipLogic.get_data(cid)
			vp.set_meta("file_id", fid)
			inst.update_frame(clip.duration / 2, clip.duration, { "progress": 0.5, "use_manual_progress": false, "bg_opacity": 0.9, "zoom": 1.0, "focus_line": 2 })
			vp.render_target_update_mode = SubViewport.UPDATE_ONCE
			await get_tree().process_frame
			panel._on_selection_changed(fid, cid)
			_assert(!upd_btn.disabled, "Dev mode '%s' created, rendered, and selectable" % str(c[3]))
			upd_btn.pressed.emit()
	_assert(created == cases.size(), "All %d GoZen Dev modes passed" % cases.size())

	# Malformed/empty configs drawn inside NOTIFICATION_DRAW must never error
	var edge_ctrl := Control.new()
	edge_ctrl.size = Vector2(640, 360)
	var edge_ok : Array[bool] = [false]
	edge_ctrl.draw.connect(func() -> void:
		var mono : Font = DevTheme.get_mono_font()
		var ui : Font = DevTheme.get_ui_font()
		var r := Rect2(0, 0, 640, 360)
		DevCode.draw(edge_ctrl, r, { "mode": "single", "code": "", "font_size": 0 }, 0.5, 0.9, 999, mono, ui)
		DevCode.draw(edge_ctrl, r, { "mode": "diff", "code": "", "code_after": "" }, 0.5, 0.9, 0, mono, ui)
		DevMath.draw(edge_ctrl, r, { "mode": "plot", "exprs": "1/0\ninvalid(((\n", "x_min": 5.0, "x_max": 5.0 }, 0.5, 0.9, mono, ui)
		DevMath.draw(edge_ctrl, r, { "mode": "equation", "equation": "" }, 0.5, 0.9, mono, ui)
		DevAlgo.draw(edge_ctrl, r, { "mode": "graph", "graph": "bad\nA ->" }, 0.5, 0.9, mono, ui)
		DevAlgo.draw(edge_ctrl, r, { "mode": "astar", "grid_size": 0, "walls": "99,99" }, 0.5, 0.9, mono, ui)
		DevGame.draw(edge_ctrl, r, { "mode": "diagram", "items": "bad\nvec 1" }, 0.5, 0.9, mono, ui)
		DevGame.draw(edge_ctrl, r, { "mode": "chart", "items": "" }, 0.5, 0.9, mono, ui)
		edge_ok[0] = true)
	vp.add_child(edge_ctrl)
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await get_tree().process_frame
	await get_tree().process_frame
	_assert(edge_ok[0], "Malformed/empty configs drew cleanly across all 4 Dev renderers")
	vp.queue_free()

	# GoZen Dev Shaders tab: .gdshader transpiler, GLSL parser, live clip apply/recompile/remove, and .gzmodule export/install/re-import
	var DevShaderCompiler = load("res://modules/gozen_dev/Scripts/DevShaderCompiler.gd")
	var DevShaderStore = load("res://modules/gozen_dev/Scripts/DevShaderStore.gd")
	_assert(DevShaderCompiler != null && DevShaderStore != null, "DevShaderCompiler and DevShaderStore loaded")

	# All 7 presets transpile/compile cleanly and extract expected uniforms
	var presets_compiled : bool = true
	for pi : int in DevShaderCompiler.PRESETS.size():
		var spec : Array = DevShaderCompiler.PRESETS[pi]
		var comp : Dictionary = DevShaderCompiler.compile_to_shader_file(str(spec[2]), str(spec[1]), 30.0)
		if !bool(comp.get("ok", false)) || (comp["params"] as Array).is_empty():
			presets_compiled = false
	_assert(presets_compiled, "All %d GoZen Dev shader presets transpile and parse uniforms cleanly" % DevShaderCompiler.PRESETS.size())

	# Transpiler handles vec3 source_color (std140 vec4 + .rgb define), bool, texture() -> textureLod(), and rejects missing fragment()
	var custom_gd : String = """shader_type canvas_item;
uniform vec3 tint : source_color = vec3(1.0, 0.5, 0.25);
uniform bool flip_r = true;
uniform float mix_amt : hint_range(0.0, 1.0, 0.05) = 0.6;
void fragment() {
	vec4 s = texture(TEXTURE, UV);
	vec3 c = flip_r ? vec3(1.0 - s.r, s.g, s.b) : s.rgb;
	COLOR = vec4(mix(c, c * tint, mix_amt), s.a);
}"""
	var tr : Dictionary = DevShaderCompiler.transpile_gdshader(custom_gd, 60.0)
	var tr_glsl : String = str(tr.get("glsl", ""))
	var tr_params : Array = tr.get("params", []) as Array
	_assert(bool(tr.get("ok", false)) && tr_params.size() == 3 && tr_params[0]["default_value"] is Color && tr_glsl.contains("vec4 tint;") && tr_glsl.contains("c * (params.tint.rgb)") && tr_glsl.contains("textureLod(TEXTURE, UV, 0.0)"),
			"gdshader transpiler maps vec3 source_color to std140 vec4, bool to int, and texture() to textureLod()")
	_assert(!bool(DevShaderCompiler.transpile_gdshader("shader_type canvas_item;\nuniform float x = 1.0;").get("ok", false)),
			"gdshader transpiler rejects source missing void fragment()")
	_assert(!bool(DevShaderCompiler.compile_to_shader_file("   ").get("ok", false)),
			"Shader compiler rejects empty source cleanly")
	_assert(!bool(DevShaderCompiler.transpile_gdshader("shader_type canvas_item;\nuniform sampler2D noise_tex;\nvoid fragment() { COLOR = texture(noise_tex, UV); }").get("ok", false)),
			"gdshader transpiler rejects unsupported extra sampler2D uniforms with clear error")
	var adv_tr : Dictionary = DevShaderCompiler.transpile_gdshader("shader_type canvas_item;\nuniform sampler2D st : hint_screen_texture;\nuniform highp float k = 0.5;\nvoid fragment() {\n\t// texture(TEXTURE, UV)\n\tif (UV.x < k) discard;\n\tCOLOR = texture(st, SCREEN_UV);\n}")
	_assert(bool(adv_tr.get("ok", false)) && str(adv_tr["glsl"]).contains("#define st source_image") && str(adv_tr["glsl"]).contains("{ COLOR = vec4(0.0); return; }"),
			"gdshader transpiler supports highp qualifiers, hint_screen_texture, comments, and discard;")

	# Apply, hot-reload (preserving keyframes), and remove shader on a real timeline clip
	var target_cid : int = -1
	for cid : int in ClipLogic.clips.keys():
		if (ClipLogic.clips[cid].type & Type.GROUP_VISUAL) != 0:
			target_cid = cid
			break
	tabs.current_tab = 4
	_assert(!panel.get_node("%TopBar").visible && !panel.get_node("%GlobalRow").visible,
			"Switching to Shaders tab hides clip-generator header cleanly")
	panel._on_visual_clip_selected(target_cid)
	panel.get_node("%ShaderNameEdit").text = "Retro Tint"
	panel.get_node("%ShaderCodeEdit").text = custom_gd
	panel._on_shader_apply_pressed()
	var target_clip : ClipData = ClipLogic.clips[target_cid]
	var attached_eff : Effect = target_clip.effects.video[-1] if !target_clip.effects.video.is_empty() else null
	_assert(attached_eff != null && attached_eff.nickname == "Retro Tint" && attached_eff.params.size() == 3 && attached_eff.shader_path.begins_with("devshader://"),
			"Apply / Recompile attaches custom shader effect with 3 keyframeable params to selected clip")

	# Set a custom keyframe, then recompile: the shader path stays stable (so undo history renders the
	# latest compile) and the keyframe is preserved
	var old_shader_path : String = attached_eff.shader_path
	attached_eff.keyframes["mix_amt"][0] = 0.85
	panel._on_shader_apply_pressed()
	var reloaded_eff : Effect = target_clip.effects.video[-1]
	_assert(reloaded_eff.shader_path == old_shader_path && reloaded_eff != attached_eff && is_equal_approx(float(reloaded_eff.keyframes["mix_amt"][0]), 0.85),
			"Recompiling shader hot-reloads clips on a stable shader_path while preserving existing keyframes")

	# Compiler: ivec2 is uploaded as floats, leading-dot/exponent defaults, GLSL vec3 'color' keeps a 12-byte layout
	var ivec_tr : Dictionary = DevShaderCompiler.transpile_gdshader("shader_type canvas_item;\nuniform ivec2 grid = ivec2(4, 4);\nuniform float strength = .5;\nuniform float tiny = 1e-3;\nvoid fragment() { COLOR = vec4(float(grid.x) * strength * tiny); }")
	var ivec_params : Array = ivec_tr.get("params", []) as Array
	_assert(bool(ivec_tr.get("ok", false)) && str(ivec_tr["glsl"]).contains("\tvec2 grid;") && str(ivec_tr["glsl"]).contains("float((ivec2(params.grid)).x)")
			&& ivec_params.size() == 3 && is_equal_approx(float(ivec_params[1]["default_value"]), 0.5) && is_equal_approx(float(ivec_params[2]["default_value"]), 0.001),
			"Transpiler stores ivec2 as vec2 and parses .5 / 1e-3 defaults correctly")
	var glsl_ivec : Dictionary = DevShaderCompiler.compile_to_shader_file("#[compute]\n#version 450\nlayout(set = 0, binding = 2, std140) uniform Params {\n\tivec2 grid;\n} params;\nvoid main() {}", "glsl", 30.0)
	var glsl_col : Array = DevShaderCompiler.parse_glsl_params("uniform Params {\n\tvec3 tint; // color default(1,0,0)\n\tfloat amount;\n} params;")
	_assert(!bool(glsl_ivec.get("ok", false)) && glsl_col.size() == 2 && glsl_col[0]["default_value"] is Vector3,
			"Raw GLSL rejects ivec2 Params fields and keeps vec3 'color' fields as Vector3")

	# Uniforms are substituted per token: swizzles and members named like a uniform stay intact,
	# locals that shadow a uniform give a clear error, and int uniforms travel as floats
	var swz : Dictionary = DevShaderCompiler.transpile_gdshader("shader_type canvas_item;\nuniform float r = 0.5;\nuniform int levels = 4;\nvoid fragment() {\n\tvec4 col = texture(TEXTURE, UV);\n\tcol.r = col.r * r + float(levels);\n\tCOLOR = col;\n}")
	var swz_glsl : String = str(swz.get("glsl", ""))
	_assert(bool(swz.get("ok", false)) && swz_glsl.contains("col.r = col.r * (params.r) + float((int(params.levels)))") && swz_glsl.contains("\tfloat levels;")
			&& swz["params"][1]["default_value"] is float,
			"Uniforms named like swizzles compile, and int uniforms are stored as float and cast back")
	var shadow : Dictionary = DevShaderCompiler.transpile_gdshader("shader_type canvas_item;\nuniform float p = 1.0;\nfloat hash11(float p) { return fract(p); }\nvoid fragment() { COLOR = vec4(hash11(p)); }")
	_assert(!bool(shadow.get("ok", false)) && str(shadow.get("error", "")).contains("'p'"),
			"A uniform shadowed by a local name is reported clearly instead of producing broken GLSL")
	var glsl_head : String = "#[compute]\n#version 450\nlayout(set = 0, binding = 2, std140) uniform Params {\n"
	var multi_decl : Dictionary = DevShaderCompiler.compile_to_shader_file(glsl_head + "\tfloat a, b;\n} params;\nvoid main() {}", "glsl", 30.0)
	var early_frame : Dictionary = DevShaderCompiler.compile_to_shader_file(glsl_head + "\tint frame_nr;\n\tint pass_index;\n\tfloat amount;\n} params;\nvoid main() {}", "glsl", 30.0)
	_assert(!bool(multi_decl.get("ok", false)) && str(multi_decl.get("error", "")).contains("float a, b;") && !bool(early_frame.get("ok", false)),
			"Raw GLSL rejects Params fields it cannot pack and pass_index/frame_nr that are not last")

	# Dev data is saved next to the project file so it moves and copies with the project folder
	var dev_json : String = rt._configs_file_path("/some/folder/My Film.gozen")
	_assert(dev_json == "/some/folder/My Film.gozen_dev.json",
			"GoZen Dev saves clip configs and shader sources in the project folder")

	# Shader effects GoZen dropped while loading a project are restored at their saved positions
	var real_project_path : String = Project.data.project_path
	var saved_effects : Array = []
	for eff : Effect in target_clip.effects.video:
		saved_effects.append(eff.serialize())
	var fake_project : String = _work_dir.path_join("dev_restore.gozen")
	var fpf : FileAccess = FileAccess.open(fake_project, FileAccess.WRITE)
	fpf.store_string(var_to_str({ "clips": { target_cid: { "effects": { "video": saved_effects } } } }))
	fpf.close()
	var dev_idx : int = target_clip.effects.video.size() - 1
	target_clip.effects.video.remove_at(dev_idx)
	Project.data.project_path = fake_project
	var referenced : Dictionary = rt._restore_dropped_shader_effects()
	Project.data.project_path = real_project_path
	_assert(target_clip.effects.video.size() == dev_idx + 1 && target_clip.effects.video[dev_idx].id == reloaded_eff.id
			&& is_equal_approx(float(target_clip.effects.video[dev_idx].keyframes["mix_amt"][0]), 0.85) && referenced.has(reloaded_eff.id),
			"Dev shader effects dropped during project load are re-inserted with their keyframes")

	# Switching projects with the same shader id replaces stale template params/passes from the previous project
	var stale_eff := Effect.new()
	stale_eff.id = reloaded_eff.id
	stale_eff.shader_passes = 4
	target_clip.effects.video[dev_idx] = stale_eff
	Project.data.project_path = fake_project
	rt._restore_dropped_shader_effects()
	Project.data.project_path = real_project_path
	var refreshed_eff : Effect = target_clip.effects.video[dev_idx]
	_assert(refreshed_eff != stale_eff && refreshed_eff.params.size() == 3 && refreshed_eff.shader_passes == 1
			&& is_equal_approx(float(refreshed_eff.keyframes["mix_amt"][0]), 0.85),
			"Cross-project reload refreshes matching shader ids from the new project's template")

	# Name collisions never replace another effect's Effects menu entry, and a clip is required to apply
	var builtin_name : String = ""
	for menu_name : String in EffectsHandler.visual_effects.keys():
		if !str(EffectsHandler.visual_effects[menu_name]).begins_with("dev_shader_"):
			builtin_name = menu_name
			break
	var builtin_id : String = str(EffectsHandler.visual_effects.get(builtin_name, ""))
	var clash : Dictionary = rt.apply_shader_to_clip(-1, builtin_name, custom_gd)
	_assert(!builtin_name.is_empty() && bool(clash.get("ok", false)) && str(EffectsHandler.visual_effects[builtin_name]) == builtin_id
			&& EffectsHandler.visual_effects.has(builtin_name + " (Dev)"),
			"A dev shader named like a built-in effect gets its own menu name instead of replacing it")
	rt._unregister_shader(str(clash["effect_id"]))
	rt._shaders.erase(str(clash["effect_id"]))
	# Unsaved edits to an attached shader stay linked to it across a deselect and reselect
	panel._on_visual_clip_selected(target_cid)
	var linked_id : String = panel._active_shader_effect_id
	panel.get_node("%ShaderCodeEdit").text += "\n// edit"
	panel._on_visual_clip_selected(-1)
	panel._on_visual_clip_selected(target_cid)
	_assert(!linked_id.is_empty() && panel._active_shader_effect_id == linked_id,
			"Deselecting and reselecting a clip keeps unsaved edits linked to the shader being edited")
	panel._load_shader_record(rt.get_clip_dev_shaders(target_cid)[0])
	var shader_count : int = rt._shaders.size()
	panel._on_visual_clip_selected(-1)
	panel._apply_shader(false)
	_assert(rt._shaders.size() == shader_count, "Add to Clip with no clip selected does not create an orphan shader")
	panel._on_visual_clip_selected(target_cid)

	# Export .gdshader, export .gzmodule, install via ModuleManager, and re-import both back into editor
	var gd_out : String = _work_dir.path_join("retro_tint.gdshader")
	var ex_src : Dictionary = DevShaderStore.export_source(custom_gd, "gdshader", gd_out)
	_assert(bool(ex_src.get("ok", false)) && FileAccess.file_exists(gd_out), "Exported .gdshader source file")
	_assert(panel.import_shader_file(gd_out) && !panel.get_node("%ShaderWatchCheck").disabled,
			"Imported .gdshader file and enabled Watch auto-reload toggle")

	var sh_mod_out : String = _work_dir.path_join(DevShaderStore.get_module_id("Retro Tint Pack") + ".gzmodule")
	var ex_mod : Dictionary = DevShaderStore.export_gzmodule("Retro Tint Pack", "Tester", "Test shader module", custom_gd, "gdshader", 1, null, tr_params, sh_mod_out)
	_assert(bool(ex_mod.get("ok", false)) && FileAccess.file_exists(sh_mod_out), "Exported installable shader .gzmodule pack")
	var imp_mod : Dictionary = DevShaderStore.import_file(sh_mod_out)
	_assert(bool(imp_mod.get("ok", false)) && str(imp_mod.get("name", "")) == "Retro Tint Pack" && str(imp_mod.get("source", "")) == custom_gd,
			"Re-importing exported shader .gzmodule restores original editable .gdshader source")
	var sh_inst_ok : bool = ModuleManager.install_module(sh_mod_out)
	var sh_mod_id : String = str(ex_mod.get("module_id", ""))
	var inst_eff : Effect = EffectsHandler.visual_effect_instances.get(sh_mod_id) as Effect
	var mix_param : EffectParam = inst_eff.params[2] if inst_eff != null && inst_eff.params.size() == 3 else null
	_assert(sh_inst_ok && inst_eff != null && mix_param != null && mix_param.has_slider,
			"Exported shader .gzmodule installs into EffectsHandler and preserves has_slider on ranged params")

	# Raw GLSL int param exports with keyframeable = false preserved after install
	var glsl_int_src : String = "#[compute]\n#version 450\nlayout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;\nlayout(set = 0, binding = 0) uniform sampler2D source_image;\nlayout(rgba8, set = 0, binding = 1) uniform writeonly image2D output_image;\nlayout(set = 0, binding = 2, std140) uniform Params {\n\tint steps; // range(1, 16, 1) default(4)\n\tint pass_index;\n\tint frame_nr;\n} params;\nvoid main() {}"
	var glsl_int_params : Array[Dictionary] = DevShaderCompiler.parse_glsl_params(glsl_int_src)
	var glsl_int_pck : String = _work_dir.path_join(DevShaderStore.get_module_id("GLSL Int Pack") + ".gzmodule")
	var glsl_int_exp : Dictionary = DevShaderStore.export_gzmodule("GLSL Int Pack", "Tester", "", glsl_int_src, "glsl", 1, null, glsl_int_params, glsl_int_pck)
	var glsl_int_inst : bool = ModuleManager.install_module(glsl_int_pck)
	var glsl_int_eff : Effect = EffectsHandler.visual_effect_instances.get(str(glsl_int_exp.get("module_id", ""))) as Effect
	_assert(bool(glsl_int_exp.get("ok", false)) && glsl_int_inst && glsl_int_eff != null && glsl_int_eff.params.size() == 1 && !glsl_int_eff.params[0].keyframeable && glsl_int_eff.params[0].has_slider,
			"Exported raw GLSL .gzmodule preserves keyframeable = false and has_slider = true for int params")

	# Stack a second shader on the same clip, verify top=front display order, drag-reorder, Orig toggle, and full-height codebox
	panel._on_visual_clip_selected(target_cid)
	panel.get_node("%ShaderNameEdit").text = "Second Shader"
	panel._apply_shader(true)
	var stack_before : Array = rt.get_clip_dev_shaders(target_cid)
	var eid1 : String = str(stack_before[0]["effect_id"])
	var eid2 : String = str(stack_before[1]["effect_id"])
	var clip_box : VBoxContainer = panel.get_node("%ClipShadersBox") as VBoxContainer
	var top_row_btn : Button = clip_box.get_child(1).get_child(0) as Button
	_assert(stack_before.size() == 2 && clip_box.visible && top_row_btn.text.contains("Second Shader"),
			"Clip shader list displays top=front (last drawn) and bottom=first drawn")
	panel._move_shader_to(eid2, int(stack_before[0]["effect_index"]))
	var stack_after : Array = rt.get_clip_dev_shaders(target_cid)
	_assert(str(stack_after[0]["effect_id"]) == eid2 && str(stack_after[1]["effect_id"]) == eid1,
			"Drag-drop reorder moves shader to target draw order slot cleanly")

	# Toggling 'Orig' on the top shader skips the effects below it (empty shader_path) without touching
	# their saved on/off state, never skips core effects, and survives recompiles, removal and undo
	var dev_eff_at : Callable = func(rec : Dictionary) -> Effect: return target_clip.effects.video[int(rec["effect_index"])]
	var core_effects : Array = target_clip.effects.video.filter(func(e : Effect) -> bool: return e.id in ["transform", "transform_advanced", "scene_effect_params"])
	var core_paths : Array = core_effects.map(func(e : Effect) -> String: return e.shader_path)
	panel._toggle_shader_original(eid1, true)
	var stack_orig : Array = rt.get_clip_dev_shaders(target_cid)
	var below : Effect = dev_eff_at.call(stack_orig[0])
	_assert(bool(stack_orig[1]["use_original"]) && bool(stack_orig[0]["bypassed"]) && below.shader_path.is_empty() && below.is_enabled
			&& str((dev_eff_at.call(stack_orig[1]) as Effect).id).ends_with("__orig"),
			"Orig skips shaders below without changing their saved on/off state")
	_assert(core_effects.map(func(e : Effect) -> String: return e.shader_path) == core_paths,
			"Orig never skips the clip's Transform or Scene Parameters effects")
	rt.apply_shader_to_clip(target_cid, "Second Shader", custom_gd, "", 1, eid2)
	_assert((dev_eff_at.call(rt.get_clip_dev_shaders(target_cid)[0]) as Effect).shader_path.is_empty(),
			"A recompiled shader below an Orig shader stays skipped")
	var top_orig_eff : Effect = dev_eff_at.call(rt.get_clip_dev_shaders(target_cid)[1]) as Effect
	top_orig_eff.is_enabled = false
	EffectsHandler.effects_updated.emit()
	_assert(!bool(rt.get_clip_dev_shaders(target_cid)[0]["bypassed"]) && !(dev_eff_at.call(rt.get_clip_dev_shaders(target_cid)[0]) as Effect).shader_path.is_empty(),
			"Disabling an Orig shader restores shaders below it")
	top_orig_eff.is_enabled = true
	EffectsHandler.effects_updated.emit()
	panel._toggle_shader_original(eid1, false)
	var stack_restored : Array = rt.get_clip_dev_shaders(target_cid)
	_assert(!bool(stack_restored[0]["bypassed"]) && !(dev_eff_at.call(stack_restored[0]) as Effect).shader_path.is_empty(),
			"Turning Orig off renders the shaders below again")
	panel._toggle_shader_original(eid1, true)
	EffectsHandler.remove_effect(target_clip, int(rt.get_clip_dev_shaders(target_cid)[1]["effect_index"]), true)
	var after_ext_rm : Array = rt.get_clip_dev_shaders(target_cid)
	_assert(after_ext_rm.size() == 1 && !bool(after_ext_rm[0]["bypassed"]) && !(dev_eff_at.call(after_ext_rm[0]) as Effect).shader_path.is_empty(),
			"Removing an Orig shader via EffectsHandler renders the shaders below again")
	UndoManager.undo()
	var after_undo : Array = rt.get_clip_dev_shaders(target_cid)
	_assert(after_undo.size() == 2 && bool(after_undo[1]["use_original"]) && (dev_eff_at.call(after_undo[0]) as Effect).shader_path.is_empty(),
			"Undoing the removal brings the Orig shader back and skips the shaders below again")
	panel._toggle_shader_original(eid1, false)
	EffectsHandler.remove_effect(target_clip, int(rt.get_clip_dev_shaders(target_cid)[1]["effect_index"]), true)

	# vec4(x) and nested vec4(vec3(...), a) defaults, comment handling in uniform/decl/fragment/texture scans, and exports never take over another installed module's folder
	var v4 : Dictionary = DevShaderCompiler.transpile_gdshader("shader_type canvas_item;\n/* uniform float ignored_u = 2.0; */\nuniform vec4 outline : source_color = vec4(0.0); /* multi-line\n comment */\nuniform vec4 nested : source_color = vec4(vec3(0.5, 0.25, 0.75), 1.0);\nuniform float intensity = 0.5;\n// Entry point: void fragment()\nvoid fragment() {\n\t// float intensity is just a comment\n\tvec4 c = texture(TEXTURE, /* (a, b) */ UV);\n\tCOLOR = c * nested * intensity + outline;\n}")
	var nested_col : Color = v4["params"][1]["default_value"] as Color if bool(v4.get("ok", false)) && (v4["params"] as Array).size() == 3 else Color.BLACK
	_assert(bool(v4.get("ok", false)) && (v4["params"] as Array).size() == 3 && (v4["params"][0]["default_value"] as Color).a == 0.0
			&& is_equal_approx(nested_col.r, 0.5) && is_equal_approx(nested_col.g, 0.25) && is_equal_approx(nested_col.b, 0.75) && is_equal_approx(nested_col.a, 1.0)
			&& str(v4["glsl"]).contains("void _gz_fragment(") && !str(v4["glsl"]).contains("void fragment()") && str(v4["glsl"]).contains("textureLod(TEXTURE,   UV, 0.0)"),
			"Transpiler parses vec4(0.0) and nested vec4(vec3(...), a) defaults and strips comments cleanly across uniform/fragment/texture scans")
	var clash_pck : String = _work_dir.path_join("gozen_dev.gzmodule")
	var clash_exp : Dictionary = DevShaderStore.export_gzmodule("Clash", "Tester", "", custom_gd, "gdshader", 1, null, tr_params, clash_pck)
	_assert(bool(clash_exp.get("ok", false)) && str(clash_exp["path"]).get_file() != "gozen_dev.gzmodule",
			"Exporting under an installed module's file name uses the module id instead of replacing it")

	# Corrupt .gzmodule is rejected cleanly by DevShaderStore
	var bad_sh_pck : String = _work_dir.path_join("corrupt_shader.gzmodule")
	var bsf : FileAccess = FileAccess.open(bad_sh_pck, FileAccess.WRITE)
	bsf.store_buffer("GDPC".to_ascii_buffer())
	bsf.store_32(3); bsf.store_32(4); bsf.store_32(7); bsf.store_32(0); bsf.store_32(0)
	bsf.store_64(64); bsf.store_64(36); bsf.store_32(0xFFFFFFFF)
	for _pad : int in 32: bsf.store_8(0)
	bsf.close()
	_assert(!bool(DevShaderStore.import_file(bad_sh_pck).get("ok", false)),
			"DevShaderStore rejects corrupt .gzmodule pack immediately without freezing")

	_assert(!(panel.get_node("%ShaderCodeEdit") as CodeEdit).scroll_fit_content_height && panel.get_node("%ShaderBodyScroll").is_ancestor_of(panel.get_node("%ClipShadersBox")) && panel.get_node("%ShaderBodyScroll").is_ancestor_of(panel.get_node("%ShaderCodeEdit")),
			"Shaders tab pins header/footer and scrolls shader stack + fixed-height code box together")

	panel._remove_shader(eid2)
	var still_has : bool = !rt.get_clip_dev_shaders(target_cid).is_empty()
	_assert(!still_has && !clip_box.visible,
			"Per-shader Remove strips each shader from the clip cleanly")

	# Removing missing dev shader effects on a project with no Dev clips or sidecar still emits effects_updated
	var missing_eff := Effect.new()
	missing_eff.id = "dev_shader_missing_sidecar_test"
	target_clip.effects.video.append(missing_eff)
	var empty_proj : String = _work_dir.path_join("no_sidecar_proj.gozen")
	var epf : FileAccess = FileAccess.open(empty_proj, FileAccess.WRITE)
	epf.store_string(var_to_str({ "clips": {} }))
	epf.close()
	var saved_files_backup : Dictionary = FileLogic.files.duplicate()
	for fid : Variant in FileLogic.files.keys():
		if rt.is_dev_file(FileLogic.files[fid]):
			FileLogic.files.erase(fid)
	var updated_emitted : Array[bool] = [false]
	var on_upd : Callable = func() -> void: updated_emitted[0] = true
	EffectsHandler.effects_updated.connect(on_upd)
	Project.data.project_path = empty_proj
	rt._on_project_ready()
	EffectsHandler.effects_updated.disconnect(on_upd)
	Project.data.project_path = real_project_path
	FileLogic.files = saved_files_backup
	rt._on_project_ready()
	var missing_removed : bool = !target_clip.effects.video.any(func(e : Effect) -> bool: return e != null && e.id == "dev_shader_missing_sidecar_test")
	_assert(missing_removed && updated_emitted[0],
			"Removing missing dev shader effects emits effects_updated even when no Dev clips or sidecar exist")
	tabs.current_tab = 0


# =========================================================
# 3. GoZen Audio
# =========================================================

func _test_gozen_audio() -> void:
	print("--- GoZen Audio ---")
	var rt : Node = get_tree().root.get_node_or_null("WorkspaceManager/AudioAIRuntime")
	var panel : Control = WorkspaceManager.active_panels.get("AudioAI") as Control
	var AudioWavUtil = load("res://modules/gozen_audio/Scripts/AudioWavUtil.gd")
	var AudioJobRunner = load("res://modules/gozen_audio/Scripts/AudioJobRunner.gd")
	_assert(rt != null && panel != null, "GoZen Audio runtime & panel loaded")

	# WAV generation, silence detection, resampling
	var wav_path : String = _work_dir.path_join("tone_silences.wav")
	_write_test_wav(wav_path)
	var sils : Array[Dictionary] = AudioWavUtil.detect_silences(wav_path, -35.0, 400, 80)
	_assert(sils.size() == 2, "detect_silences found 2 silent gaps (got %d)" % sils.size())
	if sils.size() == 2:
		_assert(absf(float(sils[0]["start_sec"]) - 0.58) < 0.08 && absf(float(sils[1]["end_sec"]) - 2.72) < 0.08,
				"Silent gap timestamps accurate")

	var wav16 : String = _work_dir.path_join("out_16k.wav")
	var wav48 : String = _work_dir.path_join("out_48k.wav")
	_assert(AudioWavUtil.write_wav_from_file(wav_path, wav16, 16000, true) == OK, "16 kHz mono WAV resample succeeded")
	_assert(AudioWavUtil.write_wav_from_file(wav_path, wav48, 48000, false) == OK, "48 kHz stereo WAV resample succeeded")
	var b16 : PackedByteArray = FileAccess.get_file_as_bytes(wav16)
	var b48 : PackedByteArray = FileAccess.get_file_as_bytes(wav48)
	_assert(b16.decode_u16(22) == 1 && b16.decode_u32(24) == 16000 && b48.decode_u16(22) == 2 && b48.decode_u32(24) == 48000,
			"Resampled WAV headers match target channels & sample rates")

	# SRT round-trip + null offsets whisper JSON guard
	var orig_segs : Array[Dictionary] = [
		{ "start_ms": 120, "end_ms": 1540, "text": "Hello GoZen" },
		{ "start_ms": 62000, "end_ms": 65320, "text": "Second line" },
	]
	var srt_path : String = _work_dir.path_join("rt.srt")
	var sf : FileAccess = FileAccess.open(srt_path, FileAccess.WRITE)
	sf.store_string(AudioJobRunner.format_srt(orig_segs))
	sf.close()
	var parsed_srt : Array[Dictionary] = AudioJobRunner._parse_srt_file(srt_path)
	_assert(parsed_srt.size() == 2 && int(parsed_srt[0]["start_ms"]) == 120 && str(parsed_srt[1]["text"]) == "Second line",
			"SRT format/parse round-trip exact")

	var null_off : String = _work_dir.path_join("null_off.json")
	var nf : FileAccess = FileAccess.open(null_off, FileAccess.WRITE)
	nf.store_string("{\"transcription\": [{\"text\": \"ok\", \"offsets\": null}]}")
	nf.close()
	_assert(AudioJobRunner._parse_whisper_json(null_off).size() == 1, "Whisper JSON parser handles null offsets")

	# Subtitles, markers, ATO replace/reset, origin tracing, synced track, silence cut
	var clips_pre : int = ClipLogic.clips.size()
	_assert(AudioJobRunner.add_subtitles_to_timeline(orig_segs, 100, 2.0, 48) == 2 && ClipLogic.clips.size() == clips_pre + 2,
			"Subtitles added to timeline cleanly")
	_assert(AudioJobRunner.add_segments_as_markers(orig_segs, 100, 0, 2.0) == 2, "Transcript markers added cleanly")

	FileLogic.add([wav_path])
	await get_tree().create_timer(0.25).timeout
	var wf : FileData = null
	for f : FileData in FileLogic.files.values():
		if f.path == wav_path:
			wf = f
			break
	var base_f : int = Project.data.timeline_end + 300
	var req_a := RequestClipAdd.new()
	req_a.file = wf; req_a.type = Type.AUDIO; req_a.track = 0; req_a.frame = base_f
	ClipLogic.add([req_a])
	await get_tree().create_timer(0.15).timeout
	var aclip : ClipData = TrackLogic.get_clip_at_overlap(0, base_f + 5)
	ClipLogic.selected.emit(aclip)
	await get_tree().create_timer(0.1).timeout
	var src : Dictionary = panel._resolve_active_source(true)
	_assert(int(src.get("clip_id", -1)) == aclip.id, "AudioAIPanel resolved selected audio clip")

	var gen_wav : String = _work_dir.path_join("denoised.wav")
	DirAccess.copy_absolute(wav_path, gen_wav)
	var gen_list : Array[String] = [gen_wav]
	rt.register_generated_file(gen_wav, src)
	var traced : Dictionary = rt.resolve_original_source({ "path": gen_wav, "start_sec": 0.5, "duration_sec": -1.0 })
	_assert(bool(traced.get("traced_from_generated", false)) && str(traced.get("path", "")) == wav_path,
			"Origin tracing resolves back to original audio")

	AudioJobRunner.apply_generated_audio(gen_list, 0, src)
	await get_tree().create_timer(0.1).timeout
	_assert(aclip.effects != null && aclip.effects.ato_active, "ATO replace audio activated")
	_assert(AudioJobRunner.reset_clip_audio(aclip.id) && !aclip.effects.ato_active, "ATO reset restored original audio")

	var c_before : int = ClipLogic.clips.size()
	AudioJobRunner.apply_generated_audio(gen_list, 1, src)
	await get_tree().create_timer(0.1).timeout
	_assert(ClipLogic.clips.size() == c_before + 1, "Mode 1 placed synced audio clip on free track")
	AudioJobRunner.apply_generated_audio(gen_list, 2, src)
	_assert(ClipLogic.clips.size() == c_before + 1, "Mode 2 imported to Media Pool without adding clip")
	_assert(AudioJobRunner.cut_time_ranges_from_clip(aclip, sils, true) == 2, "cut_time_ranges_from_clip cut 2 silences")

	# Tool manager asset picker & AMD ROCm adapter filtering
	var fake_uv : Array = [
		{ "name": "uv-x86_64-unknown-linux-gnu.tar.gz.sha256", "browser_download_url": "https://bad" },
		{ "name": "uv-x86_64-unknown-linux-gnu.tar.gz", "browser_download_url": "https://good" },
	]
	_assert(str(rt.tools._pick_uv_asset(fake_uv).get("url", "")) == "https://good", "Audio uv picker skips .sha256 before tarball")
	_assert(!rt.tools._is_supported_linux_amd_adapter("AMD Radeon Graphics") && !rt.tools._is_supported_linux_amd_adapter("AMD Radeon RX 6600 XT") && rt.tools._is_supported_linux_amd_adapter("AMD Radeon RX 7900 XT"),
			"Audio ROCm adapter filter rejects iGPU/RX6600 and accepts RX7900")


# =========================================================
# 4. GoZen Key
# =========================================================

func _test_gozen_key() -> void:
	print("--- GoZen Key ---")
	var rt : Node = get_tree().root.get_node_or_null("WorkspaceManager/KeyRuntime")
	var panel : Control = WorkspaceManager.active_panels.get("CorridorKey") as Control
	var KeyJobRunner = load("res://modules/gozen_key/Scripts/KeyJobRunner.gd")
	_assert(rt != null && panel != null, "GoZen Key runtime & panel loaded")

	# AMD ROCm adapter filter & install args
	_assert(!rt.tools._is_supported_amd_adapter("AMD Radeon Graphics (RADV RENOIR)") && !rt.tools._is_supported_amd_adapter("AMD Radeon RX 6600") && rt.tools._is_supported_amd_adapter("AMD Radeon RX 7900 XTX"),
			"Key ROCm adapter filter rejects iGPU/RX6600 and accepts RX7900")
	_assert(rt.tools._build_torch_install_args("/tmp/py", "rocm").has(rt.tools.TORCH_ROCM_LINUX_INDEX), "ROCm torch install args use rocm6.4 index")
	_assert(rt.tools._build_torch_install_args("/tmp/py", "cuda").has(rt.tools.TORCH_CUDA_INDEX), "CUDA torch install args use cu128 index")

	# Resolution vs VRAM tiers
	var prev_vram : float = rt.tools.gpu_vram_gb
	rt.tools.gpu_vram_gb = 3.9
	_assert(rt.tools.get_vram_error(Vector2i(2560, 1440)).is_empty() && !rt.tools.get_vram_error(Vector2i(3840, 2160)).is_empty(),
			"4 GB GPU allows 1440p and blocks 4K")
	rt.tools.gpu_vram_gb = 6.0
	_assert(rt.tools.get_vram_error(Vector2i(3840, 2160)).is_empty() && !rt.tools.get_vram_error(Vector2i(6144, 3456)).is_empty(),
			"6 GB GPU allows 4K and blocks above 4K")
	rt.tools.gpu_vram_gb = 0.0
	_assert(rt.tools.get_vram_error(Vector2i(7680, 4320)).is_empty(), "Unknown VRAM never blocks a resolution")
	rt.tools.gpu_vram_gb = prev_vram

	# HintCanvas tests (independent of ffmpeg)
	var canvas : Control = panel.get_node("%HintCanvas")
	var img := Image.create_empty(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color.BLACK)
	canvas.set_frame(img)
	canvas.brush_radius = 12.0
	canvas._paint_circle(Vector2(-50, 32), false)
	canvas._paint_circle(Vector2(150, 32), false)
	canvas._paint_circle(Vector2(32, -50), false)
	canvas._paint_circle(Vector2(32, 150), false)
	_assert(!canvas.has_any_mask_pixels(), "Off-edge brush drags paint 0 pixels (no edge stripe)")

	canvas.brush_radius = 40.0
	var r1 : float = canvas._get_effective_mask_radius()
	canvas._apply_zoom(4.0, Vector2(32, 32))
	var r4 : float = canvas._get_effective_mask_radius()
	_assert(canvas._zoom > 3.5 && r4 < r1 * 0.3, "Zoom 4x shrinks effective mask brush radius")
	canvas.reset_view()
	_assert(is_equal_approx(canvas._zoom, 1.0) && canvas._pan_offset == Vector2.ZERO, "reset_view restores 1x zoom & zero pan")

	for _i : int in 25:
		canvas._push_undo()
	_assert(canvas._undo_stack.size() == 20, "Undo stack capped at MAX_UNDO=20")

	canvas._paint_circle(Vector2(32, 32), false)
	_assert(canvas.has_any_mask_pixels(), "Brush paints inside image")
	canvas.undo()
	_assert(!canvas.has_any_mask_pixels(), "Undo restores clean mask")

	# Fullscreen expand & dock
	panel._on_toggle_fullscreen_painter()
	await get_tree().process_frame
	_assert(panel._painter_window != null && is_instance_valid(panel._painter_window), "Fullscreen painter opened")
	panel._close_fullscreen_painter()
	await get_tree().process_frame
	_assert(panel._painter_window == null && panel._painter_block.get_parent() == panel.get_node("%PainterHost"), "Fullscreen painter docked back cleanly")

	# Video clip, overlapping track, Playhead sync, Set In/Out, and apply_keyed_outputs tests
	var vid_a : String = _work_dir.path_join("clip_a.mp4")
	var vid_b : String = _work_dir.path_join("clip_b.mp4")
	if !FileAccess.file_exists(vid_a) || !FileAccess.file_exists(vid_b):
		print("  [SKIP] Synthetic mp4 clips not present (ffmpeg missing)")
		return

	FileLogic.add([vid_a, vid_b])
	await get_tree().create_timer(0.4).timeout
	var fa : FileData = null
	var fb : FileData = null
	for f : FileData in FileLogic.files.values():
		if f.path == vid_a: fa = f
		elif f.path == vid_b: fb = f
	_assert(fa != null && fb != null, "Imported synthetic mp4 test clips")

	var kbase : int = Project.data.timeline_end + 300
	var req_top := RequestClipAdd.new()
	req_top.file = fa
	req_top.type = Type.VIDEO
	req_top.track = 0
	req_top.frame = kbase + 10
	req_top.duration = 60
	var req_bot := RequestClipAdd.new()
	req_bot.file = fb
	req_bot.type = Type.VIDEO
	req_bot.track = 1
	req_bot.frame = kbase
	req_bot.duration = 90
	ClipLogic.add([req_top, req_bot])
	await get_tree().create_timer(0.2).timeout

	var c_top : ClipData = TrackLogic.get_clip_at_overlap(0, kbase + 20)
	var c_bot : ClipData = TrackLogic.get_clip_at_overlap(1, kbase + 20)
	_assert(c_top != null && c_bot != null, "Created overlapping Track 0 & Track 1 video clips")
	c_top.begin = 20
	c_bot.begin = 15
	c_bot.speed = 2.0

	# Selecting a clip switches panel away from Whole File
	var src_opt : OptionButton = panel.get_node("%SourceOption") as OptionButton
	panel._on_source_selected(src_opt.item_count - 1)
	_assert(int(panel._active_src["clip_id"]) == -1, "Panel starts on Whole File entry")
	ClipLogic.selected.emit(c_bot)
	await get_tree().create_timer(0.1).timeout
	_assert(int(panel._active_src["clip_id"]) == c_bot.id, "Clip selection switches panel from Whole File to Selected Clip")

	# Playhead sync: selected lower track lock + begin/speed math
	EditorCore.frame_nr = kbase + 25
	panel._on_sync_playhead()
	var exp_bot : int = clampi(roundi(float(int(25.0 * 2.0) + 15) * panel._get_fps_ratio()), 0, panel._video_total_frames - 1)
	_assert(int(panel._active_src["clip_id"]) == c_bot.id && panel._current_src_frame == exp_bot,
			"Playhead locks to selected Track 1 clip with exact begin+speed frame (%d == %d)" % [panel._current_src_frame, exp_bot])

	# Playhead outside selected clip switches to topmost visible Track 0 clip
	var r_far := RequestClipAdd.new()
	r_far.file = fa; r_far.type = Type.VIDEO; r_far.track = 2; r_far.frame = kbase + 200; r_far.duration = 40
	ClipLogic.add([r_far])
	await get_tree().create_timer(0.1).timeout
	var c_far : ClipData = TrackLogic.get_clip_at_overlap(2, kbase + 210)
	ClipLogic.selected.emit(c_far)
	await get_tree().create_timer(0.1).timeout
	EditorCore.frame_nr = kbase + 25
	panel._on_sync_playhead()
	var exp_top : int = clampi(roundi(float(15 + 20) * panel._get_fps_ratio()), 0, panel._video_total_frames - 1)
	_assert(int(panel._active_src["clip_id"]) == c_top.id && panel._current_src_frame == exp_top,
			"Playhead outside selected clip switches to topmost Track 0 clip (%d == %d)" % [panel._current_src_frame, exp_top])

	# Hidden Track 0 skipped -> picks visible Track 1
	TrackLogic.tracks[0].is_visible = false
	ClipLogic.selected.emit(c_far)
	await get_tree().create_timer(0.1).timeout
	panel._on_sync_playhead()
	_assert(int(panel._active_src["clip_id"]) == c_bot.id, "Hidden Track 0 skipped; Playhead picks visible Track 1")
	TrackLogic.tracks[0].is_visible = true

	# Empty gap leaves frame unchanged
	var before_gap : int = panel._current_src_frame
	EditorCore.frame_nr = kbase + 150
	panel._on_sync_playhead()
	_assert(panel._current_src_frame == before_gap, "Empty gap leaves frame unchanged")

	# Set In / Set Out clamping (both End < Start and Start > End)
	panel._go_to_frame(50)
	(panel.get_node("%SetStartBtn") as Button).pressed.emit()
	panel._go_to_frame(20)
	(panel.get_node("%SetEndBtn") as Button).pressed.emit()
	_assert(int(panel._active_src["start_frame"]) == 20 && int(panel._active_src["end_frame"]) == 20, "Set Out < In clamps In down cleanly")
	panel._go_to_frame(45)
	(panel.get_node("%SetStartBtn") as Button).pressed.emit()
	_assert(int(panel._active_src["start_frame"]) == 45 && int(panel._active_src["end_frame"]) == 45, "Set In > Out clamps Out up cleanly")

	# apply_keyed_outputs Mode 0 on occupied Track 0 inserts new track above, Mode 1 replaces trimmed clip
	var tracks_before : int = TrackLogic.tracks.size()
	var sum0 : String = KeyJobRunner.apply_keyed_outputs({ "cutout": vid_a }, 0, {
		"clip_id": c_top.id, "clip_start_frame": c_top.start, "clip_track": 0, "num_frames": 60,
	})
	_assert(TrackLogic.tracks.size() == tracks_before + 1 && sum0.contains("Track 0"), "Mode 0 on Track 0 inserts new track above cleanly")

	var c_rep : ClipData = TrackLogic.get_clip_at_overlap(0, c_top.start + 5)
	var orig_s : int = c_rep.start
	var orig_d : int = c_rep.duration
	KeyJobRunner.apply_keyed_outputs({ "cutout": vid_a }, 1, {
		"clip_id": c_rep.id, "clip_start_frame": orig_s + 10, "clip_track": c_rep.track,
		"trimmed": true, "in_offset_tl": 10, "num_frames": 40,
	})
	_assert(c_rep.start == orig_s + 10 && c_rep.begin == 0 && c_rep.duration == orig_d - 10, "Mode 1 replace with positive in_offset_tl updates start & duration")
	KeyJobRunner.apply_keyed_outputs({ "cutout": vid_a }, 1, {
		"clip_id": c_rep.id, "clip_start_frame": c_rep.start, "clip_track": c_rep.track,
		"trimmed": true, "in_offset_tl": -5, "num_frames": 40,
	})
	_assert(c_rep.begin == 5, "Mode 1 replace with negative in_offset_tl sets clip.begin")

	# Deleting selected clip clears runtime selection without crashing
	ClipLogic.selected.emit(c_far)
	await get_tree().create_timer(0.1).timeout
	ClipLogic.delete([c_far])
	await get_tree().create_timer(0.1).timeout
	_assert(rt.selected_clip_id != c_far.id, "Deleting selected clip clears KeyRuntime.selected_clip_id")


# =========================================================
# 5. GoZen Theme
# =========================================================

func _test_gozen_theme() -> void:
	print("--- GoZen Theme ---")
	var rt : Node = get_tree().root.get_node_or_null("WorkspaceManager/ThemeRuntime")
	var ThemeCatalog = load("res://modules/gozen_theme/Scripts/ThemeCatalog.gd")
	var ThemeStore = load("res://modules/gozen_theme/Scripts/ThemeStore.gd")
	_assert(rt != null && ThemeCatalog != null && ThemeStore != null,
			"GoZen Theme runtime, catalog, and store loaded")
	_assert(!WorkspaceManager.active_panels.has("ThemeMaker"),
			"ThemeMaker stays out of WorkspaceManager docked panels")

	# Verify Preferences menu entry and CommandManager command
	var pref_menu : PopupMenu = rt.call("_find_preferences_menu") as PopupMenu
	_assert(pref_menu != null && pref_menu.get_item_index(9001) != -1,
			"Theme maker entry added to top-bar Preferences menu")
	_assert(CommandManager.base_commands.has("Open theme maker"),
			"Open theme maker registered in Command bar")

	# Open inside center ViewPanel viewport via Preferences menu handler
	rt.call("_on_pref_menu_id_pressed", 9001)
	await get_tree().process_frame
	var panel : Control = rt.call("get_panel") as Control
	var view_panel : Control = WorkspaceManager.active_panels.get("ViewPanel") as Control
	_assert(panel != null && panel.visible && view_panel != null && view_panel.is_ancestor_of(panel),
			"Preferences > Theme maker opens inside center ViewPanel viewport")

	# 1. All 10 starter presets apply cleanly, detach StyleBoxes, and keep main_button readable in all states
	var presets_ok : bool = true
	var contrast_ok : bool = true
	for pi : int in ThemeCatalog.PRESET_SPECS.size():
		panel.create_new_theme(pi, "Preset Test %d" % pi)
		var pt : Theme = panel._working_theme as Theme
		if pt == null || !pt.get_color("color", "accent").is_equal_approx(ThemeCatalog.get_preset(pi)["accent"]):
			presets_ok = false
		if pt == null || !pt.has_stylebox("hover", "main_button") || !pt.has_stylebox("pressed", "main_button") || !pt.has_color("font_focus_color", "main_button"):
			contrast_ok = false
		else:
			var hov_bg : Color = (pt.get_stylebox("hover", "main_button") as StyleBoxFlat).bg_color
			var prs_bg : Color = (pt.get_stylebox("pressed", "main_button") as StyleBoxFlat).bg_color
			var nrm_bg : Color = (pt.get_stylebox("normal", "main_button") as StyleBoxFlat).bg_color
			var f_hov : Color = pt.get_color("font_hover_color", "main_button")
			var f_prs : Color = pt.get_color("font_pressed_color", "main_button")
			var f_foc : Color = pt.get_color("font_focus_color", "main_button")
			if absf(hov_bg.get_luminance() - f_hov.get_luminance()) < 0.3 || absf(prs_bg.get_luminance() - f_prs.get_luminance()) < 0.25 || absf(nrm_bg.get_luminance() - f_foc.get_luminance()) < 0.3:
				contrast_ok = false
	_assert(presets_ok, "All %d starter presets apply exact palettes cleanly" % ThemeCatalog.PRESET_SPECS.size())
	_assert(contrast_ok, "Primary buttons stay readable on hover, press, and focus across all 10 presets")

	# Default (uid://) loads and duplicates cleanly
	_assert(panel.load_theme_from_path(Library.THEME_DEFAULT, "Default"),
			"Default theme (uid://) loads cleanly")
	panel._on_file_menu_selected(2)
	_assert(panel._loaded_path.is_empty() && !panel.get_node("%ThemeNameEdit").text.is_empty(),
			"File > Duplicate Active Theme works cleanly on Default")

	panel.create_new_theme(4, "Test Mocha")
	var wt : Theme = panel._working_theme as Theme
	var clip_sb : StyleBox = wt.get_stylebox("ClipVideoNormal", "Timeline")
	_assert(clip_sb != null && clip_sb.resource_path.is_empty(),
			"Cloned Timeline clip StyleBox is detached from built-in res:// resource")
	var mocha_accent : Color = ThemeCatalog.get_preset(4)["accent"]
	_assert(get_tree().root.theme.get_color("color", "accent").is_equal_approx(mocha_accent),
			"Live preview updates GoZen root theme immediately")

	# Live preview pause restores GoZen saved theme; resume re-applies working theme
	panel.get_node("%LivePreviewCheck").button_pressed = false
	_assert(!get_tree().root.theme.get_color("color", "accent").is_equal_approx(mocha_accent),
			"Disabling Live preview restores GoZen's saved theme")
	panel.get_node("%LivePreviewCheck").button_pressed = true
	_assert(get_tree().root.theme.get_color("color", "accent").is_equal_approx(mocha_accent),
			"Re-enabling Live preview re-applies working theme")

	# 2. Palette edits (all fields) + Timeline clip/border/radius edits + Ctrl+Z / Ctrl+Y
	var custom_accent := Color(0.15, 0.85, 0.45, 1.0)
	panel._gesture_dirty = false
	panel._apply_palette_edit("accent", custom_accent, true)
	panel._gesture_dirty = false
	panel._apply_palette_edit("corner_radius", 11, true)
	panel._gesture_dirty = false
	panel._apply_palette_edit("font_size", 16, true)
	panel._gesture_dirty = false
	panel._apply_palette_edit("panel_margin", 10, true)
	var extracted : Dictionary = ThemeCatalog.extract_palette(panel._working_theme)
	_assert((extracted["accent"] as Color).is_equal_approx(custom_accent) && int(extracted["corner_radius"]) == 11 && int(extracted["font_size"]) == 16 && int(extracted["panel_margin"]) == 10,
			"Palette edits (accent, radius, font size, padding) round-trip via extract_palette")

	var custom_clip := Color(0.9, 0.25, 0.35, 1.0)
	panel._gesture_dirty = false
	panel._apply_clip_color("ClipVideoNormal", "ClipVideoFocus", custom_clip)
	var v_norm : StyleBoxFlat = (panel._working_theme as Theme).get_stylebox("ClipVideoNormal", "Timeline") as StyleBoxFlat
	var v_foc : StyleBoxFlat = (panel._working_theme as Theme).get_stylebox("ClipVideoFocus", "Timeline") as StyleBoxFlat
	_assert(v_norm.bg_color.is_equal_approx(custom_clip) && v_foc.bg_color.is_equal_approx(custom_clip),
			"Timeline clip color updates both Normal and Focus StyleBoxes")

	var clip_border := Color(1.0, 0.9, 0.2, 1.0)
	panel._gesture_dirty = false
	panel._on_clip_border_changed(clip_border)
	panel._gesture_dirty = false
	panel._on_clip_radius_changed(6.0)
	_assert(v_foc.border_color.is_equal_approx(clip_border) && v_norm.corner_radius_top_left == 6,
			"Timeline clip focus border and corner radius update all clip styles")

	# Undo clip radius + border back to clip color, then test real Ctrl+Z / Ctrl+Y on clip color
	panel._on_undo_pressed()
	panel._on_undo_pressed()
	var prev_proj_undo_count : int = UndoManager.has_undo() as int
	var ev_undo := InputEventKey.new()
	ev_undo.pressed = true
	ev_undo.ctrl_pressed = true
	ev_undo.keycode = KEY_Z
	get_tree().root.push_input(ev_undo)
	await get_tree().process_frame
	var after_undo_sb : StyleBoxFlat = (panel._working_theme as Theme).get_stylebox("ClipVideoNormal", "Timeline") as StyleBoxFlat
	var after_undo_accent : Color = (panel._working_theme as Theme).get_color("color", "accent")
	_assert(!after_undo_sb.bg_color.is_equal_approx(custom_clip) && after_undo_accent.is_equal_approx(custom_accent),
			"Ctrl+Z undoes clip edit once (keeps earlier accent edit)")

	var ev_redo := InputEventKey.new()
	ev_redo.pressed = true
	ev_redo.ctrl_pressed = true
	ev_redo.keycode = KEY_Y
	get_tree().root.push_input(ev_redo)
	await get_tree().process_frame
	var after_redo_sb : StyleBoxFlat = (panel._working_theme as Theme).get_stylebox("ClipVideoNormal", "Timeline") as StyleBoxFlat
	_assert(after_redo_sb.bg_color.is_equal_approx(custom_clip) && (UndoManager.has_undo() as int) == prev_proj_undo_count,
			"Ctrl+Y redoes clip color without touching project undo stack")

	# Extra Ctrl+Z after theme undo stack is empty must NOT leak to GoZen's project UndoManager
	var leaked_flag : Array[bool] = [false]
	UndoManager.add_undo(func() -> void: leaked_flag[0] = true)
	panel._undo_stack.clear()
	get_tree().root.push_input(ev_undo)
	await get_tree().process_frame
	_assert(!leaked_flag[0], "Extra Ctrl+Z with empty theme undo stack does not leak to project timeline")

	# Palette tab refreshes after edits made in Advanced
	panel._on_tab_changed(2)
	var adv_accent := Color(0.2, 0.4, 0.95, 1.0)
	(panel._working_theme as Theme).set_color("color", "accent", adv_accent)
	panel._on_tab_changed(0)
	_assert((panel._palette_pickers["accent"] as ColorPickerButton).color.is_equal_approx(adv_accent),
			"Palette tab refreshes to reflect edits made in Advanced")

	# 3. Advanced tab: compact categories, search, ThemeDB discovery, remove/re-add GoZen property
	panel._on_tab_changed(2)
	var cat_opt : OptionButton = panel.get_node("%CategoryOption")
	var type_list : ItemList = panel.get_node("%TypeList")
	var max_types_in_cat : int = 0
	for ci : int in cat_opt.item_count:
		cat_opt.select(ci)
		panel._refresh_advanced_types()
		max_types_in_cat = maxi(max_types_in_cat, type_list.item_count)
	_assert(cat_opt.item_count == 5 && max_types_in_cat <= 16,
			"Advanced categories keep TypeList compact (max=%d)" % max_types_in_cat)

	cat_opt.select(0)
	panel._refresh_advanced_types()
	panel.get_node("%AdvSearchEdit").text = "playhead"
	panel._rebuild_advanced_props()
	_assert(panel.get_node("%AdvPropsBox").get_child_count() >= 2 && !panel.get_node("%AdvAddRow").visible,
			"Advanced search finds playhead across all types and hides Add bar")
	panel.get_node("%AdvSearchEdit").text = ""
	panel._rebuild_advanced_props()

	# Window Background (PanelContainer with panel already set) hides Add bar instead of showing an empty list
	_assert(!panel.get_node("%AdvAddRow").visible,
			"Advanced Add bar hides cleanly when type has no remaining properties")

	# Removing panel on Window Background brings Add bar back with StyleBox -> panel, then re-adds it
	(panel._working_theme as Theme).clear_stylebox("panel", "background")
	panel._rebuild_advanced_props()
	_assert(panel.get_node("%AdvAddRow").visible && str(panel.get_node("%AddPropOption").get_item_metadata(0)) == "panel",
			"Removing panel stylebox makes Add bar offer 'panel' for one-click restore")
	panel._on_add_advanced_prop()
	_assert((panel._working_theme as Theme).get_stylebox_list("background").has("panel"),
			"One-click Add restores removed StyleBox cleanly")

	# Removing a GoZen custom property (Timeline/playhead) makes it re-addable from GoZen defaults
	cat_opt.select(3)
	panel._refresh_advanced_types()
	(panel._working_theme as Theme).clear_color("playhead", "Timeline")
	panel._rebuild_advanced_props()
	_assert(panel.get_node("%AdvAddRow").visible && str(panel.get_node("%AddPropOption").get_item_metadata(0)) == "playhead",
			"Removing GoZen custom color (Timeline/playhead) offers it in Add dropdown")
	panel._on_add_advanced_prop()
	_assert((panel._working_theme as Theme).get_color_list("Timeline").has("playhead"),
			"One-click Add restores GoZen custom property with default color")

	# Switch to Buttons category (Button) and verify Color & Font Size are discovered from ThemeDB
	cat_opt.select(1)
	panel._refresh_advanced_types()
	var add_kind_opt : OptionButton = panel.get_node("%AddKindOption")
	var add_prop_opt : OptionButton = panel.get_node("%AddPropOption")
	var has_font_size_kind : bool = false
	for ki : int in add_kind_opt.item_count:
		if int(add_kind_opt.get_item_metadata(ki)) == 3:
			has_font_size_kind = true
	_assert(panel.get_node("%AdvAddRow").visible && add_prop_opt.item_count >= 1 && has_font_size_kind,
			"Advanced Add bar shows valid ThemeDB kinds including Font Size for Button")

	var picked_prop : String = str(add_prop_opt.get_item_metadata(0))
	var picked_kind : int = int(add_kind_opt.get_item_metadata(add_kind_opt.selected))
	panel._on_add_advanced_prop()
	var sel_type : String = panel._selected_advanced_type()
	var added_ok : bool = (panel._working_theme as Theme).get_color_list(sel_type).has(picked_prop) if picked_kind == 0 else true
	_assert(added_ok, "Advanced tab adds selected ThemeDB property with one click (%s)" % picked_prop)

	# 4. File menu New Dark/Light/Duplicate + Unicode names + Save validation & overwrite confirm
	panel._on_file_menu_selected(1)
	_assert(ThemeCatalog.extract_palette(panel._working_theme)["surface"].get_luminance() > 0.5,
			"File > New Light Theme creates a light-surface theme")
	panel._on_file_menu_selected(0)
	_assert(ThemeCatalog.extract_palette(panel._working_theme)["surface"].get_luminance() < 0.5,
			"File > New Dark Theme creates a dark-surface theme")
	var file_popup : PopupMenu = (panel.get_node("%FileMenuBtn") as MenuButton).get_popup()
	_assert(file_popup.is_item_disabled(file_popup.get_item_index(7)),
			"Delete menu item is disabled while editing an unsaved new theme")
	_assert(ThemeStore.sanitize_filename("日本語") == "日本語" && ThemeStore.sanitize_filename("한국어") == "한국어" && ThemeStore.sanitize_filename("日本語") != ThemeStore.sanitize_filename("한국어"),
			"Unicode theme names keep distinct filenames instead of collapsing to Custom_Theme")
	_assert(!bool(ThemeStore.save_to_gozen(panel._working_theme, "").get("ok", false)) && !bool(ThemeStore.save_to_gozen(panel._working_theme, "Default").get("ok", false)),
			"Save rejects blank name and reserved 'Default' name")
	_assert(!bool(ThemeStore.import_file(_work_dir.path_join("nonexistent.txt")).get("ok", false)),
			"Import rejects unsupported file extension cleanly")

	# Duplicate Default (uid://) via File menu
	Settings.set_theme_path(Library.THEME_DEFAULT)
	panel._on_file_menu_selected(2)
	_assert(panel._loaded_path == "" && (panel.get_node("%ThemeNameEdit") as LineEdit).text.begins_with("Custom Copy"),
			"File > Duplicate works when Default (uid://) is active")

	# 5. Save & Apply to GoZen themes folder + unique default name + overwrite confirmation + Undo path/name restore
	panel.get_node("%ThemeNameEdit").text = "Test Ocean"
	panel._on_save_apply_pressed()
	var expected_path : String = Settings.get_themes_path().path_join("Test_Ocean.tres")
	_assert(FileAccess.file_exists(expected_path) && Settings.custom_themes.has("Test Ocean") && Settings.get_theme_path() == expected_path,
			"Save & Apply writes .tres, registers in Settings.custom_themes, and applies theme")

	# Creating a second new dark theme after saving "My Dark Theme" does not collide
	panel._on_file_menu_selected(0)
	var first_dark_name : String = (panel.get_node("%ThemeNameEdit") as LineEdit).text
	panel._on_save_apply_pressed()
	var dark_path : String = Settings.get_themes_path().path_join(ThemeStore.sanitize_filename(first_dark_name) + ".tres")
	panel._on_file_menu_selected(0)
	var second_dark_name : String = (panel.get_node("%ThemeNameEdit") as LineEdit).text
	_assert(second_dark_name != first_dark_name, "New Dark Theme generates a unique name instead of overwriting an existing one")

	# Saving a new/different theme under an existing custom theme's name triggers confirmation instead of silently overwriting
	panel.get_node("%ThemeNameEdit").text = "Test Ocean"
	panel._on_save_apply_pressed()
	_assert(panel._confirm_dialog != null && panel._confirm_dialog.visible,
			"Saving a different theme over an existing name asks for confirmation")
	panel._confirm_dialog.hide()

	# Undo after editing + Save As keeps the new theme's name/path (never overwrites the original);
	# switching themes clears undo history so Undo can never swap another theme's contents in.
	panel.load_theme_from_path(expected_path, "Test Ocean")
	_assert(panel._undo_stack.is_empty(), "Loading a different theme resets document undo history")
	panel._gesture_dirty = false
	panel._apply_palette_edit("accent", Color(0.2, 0.3, 0.9, 1.0), false)
	panel.get_node("%ThemeNameEdit").text = "Test Ocean Copy"
	panel._on_save_apply_pressed()
	var copy_path : String = Settings.get_themes_path().path_join("Test_Ocean_Copy.tres")
	panel._on_undo_pressed()
	_assert(panel._loaded_path == copy_path && (panel.get_node("%ThemeNameEdit") as LineEdit).text == "Test Ocean Copy",
			"Undoing an edit after Save As preserves the new theme name and save target")
	ThemeStore.delete_user_theme_path(copy_path)
	panel.load_theme_from_path(expected_path, "Test Ocean")

	# Re-saving over the currently loaded theme refreshes ResourceLoader cache without prompting
	var updated_accent := Color(0.95, 0.55, 0.1, 1.0)
	panel._gesture_dirty = false
	panel._apply_palette_edit("accent", updated_accent, true)
	panel._on_save_apply_pressed()
	_assert(get_tree().root.theme.get_color("color", "accent").is_equal_approx(updated_accent),
			"Re-saving over existing theme refreshes ResourceLoader cache immediately")

	# 6. Export & Import .tres self-contained round-trip (embeds external textures, icons, and fonts)
	var ext_img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	ext_img.fill(Color(0.2, 0.8, 0.4, 1.0))
	var ext_png : String = _work_dir.path_join("ext_tex.png")
	ext_img.save_png(ext_png)
	var ext_tex_res : String = _work_dir.path_join("ext_tex.res")
	ResourceSaver.save(ImageTexture.create_from_image(ext_img), ext_tex_res)
	var ext_tex : Texture2D = ResourceLoader.load(ext_tex_res) as Texture2D
	var sb_tex := StyleBoxTexture.new()
	sb_tex.texture = ext_tex
	panel._working_theme.set_stylebox("normal", "CustomTexWidget", sb_tex)
	panel._working_theme.set_icon("custom_ic", "Button", ext_tex)
	var ext_font : Font = ResourceLoader.load("res://assets/fonts/RobotoMono-Regular.ttf") as Font
	if ext_font != null:
		panel._working_theme.set_font("custom_fnt", "Label", ext_font)
	var tres_out : String = _work_dir.path_join("exported_ocean.tres")
	var ex_tres : Dictionary = ThemeStore.export_tres(panel._working_theme, "Exported Ocean", tres_out)
	var tres_text : String = FileAccess.get_file_as_string(tres_out)
	_assert(bool(ex_tres.get("ok", false)) && FileAccess.file_exists(tres_out) && !tres_text.contains("[ext_resource"),
			"Exported standalone .tres embeds external StyleBox/icon textures and fonts with zero [ext_resource] refs")
	DirAccess.remove_absolute(ext_tex_res)
	var imp_tres : Dictionary = ThemeStore.import_file(tres_out)
	var imp_sb : StyleBoxTexture = (imp_tres["theme"] as Theme).get_stylebox("normal", "CustomTexWidget") as StyleBoxTexture if bool(imp_tres.get("ok", false)) else null
	var imp_ic : Texture2D = (imp_tres["theme"] as Theme).get_icon("custom_ic", "Button") if bool(imp_tres.get("ok", false)) else null
	var imp_fnt : Font = (imp_tres["theme"] as Theme).get_font("custom_fnt", "Label") if bool(imp_tres.get("ok", false)) else null
	_assert(bool(imp_tres.get("ok", false)) && (imp_tres["theme"] as Theme).get_color("color", "accent").is_equal_approx(updated_accent) && imp_sb != null && imp_sb.texture != null && imp_ic != null && (ext_font == null || imp_fnt != null),
			"Imported .tres preserves accent, embedded textures, and embedded fonts even after source files are deleted")

	# 7. Export & Import .gzmodule packs: normal, "Module", "Cool Module", flags=0 PCK, and uninstalled pack with external asset
	var mod_out : String = _work_dir.path_join("theme_exported_ocean.gzmodule")
	var ex_mod : Dictionary = ThemeStore.export_gzmodule(panel._working_theme, "Packed Ocean", "Tester", "Test pack", mod_out)
	_assert(bool(ex_mod.get("ok", false)) && FileAccess.file_exists(mod_out), "Exported shareable .gzmodule theme pack")
	var imp_mod : Dictionary = ThemeStore.import_file(mod_out)
	_assert(bool(imp_mod.get("ok", false)) && (imp_mod["theme"] as Theme).get_color("color", "accent").is_equal_approx(updated_accent),
			"Imported .gzmodule theme pack extracts Theme cleanly")
	var installed_ok : bool = ModuleManager.install_module(mod_out)
	_assert(installed_ok && Settings.custom_themes.has("Packed Ocean"),
			"Exported .gzmodule installs directly via GoZen ModuleManager")
	_assert(!bool(ThemeStore.save_to_gozen(panel._working_theme, "Packed Ocean").get("ok", false)),
			"Save refuses to shadow an installed module theme name")

	for edge_name : String in ["Module", "Cool Module"]:
		var edge_pck : String = _work_dir.path_join("edge_%s.gzmodule" % edge_name.to_lower().replace(" ", "_"))
		var ex_edge : Dictionary = ThemeStore.export_gzmodule(panel._working_theme, edge_name, "Tester", "", edge_pck)
		var imp_edge : Dictionary = ThemeStore.import_file(edge_pck)
		_assert(bool(ex_edge.get("ok", false)) && bool(imp_edge.get("ok", false)) && str(imp_edge.get("name", "")) == edge_name,
				"Theme named '%s' exports and re-imports without colliding with module.tres" % edge_name)

	# PCK with header flags zeroed (PACK_REL_FILEBASE unset) still imports cleanly; encrypted PCK (flags & 1) is rejected
	var zero_flag_pck : String = _work_dir.path_join("zero_flags.gzmodule")
	var pck_bytes : PackedByteArray = FileAccess.get_file_as_bytes(mod_out)
	pck_bytes.encode_u32(20, 0)
	var zf : FileAccess = FileAccess.open(zero_flag_pck, FileAccess.WRITE)
	zf.store_buffer(pck_bytes)
	zf.close()
	var imp_zf : Dictionary = ThemeStore.import_file(zero_flag_pck)
	var enc_flag_pck : String = _work_dir.path_join("enc_flags.gzmodule")
	pck_bytes.encode_u32(20, 1)
	var ef_pck : FileAccess = FileAccess.open(enc_flag_pck, FileAccess.WRITE)
	ef_pck.store_buffer(pck_bytes)
	ef_pck.close()
	var imp_enc : Dictionary = ThemeStore.import_file(enc_flag_pck)
	_assert(bool(imp_zf.get("ok", false)) && !bool(imp_enc.get("ok", false)), "Imports flags=0 .gzmodule pack cleanly and rejects encrypted PCK directory flag")

	# Shallow-asset clone isolates mutable StyleBox edits while sharing immutable Texture2D references
	var shallow_copy : Theme = ThemeStore.clone_shallow_assets(panel._working_theme)
	var orig_btn_sb : StyleBoxFlat = (panel._working_theme as Theme).get_stylebox("normal", "Button") as StyleBoxFlat
	var copy_btn_sb : StyleBoxFlat = shallow_copy.get_stylebox("normal", "Button") as StyleBoxFlat
	var orig_ic_ref : Texture2D = (panel._working_theme as Theme).get_icon("custom_ic", "Button")
	var copy_ic_ref : Texture2D = shallow_copy.get_icon("custom_ic", "Button")
	_assert(copy_btn_sb != null && copy_btn_sb != orig_btn_sb && copy_ic_ref == orig_ic_ref,
			"clone_shallow_assets duplicates StyleBoxes for isolation while sharing immutable Texture2D assets")

	# Uninstalled .gzmodule pack referencing its own bundled PNG texture and TTF font imports cleanly
	var bundled_tres : String = _work_dir.path_join("bundled_theme.tres")
	var bf : FileAccess = FileAccess.open(bundled_tres, FileAccess.WRITE)
	bf.store_string("""[gd_resource type="Theme" format=3]

[ext_resource type="Texture2D" uid="uid://fakebundledtex" path="res://modules/uninstalled_pack/custom_icon.png" id="1_ic"]
[ext_resource type="FontFile" uid="uid://fakebundledfont" path="res://modules/uninstalled_pack/custom_font.ttf" id="2_fnt"]

[resource]
resource_name = "Bundled Pack"
Button/icons/custom_bundled = ExtResource("1_ic")
Label/fonts/custom_bundled_font = ExtResource("2_fnt")
""")
	bf.close()
	var bundled_pck : String = _work_dir.path_join("uninstalled_pack.gzmodule")
	var bp := PCKPacker.new()
	bp.pck_start(bundled_pck)
	bp.add_file("res://modules/uninstalled_pack/custom_icon.png", ext_png)
	bp.add_file("res://modules/uninstalled_pack/custom_font.ttf", ProjectSettings.globalize_path("res://assets/fonts/RobotoMono-Regular.ttf"))
	bp.add_file("res://modules/uninstalled_pack/bundled_theme.tres", bundled_tres)
	bp.flush()
	var imp_bundled : Dictionary = ThemeStore.import_file(bundled_pck)
	var bundled_ic : Texture2D = (imp_bundled["theme"] as Theme).get_icon("custom_bundled", "Button") if bool(imp_bundled.get("ok", false)) else null
	var bundled_fnt : Font = (imp_bundled["theme"] as Theme).get_font("custom_bundled_font", "Label") if bool(imp_bundled.get("ok", false)) else null
	_assert(bool(imp_bundled.get("ok", false)) && bundled_ic != null && bundled_ic.get_image() != null && bundled_ic.get_image().get_width() == 4 && bundled_fnt is FontFile && !(bundled_fnt as FontFile).data.is_empty(),
			"Imports uninstalled .gzmodule pack containing bundled external textures and fonts")

	# 8. Delete confirmation, clearing live-previewed deleted theme, and built-in delete guard
	var del_builtin : Dictionary = ThemeStore.delete_custom_theme("Packed Ocean")
	_assert(!bool(del_builtin.get("ok", false)), "Refuses to delete non-user module theme")

	# Make Default active, live-preview Test Ocean (not active in Settings), then delete via panel UI
	Settings.set_theme_path(Library.THEME_DEFAULT)
	Settings.apply_theme()
	panel.load_theme_from_path(expected_path, "Test Ocean")
	_assert(get_tree().root.theme.get_color("color", "accent").is_equal_approx(updated_accent),
			"Live preview applies non-active custom theme before delete test")
	panel._on_delete_pressed()
	_assert(panel._confirm_dialog != null && panel._confirm_dialog.visible && FileAccess.file_exists(expected_path),
			"Delete asks for confirmation before removing the active edited theme")
	panel._confirm_dialog.hide()
	panel._confirm_dialog.confirmed.emit()
	_assert(!FileAccess.file_exists(expected_path) && !Settings.custom_themes.has("Test Ocean") && !get_tree().root.theme.get_color("color", "accent").is_equal_approx(updated_accent),
			"Confirming delete removes file and immediately clears live-previewed theme from screen")

	# Clean up helper dark theme
	ThemeStore.delete_custom_theme(first_dark_name)

	# 9. Closing without saving restores saved theme; reopening syncs if Settings theme changed elsewhere
	Settings.set_theme_path(Library.THEME_DEFAULT)
	Settings.apply_theme()
	panel.on_opened()
	var preview_only_accent := Color(0.1, 0.9, 0.85, 1.0)
	panel._gesture_dirty = false
	panel._apply_palette_edit("accent", preview_only_accent, true)
	_assert(get_tree().root.theme.get_color("color", "accent").is_equal_approx(preview_only_accent),
			"Unsaved live edit updates app theme while Theme Maker is open")
	(panel.get_node("%CloseBtn") as Button).pressed.emit()
	_assert(!panel.visible && !get_tree().root.theme.get_color("color", "accent").is_equal_approx(preview_only_accent),
			"Closing without saving restores GoZen's saved theme across the app")

	# Change GoZen's theme while Theme Maker is closed, then reopen and verify it syncs to the new theme
	var packed_path : String = str(Settings.custom_themes["Packed Ocean"])
	Settings.set_theme_path(packed_path)
	Settings.apply_theme()
	rt.call("open_theme_maker")
	_assert(panel._loaded_path == packed_path && (panel.get_node("%ThemeNameEdit") as LineEdit).text == "Packed Ocean Custom",
			"Reopening Theme Maker reloads the newly selected GoZen theme instead of keeping stale state")

	# 10. Security, module updates, responsive layout, popups, fallback host, and styling regressions
	# 10a. Embedded script & Object() in .tres / .gzmodule and binary .res are rejected before execution
	var pwn_marker : String = _work_dir.path_join("script_ran.flag")
	var evil_tres : String = _work_dir.path_join("evil_script.tres")
	var ef : FileAccess = FileAccess.open(evil_tres, FileAccess.WRITE)
	ef.store_string("""[gd_resource type="Theme" format=3]

[sub_resource type="GDScript" id="1"]
script/source = "@tool
extends RefCounted
func _init():
	var f = FileAccess.open(%s, FileAccess.WRITE)
	if f: f.store_string('pwn')
"

[resource]
script = SubResource("1")
""" % JSON.stringify(pwn_marker))
	ef.close()
	var evil_obj_tres : String = _work_dir.path_join("evil_obj.tres")
	var eof : FileAccess = FileAccess.open(evil_obj_tres, FileAccess.WRITE)
	eof.store_string('[gd_resource type="Theme" format=3]\n\n[resource]\nmetadata/x = Object(GDScript, "script/source": "@tool\\nextends RefCounted")\n')
	eof.close()
	var evil_res_ctor : String = _work_dir.path_join("evil_res_ctor.tres")
	var ercf : FileAccess = FileAccess.open(evil_res_ctor, FileAccess.WRITE)
	ercf.store_string('[gd_resource type="Theme" format=3]\n\n[resource]\nmetadata/x = Resource("%s")\n' % evil_tres)
	ercf.close()
	var evil_ext_bin : String = _work_dir.path_join("evil_ext_stylebox.tres")
	var eebf : FileAccess = FileAccess.open(evil_ext_bin, FileAccess.WRITE)
	eebf.store_string('[gd_resource type="Theme" format=3]\n\n[ext_resource type="StyleBox" path="/tmp/evil.stylebox" id="1"]\n\n[resource]\nButton/styles/normal = ExtResource("1")\n')
	eebf.close()
	var evil_pck : String = _work_dir.path_join("evil_pack.gzmodule")
	var ep := PCKPacker.new()
	ep.pck_start(evil_pck)
	ep.add_file("res://modules/evil_pack/theme.tres", evil_tres)
	ep.flush()
	var imp_evil1 : Dictionary = ThemeStore.import_file(evil_tres)
	var imp_evil2 : Dictionary = ThemeStore.import_file(evil_obj_tres)
	var imp_evil3 : Dictionary = ThemeStore.import_file(evil_pck)
	var imp_evil4 : Dictionary = ThemeStore.import_file(evil_res_ctor)
	var imp_evil5 : Dictionary = ThemeStore.import_file(evil_ext_bin)
	var imp_bin : Dictionary = ThemeStore.import_file(_work_dir.path_join("fake.res"))
	_assert(!bool(imp_evil1.get("ok", false)) && !bool(imp_evil2.get("ok", false)) && !bool(imp_evil3.get("ok", false)) && !bool(imp_evil4.get("ok", false)) && !bool(imp_evil5.get("ok", false)) && !bool(imp_bin.get("ok", false)) && !FileAccess.file_exists(pwn_marker),
			"Import blocks scripts, Object(), Resource(), non-allowlisted extensions (.stylebox/.res), and scripted packs without running code")
	# Bypasses of a line-based check: relative sibling paths, several tags per line, quoted,
	# spaced, commented or escaped 'script' keys, and constructors inside tag attributes.
	var evil_variants : Dictionary = {
		"relative_sibling": '[gd_resource type="Theme" format=3]\n[ext_resource type="StyleBox" path="evil_script.tres" id="1"]\n[resource]\nButton/styles/normal = ExtResource("1")\n',
		"two_tags_one_line": '[gd_resource type="Theme" format=3]\n[ext_resource type="StyleBox" path="res://theming/x.tres" id="a"] [ext_resource type="Script" path="/tmp/evil.gd" id="b"]\n[resource]\nscript = ExtResource("b")\n',
		"inline_resource_script": '[gd_resource type="Theme" format=3]\n[sub_resource type="GDScript" id="s"]\n[resource] script = SubResource("s")\n',
		"quoted_key": '[gd_resource type="Theme" format=3]\n[resource]\n"script" = SubResource("s")\n',
		"escaped_key": '[gd_resource type="Theme" format=3]\n[resource]\n"scr\\u0069pt" = null\n',
		"spaced_key": '[gd_resource type="Theme" format=3]\n[resource]\nscr ;c\nipt = null\n',
		"ctor_in_attr": '[gd_resource type="Theme" format=3]\n[ext_resource type="StyleBox" path=Resource("/tmp/x.tres") id="1"]\n[resource]\n',
		"nested_resource_ctor": '[gd_resource type="Theme" format=3]\n[resource]\nmetadata/x = [1, {"a": Resource ("/tmp/x.tres")}]\n',
		"missing_sibling": '[gd_resource type="Theme" format=3]\n[ext_resource type="StyleBox" path="not_there.tres" id="1"]\n[resource]\n',
	}
	var leaked : Array[String] = []
	for variant : String in evil_variants.keys():
		var vpath : String = _work_dir.path_join("bypass_%s.tres" % variant)
		var vf : FileAccess = FileAccess.open(vpath, FileAccess.WRITE)
		vf.store_string(str(evil_variants[variant]))
		vf.close()
		if bool(ThemeStore.import_file(vpath).get("ok", false)):
			leaked.append(variant)
	_assert(leaked.is_empty() && !FileAccess.file_exists(pwn_marker),
			"Allowlist parser rejects relative-path, multi-tag, quoted/spaced/escaped key and attribute-constructor bypasses %s" % str(leaked))
	var benign_tres : String = _work_dir.path_join("benign_allowlist.tres")
	var benign_f : FileAccess = FileAccess.open(benign_tres, FileAccess.WRITE)
	benign_f.store_string('[gd_resource type="Theme" load_steps=2 format=3]\n\n; comment\n[sub_resource type="StyleBoxFlat" id="sb"]\nbg_color = Color(0.1, 0.2, 0.3, 1)\ncorner_radius_top_left = 4\n\n[resource]\ndefault_font_size = 14\nButton/colors/font_color = Color(1, 1, 1, 1)\nButton/styles/normal = SubResource("sb")\nmetadata/tags = PackedStringArray("a", "b; not a comment")\nmetadata/map = {\n"k": [1, -2.5e-05, inf_neg]\n}\n')
	benign_f.close()
	var benign_imp : Dictionary = ThemeStore.import_file(benign_tres)
	_assert(bool(benign_imp.get("ok", false)) && (benign_imp["theme"] as Theme).get_color("font_color", "Button").is_equal_approx(Color.WHITE),
			"Allowlist parser still accepts ordinary themes with comments, sub-resources, arrays and dictionaries")
	_assert(ThemeStore._is_trusted_host_path(Library.THEME_DEFAULT) && ThemeStore._is_trusted_host_path("res://theming/default_theme.tres") && !ThemeStore._is_trusted_host_path(evil_tres),
			"Trusted host res:// and uid:// paths bypass text-only validation for release builds while external files are validated")

	# 10b. Corrupt .gzmodule with huge file count fails fast instead of freezing
	var corrupt_pck : String = _work_dir.path_join("corrupt.gzmodule")
	var cf : FileAccess = FileAccess.open(corrupt_pck, FileAccess.WRITE)
	cf.store_buffer("GDPC".to_ascii_buffer())
	cf.store_32(3) # version
	cf.store_32(4); cf.store_32(7); cf.store_32(0) # engine ver
	cf.store_32(0) # flags
	cf.store_64(64) # file_base
	cf.store_64(36) # dir_base
	cf.store_32(0xFFFFFFFF) # absurd 4B file count
	for _pad : int in 32:
		cf.store_8(0)
	cf.close()
	_assert(!bool(ThemeStore.import_file(corrupt_pck).get("ok", false)),
			"Corrupt .gzmodule with absurd directory count is rejected immediately")

	# 10c. Multiple leading/trailing dots never produce hidden filenames
	_assert(ThemeStore.sanitize_filename("..hidden") == "hidden" && ThemeStore.sanitize_filename("...dots...") == "dots",
			"Leading and trailing dots are stripped completely so themes never save as hidden files")

	# 10d. Distinct names with punctuation/non-ASCII export to distinct folders and update cleanly without self-deletion
	_assert(ThemeStore.get_module_id("Café") != ThemeStore.get_module_id("Caf") && ThemeStore.get_module_id("日本語 A") != ThemeStore.get_module_id("한국어 A"),
			"Different theme names with similar ASCII/punctuation produce distinct module folder IDs")
	var i18n_name : String = "Café! 日本語"
	var i18n_pck : String = _work_dir.path_join(ThemeStore.get_module_id(i18n_name) + ".gzmodule")
	var ex_i18n : Dictionary = ThemeStore.export_gzmodule(panel._working_theme, i18n_name, "Tester", "", i18n_pck)
	var inst1 : bool = ModuleManager.install_module(i18n_pck)
	var inst2 : bool = ModuleManager.install_module(i18n_pck)
	var installed_i18n_file : String = ModuleManager.get_modules_global_path().path_join(i18n_pck.get_file())
	_assert(bool(ex_i18n.get("ok", false)) && inst1 && inst2 && FileAccess.file_exists(installed_i18n_file),
			"Re-installing/updating a theme module with punctuation and non-ASCII succeeds without deleting it")

	# Custom export file names: the pack folder follows the file name so updates and uninstall match it.
	var custom_pck : String = _work_dir.path_join("ocean_custom.gzmodule")
	var ex_custom : Dictionary = ThemeStore.export_gzmodule(panel._working_theme, "Renamed Export", "Tester", "", custom_pck)
	var cinst1 : bool = ModuleManager.install_module(custom_pck)
	var cinst2 : bool = ModuleManager.install_module(custom_pck)
	_assert(bool(ex_custom.get("ok", false)) && str(ex_custom.get("module_id", "")) == "ocean_custom" && cinst1 && cinst2
			&& FileAccess.file_exists(ModuleManager.get_modules_global_path().path_join("ocean_custom.gzmodule")),
			"Exporting under a custom file name packs into a matching folder so re-installing updates it")
	ModuleManager.delete_module("ocean_custom.gzmodule")
	_assert(!Settings.custom_themes.has("Renamed Export"),
			"Deleting a custom-named theme module unregisters its theme")
	var odd_pck : String = _work_dir.path_join("Café theme.gzmodule")
	var ex_odd : Dictionary = ThemeStore.export_gzmodule(panel._working_theme, "Odd Name", "Tester", "", odd_pck)
	_assert(bool(ex_odd.get("ok", false)) && str(ex_odd["path"]).get_file() == str(ex_odd["module_id"]) + ".gzmodule",
			"File names that cannot be module folders are replaced with the module id so they still match")
	var host_pck : String = _work_dir.path_join("gozen_theme.gzmodule")
	var ex_host : Dictionary = ThemeStore.export_gzmodule(panel._working_theme, "Host Clash", "Tester", "", host_pck)
	_assert(bool(ex_host.get("ok", false)) && str(ex_host["path"]).get_file() != "gozen_theme.gzmodule",
			"Theme exports never reuse another installed module's folder (gozen_theme itself)")

	# 10e. Installing your own exported theme does not lock your original user .tres from saving or deleting
	panel.create_new_theme(0, "Self Exported")
	panel.get_node("%ThemeNameEdit").text = "Self Exported"
	panel._on_save_apply_pressed()
	var self_path : String = Settings.get_themes_path().path_join("Self_Exported.tres")
	var self_pck : String = _work_dir.path_join(ThemeStore.get_module_id("Self Exported") + ".gzmodule")
	ThemeStore.export_gzmodule(panel._working_theme, "Self Exported", "Me", "", self_pck)
	ModuleManager.install_module(self_pck)
	var resave_self : Dictionary = ThemeStore.save_to_gozen(panel._working_theme, "Self Exported")
	var del_self : Dictionary = ThemeStore.delete_user_theme_path(self_path)
	_assert(bool(resave_self.get("ok", false)) && bool(del_self.get("ok", false)) && !FileAccess.file_exists(self_path),
			"Installing your own exported module never locks saving or deleting your local user .tres")

	# 10f. Ctrl+Z while typing in ThemeNameEdit undoes text instead of leaking to GoZen's timeline UndoManager
	rt.call("open_theme_maker")
	await get_tree().process_frame
	var name_edit : LineEdit = panel.get_node("%ThemeNameEdit") as LineEdit
	name_edit.grab_focus()
	name_edit.edit()
	var timeline_undone : Array[bool] = [false]
	UndoManager.create_action("Fake Timeline Edit")
	UndoManager.add_undo(func() -> void: timeline_undone[0] = true)
	UndoManager.commit_action(false)
	var ev_text_undo := InputEventKey.new()
	ev_text_undo.pressed = true
	ev_text_undo.ctrl_pressed = true
	ev_text_undo.keycode = KEY_Z
	get_tree().root.push_input(ev_text_undo)
	await get_tree().process_frame
	name_edit.unedit()
	_assert(!timeline_undone[0], "Ctrl+Z while editing ThemeNameEdit does not undo timeline edits")

	# Ctrl+Z when focus is OUTSIDE Theme Maker passes through to GoZen's timeline UndoManager
	name_edit.release_focus()
	var ev_outside_undo := InputEventKey.new()
	ev_outside_undo.pressed = true
	ev_outside_undo.ctrl_pressed = true
	ev_outside_undo.keycode = KEY_Z
	get_tree().root.push_input(ev_outside_undo)
	await get_tree().process_frame
	_assert(timeline_undone[0], "Ctrl+Z when focus is outside Theme Maker still undoes timeline edits")

	# Only one ThemeRuntime instance exists (no duplicate from _init + _ready)
	var rt_count : int = 0
	for child : Node in WorkspaceManager.get_children():
		if child.name.begins_with("ThemeRuntime"):
			rt_count += 1
	_assert(rt_count == 1, "Exactly one ThemeRuntime singleton exists (one menu click opens one panel)")

	# 10g. Dropdown shows (Unsaved) after New and selecting index 0 (Default) actually loads Default
	panel.create_new_theme(0, "Fresh Unsaved")
	var inst_opt : OptionButton = panel.get_node("%InstalledOption") as OptionButton
	_assert(inst_opt.selected == -1 && inst_opt.text == "(Unsaved)",
			"Dropdown shows '(Unsaved)' with no false selection after New Theme")
	panel._on_installed_selected(0)
	_assert(panel._loaded_path == Library.THEME_DEFAULT,
			"Picking Default (index 0) after New Theme loads Default cleanly")

	# 10h. Live edits immediately update PopupManager.control.theme (not just icon edits)
	var popup_accent := Color(0.85, 0.2, 0.65, 1.0)
	panel._gesture_dirty = false
	panel._apply_palette_edit("accent", popup_accent, false)
	_assert(PopupManager.control.theme != null && PopupManager.control.theme.get_color("color", "accent").is_equal_approx(popup_accent),
			"Live palette edits immediately update PopupManager popups")

	# 10i. Hiding ViewPanel while Theme Maker is open restores GoZen's saved theme; reopening uses fallback host when ViewPanel is undocked
	view_panel.visible = false
	await get_tree().process_frame
	_assert(!panel.visible && !get_tree().root.theme.get_color("color", "accent").is_equal_approx(popup_accent),
			"Hiding ViewPanel while Theme Maker is open immediately clears unsaved preview")
	var vp_parent : Node = view_panel.get_parent()
	vp_parent.remove_child(view_panel)
	rt.call("open_theme_maker")
	await get_tree().process_frame
	_assert(panel.visible && panel.is_visible_in_tree() && !view_panel.is_ancestor_of(panel),
			"Theme Maker opens via fallback host with no error when ViewPanel is undocked")
	rt.call("close_theme_maker")
	vp_parent.add_child(view_panel)
	view_panel.visible = true
	rt.call("open_theme_maker")
	await get_tree().process_frame
	_assert(view_panel.is_ancestor_of(panel), "Reopening Theme Maker when ViewPanel is visible re-attaches to ViewPanel")

	# 10j. Mid-session module update does not leave a second ThemeMaker panel in WorkspaceManager
	var dup_scene : PackedScene = load("res://modules/gozen_theme/Scenes/ThemeMakerPanel.tscn") as PackedScene
	var dup_panel : Control = dup_scene.instantiate() as Control
	WorkspaceManager.register_panel("ThemeMaker", dup_panel)
	await get_tree().process_frame
	await get_tree().process_frame
	_assert(!WorkspaceManager.active_panels.has("ThemeMaker") && !is_instance_valid(dup_panel),
			"Mid-session GoZen Theme update cleans up and frees duplicate ThemeMaker panel")

	# 10k. Narrow ViewPanel (< 666px) wraps TopBar cleanly with compact minimum width
	panel.size = Vector2(480.0, 400.0)
	panel._update_grid_columns()
	var top_bar : BoxContainer = panel.get_node("%TopBar") as BoxContainer
	_assert(top_bar.vertical && panel.get_combined_minimum_size().x < 480.0,
			"Toolbar wraps into 2 rows below 720px and stays uncut on narrow View panels")

	# 10l. Styling: Clean Light readability (TextEdit & hovered PopupMenu), accent preserves main_button radius, clip focus border kept
	panel.create_new_theme(2, "Clean Light Check")
	var cl : Theme = panel._working_theme as Theme
	var te_bg : Color = (cl.get_stylebox("normal", "TextEdit") as StyleBoxFlat).bg_color
	var te_fg : Color = cl.get_color("font_color", "TextEdit")
	var pm_hov_bg : Color = (cl.get_stylebox("hover", "PopupMenu") as StyleBoxFlat).bg_color
	var pm_hov_fg : Color = cl.get_color("font_hover_color", "PopupMenu")
	_assert(te_bg.get_luminance() > 0.7 && te_fg.get_luminance() < 0.3 && pm_hov_bg.get_luminance() > 0.65 && pm_hov_fg.get_luminance() < 0.3,
			"Clean Light keeps high-contrast dark text on light backgrounds in TextEdit and hovered PopupMenu")

	(cl.get_stylebox("normal", "Button") as StyleBoxFlat).set_corner_radius_all(4)
	(cl.get_stylebox("normal", "main_button") as StyleBoxFlat).set_corner_radius_all(13)
	ThemeCatalog.apply_palette_field(cl, "accent", Color(0.2, 0.55, 0.9, 1.0))
	_assert((cl.get_stylebox("normal", "main_button") as StyleBoxFlat).corner_radius_top_left == 13,
			"Changing accent preserves main_button's existing corner radius")

	# Imported theme with borderless ClipVideoFocus still shows a focus border after changing clip color
	var flat_no_border := StyleBoxFlat.new()
	flat_no_border.bg_color = Color(0.3, 0.4, 0.5, 1.0)
	cl.set_stylebox("ClipVideoFocus", "Timeline", flat_no_border)
	panel._gesture_dirty = false
	panel._apply_clip_color("ClipVideoNormal", "ClipVideoFocus", Color(0.25, 0.6, 0.85, 1.0))
	var focus_after : StyleBoxFlat = cl.get_stylebox("ClipVideoFocus", "Timeline") as StyleBoxFlat
	_assert(focus_after != null && focus_after.border_width_left >= 2,
			"Changing clip color on an imported theme keeps selected clips visibly bordered")

	# Restore Default and close cleanly
	Settings.set_theme_path(Library.THEME_DEFAULT)
	Settings.apply_theme()
	(panel.get_node("%CloseBtn") as Button).pressed.emit()
	_assert(Settings.get_theme_path() == Library.THEME_DEFAULT && !panel.visible,
			"Close hides center Theme Maker cleanly")


# =========================================================
# Synthetic fixture builders
# =========================================================

func _write_test_wav(path : String) -> void:
	var AudioWavUtil = load("res://modules/gozen_audio/Scripts/AudioWavUtil.gd")
	var sr : int = 44100
	var segs : Array = [[0.5, true], [0.8, false], [0.5, true], [1.0, false], [0.5, true]]
	var total : int = 0
	for s : Array in segs:
		total += int(round(float(s[0]) * float(sr)))
	var pcm := PackedByteArray()
	pcm.resize(total * 4)
	var fi : int = 0
	for s : Array in segs:
		var n : int = int(round(float(s[0]) * float(sr)))
		var loud : bool = bool(s[1])
		for _i : int in n:
			var sample : int = int(round(sin(float(fi) * TAU * 440.0 / float(sr)) * 16000.0)) if loud else 0
			pcm.encode_s16(fi * 4, sample)
			pcm.encode_s16(fi * 4 + 2, sample)
			fi += 1
	AudioWavUtil.write_wav_pcm(path, pcm, sr, 2)


func _write_test_json_sheet(dir : String) -> String:
	var sheet := Image.create_empty(16, 8, false, Image.FORMAT_RGBA8)
	sheet.fill_rect(Rect2i(0, 0, 8, 8), Color(1, 0, 0, 1))
	sheet.fill_rect(Rect2i(8, 0, 8, 8), Color(0, 1, 0, 1))
	sheet.save_png(dir.path_join("hero.png"))
	var json_path : String = dir.path_join("hero.json")
	var data : Dictionary = {
		"frames": {
			"hero 0.ase": { "frame": { "x": 0, "y": 0, "w": 8, "h": 8 }, "rotated": false, "sourceSize": { "w": 8, "h": 8 }, "spriteSourceSize": { "x": 0, "y": 0 }, "duration": 100 },
			"hero 1.ase": { "frame": { "x": 8, "y": 0, "w": 8, "h": 8 }, "rotated": true, "sourceSize": { "w": 8, "h": 8 }, "spriteSourceSize": { "x": 0, "y": 0 }, "duration": 150 },
		},
		"meta": {
			"app": "https://www.aseprite.org/",
			"image": "hero.png",
			"frameTags": [{ "name": "Idle", "from": 0, "to": 1, "direction": "forward" }],
			"slices": [{ "name": "Body", "keys": [{ "bounds": { "x": 0, "y": 0, "w": 8, "h": 8 } }] }],
		},
	}
	var f : FileAccess = FileAccess.open(json_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(data))
	f.close()
	return json_path


func _write_test_ase(path : String) -> void:
	var spb := StreamPeerBuffer.new()
	spb.put_u32(0); spb.put_u16(0xA5E0); spb.put_u16(2); spb.put_u16(8); spb.put_u16(8)
	spb.put_u16(32); spb.put_u32(1); spb.put_u16(100)
	while spb.get_position() < 128:
		spb.put_u8(0)

	var red := PackedByteArray()
	var blue := PackedByteArray()
	var green := PackedByteArray()
	for _p : int in 16:
		red.append_array(PackedByteArray([255, 0, 0, 255]))
		blue.append_array(PackedByteArray([0, 0, 255, 255]))
		green.append_array(PackedByteArray([0, 255, 0, 255]))

	var tb := StreamPeerBuffer.new()
	tb.put_u16(1)
	for _i : int in 8: tb.put_u8(0)
	tb.put_u16(0); tb.put_u16(1); tb.put_u8(2); tb.put_u16(0)
	for _i : int in 6: tb.put_u8(0)
	tb.put_u8(255); tb.put_u8(128); tb.put_u8(0); tb.put_u8(0)
	var tn : PackedByteArray = "Walk".to_utf8_buffer()
	tb.put_u16(tn.size()); tb.put_data(tn)

	var sb := StreamPeerBuffer.new()
	sb.put_u32(1); sb.put_u32(0); sb.put_u32(0)
	var sn : PackedByteArray = "Head".to_utf8_buffer()
	sb.put_u16(sn.size()); sb.put_data(sn)
	sb.put_u32(0); sb.put_32(2); sb.put_32(2); sb.put_u32(4); sb.put_u32(4)

	_ase_frame(spb, 120, [
		_ase_chunk(0x2004, _ase_layer(1, 0, 255, "Body")),
		_ase_chunk(0x2004, _ase_layer(0, 1, 128, "Outline")),
		_ase_chunk(0x2005, _ase_cel(0, 2, 2, 0, 4, 4, red)),
		_ase_chunk(0x2005, _ase_cel(1, 2, 2, 0, 4, 4, blue)),
		_ase_chunk(0x2018, tb.data_array),
		_ase_chunk(0x2022, sb.data_array),
	])
	_ase_frame(spb, 80, [
		_ase_chunk(0x2005, _ase_cel(0, 1, 1, 2, 4, 4, green.compress(FileAccess.COMPRESSION_DEFLATE))),
	])

	var out : PackedByteArray = spb.data_array
	out.encode_u32(0, out.size())
	var f : FileAccess = FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(out)
	f.close()


func _ase_chunk(ctype : int, body : PackedByteArray) -> PackedByteArray:
	var c := StreamPeerBuffer.new()
	c.put_u32(6 + body.size())
	c.put_u16(ctype)
	c.put_data(body)
	return c.data_array


func _ase_layer(flags : int, bm : int, op : int, lname : String) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_u16(flags); b.put_u16(0); b.put_u16(0); b.put_u32(0); b.put_u16(bm); b.put_u8(op)
	b.put_u8(0); b.put_u8(0); b.put_u8(0)
	var nb : PackedByteArray = lname.to_utf8_buffer()
	b.put_u16(nb.size()); b.put_data(nb)
	return b.data_array


func _ase_cel(lidx : int, x : int, y : int, ctype : int, w : int, h : int, px : PackedByteArray) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_u16(lidx); b.put_16(x); b.put_16(y); b.put_u8(255); b.put_u16(ctype); b.put_16(0)
	for _i : int in 5: b.put_u8(0)
	b.put_u16(w); b.put_u16(h); b.put_data(px)
	return b.data_array


func _ase_frame(spb : StreamPeerBuffer, dur_ms : int, chunks : Array[PackedByteArray]) -> void:
	var total : int = 16
	for ch : PackedByteArray in chunks:
		total += ch.size()
	spb.put_u32(total); spb.put_u16(0xF1FA); spb.put_u16(chunks.size())
	spb.put_u16(dur_ms); spb.put_u16(0); spb.put_u32(chunks.size())
	for ch : PackedByteArray in chunks:
		spb.put_data(ch)
