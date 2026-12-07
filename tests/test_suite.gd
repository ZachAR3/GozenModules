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
