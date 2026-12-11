extends Node


const MODULE_FOLDER : String = "gozen_dev"
const SCENE_PATH : String = "res://modules/gozen_dev/Scenes/DevClipScene.tscn"
const PATH_PREFIX : String = "temp://gozen_dev/"
const SHADER_ID_PREFIX : String = "dev_shader_"
const PANEL_NAME : String = "DevSuite"
const SHADER_PATH_PREFIX : String = "devshader://"
const ORIG_SUFFIX : String = "__orig" # Effect id suffix for a shader with "Orig" on.
# Core effects that "Orig" never switches off (clip position, scale and scene parameters).
const NEVER_BYPASS : PackedStringArray = ["transform", "transform_advanced", "scene_effect_params"]

const DevShaderCompiler = preload("res://modules/gozen_dev/Scripts/DevShaderCompiler.gd")
const DevShaderStore = preload("res://modules/gozen_dev/Scripts/DevShaderStore.gd")

signal selection_changed(file_id : int, clip_id : int)
signal visual_clip_selected(clip_id : int)
signal config_updated(file_id : int)

static var instance : Node = null

var _configs : Dictionary = {}
var _shaders : Dictionary = {} # effect_id -> { name, source, format, passes, error? }
var _scene_template : GoZenModuleScene = null
var _last_project_path : String = ""
var _dock_attempts : int = 0
var _selected_file_id : int = -1
var _selected_clip_id : int = -1
var _selected_visual_clip_id : int = -1


func _ready() -> void:
	if instance != null && instance != self && is_instance_valid(instance):
		queue_free()
		return
	instance = self
	_build_scene_template()
	Project.project_ready.connect(_on_project_ready)
	FileLogic.deleted.connect(_on_file_deleted)
	ClipLogic.selected.connect(_on_clip_selected)
	EffectsHandler.effect_added.connect(_on_effect_added)
	EffectsHandler.effects_updated.connect(_sync_all_bypass)
	ClipLogic.added.connect(func(_clip : ClipData) -> void: _sync_all_bypass())

	var sync_timer := Timer.new()
	sync_timer.wait_time = 2.0
	sync_timer.autostart = true
	sync_timer.timeout.connect(func() -> void:
		var cur : String = Project.get_project_path()
		if (!_configs.is_empty() || !_shaders.is_empty()) && !cur.is_empty() && cur != _last_project_path: _save_project_configs())
	add_child(sync_timer)
	if bool(get_setting("auto_dock_right", true)):
		_try_auto_dock.call_deferred()


func _exit_tree() -> void:
	if instance == self: instance = null


static func ensure_initialized() -> void:
	if instance != null && is_instance_valid(instance): return
	var loop : MainLoop = Engine.get_main_loop()
	if !(loop is SceneTree): return
	var root : Window = (loop as SceneTree).root
	var host : Node = root.get_node_or_null("WorkspaceManager")
	if host == null: host = root
	var existing : Node = host.get_node_or_null("DevSuiteRuntime")
	if existing != null:
		instance = existing
		return
	var rt : Node = (load("res://modules/gozen_dev/Scripts/DevSuiteRuntime.gd") as GDScript).new() as Node
	rt.name = "DevSuiteRuntime"
	instance = rt
	host.add_child.call_deferred(rt)


func get_setting(setting_id : String, default_val : Variant) -> Variant:
	return Settings.get_module_setting(MODULE_FOLDER, setting_id, default_val)


func is_dev_file(file : FileData) -> bool:
	return file != null && file.type == Type.SCENE && file.path.begins_with(PATH_PREFIX)


func get_config(file_id : int) -> Dictionary:
	return _configs.get(file_id, {}) as Dictionary


func get_selected_file_id() -> int:
	return _selected_file_id


func get_selected_clip_id() -> int:
	return _selected_clip_id


func get_selected_visual_clip_id() -> int:
	return _selected_visual_clip_id


func get_clip_dev_shaders(clip_id : int) -> Array[Dictionary]:
	var out : Array[Dictionary] = []
	if !ClipLogic.has(clip_id):
		return out
	var clip : ClipData = ClipLogic.clips[clip_id]
	var top_orig_idx : int = _highest_orig_index(clip)
	for i : int in clip.effects.video.size():
		var eff : Effect = clip.effects.video[i]
		if eff == null || !_shaders.has(_base_id(eff.id)):
			continue
		var rec : Dictionary = (_shaders[_base_id(eff.id)] as Dictionary).duplicate(true)
		rec["effect_id"] = _base_id(eff.id)
		rec["effect_index"] = i
		rec["total_effects"] = clip.effects.video.size()
		rec["is_enabled"] = eff.is_enabled
		rec["use_original"] = eff.id.ends_with(ORIG_SUFFIX)
		rec["bypassed"] = i < top_orig_idx
		out.append(rec)
	return out


func get_shader_record(effect_id : String) -> Dictionary:
	return (_shaders.get(effect_id, {}) as Dictionary).duplicate(true)


func get_clip_dev_shader(clip_id : int) -> Dictionary:
	var list : Array[Dictionary] = get_clip_dev_shaders(clip_id)
	return list[-1] if !list.is_empty() else {}


func move_shader_on_clip(clip_id : int, effect_id : String, delta : int) -> bool:
	var i : int = _find_shader_index(clip_id, effect_id)
	return delta != 0 && i != -1 && move_shader_to_index(clip_id, effect_id, i + delta)


func move_shader_to_index(clip_id : int, effect_id : String, target_index : int) -> bool:
	var i : int = _find_shader_index(clip_id, effect_id)
	if i == -1:
		return false
	var clip : ClipData = ClipLogic.clips[clip_id]
	var target : int = clampi(target_index, 0, clip.effects.video.size() - 1)
	if target == i:
		return false
	EffectsHandler.move_effect(clip, i, target, true)
	return true


func remove_shader_from_clip(clip_id : int, effect_id : String) -> bool:
	var i : int = _find_shader_index(clip_id, effect_id)
	if i == -1:
		return false
	EffectsHandler.remove_effect(ClipLogic.clips[clip_id], i, true)
	return true


# "Orig" swaps the effect between its two registered ids (normal and ORIG_SUFFIX). The id is
# saved with the project, so splits, duplicates, undo and reloads all keep the setting.
func set_shader_use_original(clip_id : int, effect_id : String, use_orig : bool) -> bool:
	var i : int = _find_shader_index(clip_id, effect_id)
	if i == -1:
		return false
	var clip : ClipData = ClipLogic.clips[clip_id]
	var old_eff : Effect = clip.effects.video[i]
	var new_id : String = _base_id(old_eff.id) + (ORIG_SUFFIX if use_orig else "")
	if old_eff.id == new_id || !EffectsHandler.visual_effect_instances.has(new_id):
		return false
	clip.effects.video[i] = _rebuild_effect(old_eff, new_id)
	Project.unsaved_changes = true
	EffectsHandler.effects_updated.emit()
	return true


func _find_shader_index(clip_id : int, effect_id : String) -> int:
	if !ClipLogic.has(clip_id) || effect_id.is_empty():
		return -1
	var clip : ClipData = ClipLogic.clips[clip_id]
	for i : int in clip.effects.video.size():
		if clip.effects.video[i] != null && _base_id(clip.effects.video[i].id) == effect_id:
			return i
	return -1


static func _base_id(id : String) -> String:
	return id.trim_suffix(ORIG_SUFFIX)


func _highest_orig_index(clip : ClipData) -> int:
	var top_idx : int = -1
	for i : int in clip.effects.video.size():
		var eff : Effect = clip.effects.video[i]
		if eff != null && eff.is_enabled && eff.id.begins_with(SHADER_ID_PREFIX) && eff.id.ends_with(ORIG_SUFFIX):
			top_idx = i
	return top_idx


# Effects below the topmost "Orig" shader are skipped by clearing their shader path in memory
# (the compositor skips effects without one). Nothing is saved, and the user's own on/off state
# is never touched, so the result only depends on the current effect order.
func _sync_bypass(clip : ClipData) -> bool:
	var top_orig_idx : int = _highest_orig_index(clip)
	var changed : bool = false
	for i : int in clip.effects.video.size():
		var eff : Effect = clip.effects.video[i]
		if eff == null || NEVER_BYPASS.has(eff.id) || !EffectsHandler.visual_effect_instances.has(eff.id):
			continue
		var want : String = "" if i < top_orig_idx else EffectsHandler.visual_effect_instances[eff.id].shader_path
		if eff.shader_path != want:
			eff.shader_path = want
			changed = true
	return changed


func _sync_all_bypass() -> void:
	var changed : bool = false
	for clip : ClipData in ClipLogic.clips.values():
		changed = _sync_bypass(clip) || changed
	if changed && Project.is_loaded:
		EditorCore.set_frame(EditorCore.frame_nr)


# Undo/redo can re-insert an Effect built from an older compile; rebuild it from the current template.
func _on_effect_added(clip : ClipData, index : int, is_visual : bool) -> void:
	if !is_visual || clip == null || index < 0 || index >= clip.effects.video.size():
		return
	var eff : Effect = clip.effects.video[index]
	if eff != null && _shaders.has(_base_id(eff.id)) && EffectsHandler.visual_effect_instances.has(eff.id):
		clip.effects.video[index] = _rebuild_effect(eff, eff.id)


# Fresh copy of the registered template for new_id, keeping on/off state and every keyframe
# whose value type still matches its parameter.
func _rebuild_effect(old_eff : Effect, new_id : String) -> Effect:
	var updated : Effect = (EffectsHandler.visual_effect_instances[new_id] as Effect).deep_copy()
	updated.is_enabled = old_eff.is_enabled
	for pid : String in old_eff.keyframes.keys():
		var old_kf : Dictionary = old_eff.keyframes[pid] as Dictionary
		var param : EffectParam = null
		for p : EffectParam in updated.params:
			if p.id == pid:
				param = p
		if param != null && (old_kf.is_empty() || typeof(old_kf.values()[0]) != typeof(param.default_value)):
			continue
		updated.keyframes[pid] = old_kf.duplicate(true)
		if old_eff.keyframe_transitions.has(pid):
			updated.keyframe_transitions[pid] = (old_eff.keyframe_transitions[pid] as Dictionary).duplicate(true)
	updated.set_default_keyframe()
	return updated


func apply_shader_to_clip(clip_id : int, display_name : String, source : String, fmt : String = "", passes : int = 1, existing_effect_id : String = "") -> Dictionary:
	var clean_name : String = display_name.strip_edges()
	if clean_name.is_empty():
		clean_name = "Custom Shader"
	var effect_id : String = _base_id(existing_effect_id)
	if !effect_id.begins_with(SHADER_ID_PREFIX):
		var base_id : String = SHADER_ID_PREFIX + DevShaderStore.get_module_id(clean_name)
		effect_id = base_id
		var n : int = 2
		while _shaders.has(effect_id) || EffectsHandler.visual_effect_instances.has(effect_id):
			effect_id = "%s_%d" % [base_id, n]
			n += 1
	var compiled : Dictionary = _register_shader(effect_id, clean_name, source, fmt, passes)
	if !bool(compiled.get("ok", false)):
		return compiled

	# Hot-reload every clip that already has this shader effect, preserving matching keyframes.
	var attached_on_target : bool = false
	for cid : int in ClipLogic.clips.keys():
		var c : ClipData = ClipLogic.clips[cid]
		for i : int in c.effects.video.size():
			var old_eff : Effect = c.effects.video[i]
			if old_eff == null || _base_id(old_eff.id) != effect_id:
				continue
			if cid == clip_id:
				attached_on_target = true
			c.effects.video[i] = _rebuild_effect(old_eff, old_eff.id)

	if clip_id != -1 && ClipLogic.has(clip_id) && !attached_on_target && (ClipLogic.clips[clip_id].type & Type.GROUP_VISUAL) != 0:
		var arr : Array[ClipData] = [ClipLogic.clips[clip_id]]
		EffectsHandler.add_effect(arr, EffectsHandler.visual_effect_instances[effect_id] as Effect, true)
	else:
		EffectsHandler.effects_updated.emit()

	_save_project_configs()
	if Project.is_loaded:
		EditorCore.set_frame(EditorCore.frame_nr)

	return {
		"ok": true,
		"effect_id": effect_id,
		"param_count": (compiled["params"] as Array).size(),
		"format": str(compiled["format"]),
		"glsl": str(compiled["glsl"]),
		"headless": bool(compiled.get("headless", false)),
		"attached": clip_id != -1 && ClipLogic.has(clip_id),
	}


# Compiles a shader and registers it with EffectsHandler without touching clips or saving.
# The shader path stays the same for an effect id, so effects held by undo history
# always render the latest compile.
func _register_shader(effect_id : String, clean_name : String, source : String, fmt : String, passes : int) -> Dictionary:
	var fps : float = maxf(1.0, Project.get_framerate()) if Project.is_loaded else 30.0
	var compiled : Dictionary = DevShaderCompiler.compile_to_shader_file(source, fmt, fps)
	if !bool(compiled.get("ok", false)):
		return compiled
	var shader_path : String = SHADER_PATH_PREFIX + effect_id
	var safe_passes : int = clampi(passes, 1, 8)
	if compiled.get("shader_file") is RDShaderFile:
		EffectsHandler.shader_cache[shader_path] = compiled["shader_file"] as RDShaderFile
	_evict_compositor_cache(shader_path)
	_register_templates(effect_id, clean_name, shader_path, compiled["params"] as Array[Dictionary], safe_passes, true)
	_shaders[effect_id] = {
		"name": clean_name,
		"source": source,
		"format": str(compiled["format"]),
		"passes": safe_passes,
	}
	return compiled


# Registers the normal and "Orig" variants of a shader effect. Only the normal one is listed in the Effects menu.
func _register_templates(effect_id : String, clean_name : String, shader_path : String, param_specs : Array[Dictionary], passes : int, in_menu : bool) -> void:
	var tooltip : String = "Custom shader prototype from GoZen Dev."
	EffectsHandler.visual_effect_instances[effect_id] = DevShaderCompiler.build_effect(effect_id, clean_name, tooltip, shader_path, param_specs, passes)
	EffectsHandler.visual_effect_instances[effect_id + ORIG_SUFFIX] = DevShaderCompiler.build_effect(effect_id + ORIG_SUFFIX, clean_name + " (Orig)", tooltip, shader_path, param_specs, passes)
	_unregister_menu_name(effect_id)
	if in_menu:
		EffectsHandler.visual_effects[_free_menu_name(clean_name, effect_id)] = effect_id


func _unregister_shader(effect_id : String) -> void:
	var shader_path : String = SHADER_PATH_PREFIX + effect_id
	_unregister_menu_name(effect_id)
	EffectsHandler.visual_effect_instances.erase(effect_id)
	EffectsHandler.visual_effect_instances.erase(effect_id + ORIG_SUFFIX)
	EffectsHandler.shader_cache.erase(shader_path)
	_evict_compositor_cache(shader_path)


func _unregister_menu_name(effect_id : String) -> void:
	for k : String in EffectsHandler.visual_effects.keys():
		if str(EffectsHandler.visual_effects[k]) == effect_id:
			EffectsHandler.visual_effects.erase(k)


# Never take over a menu name owned by a built-in, module or other dev effect.
func _free_menu_name(clean_name : String, effect_id : String) -> String:
	var menu_name : String = clean_name
	var n : int = 1
	while EffectsHandler.visual_effects.has(menu_name) && str(EffectsHandler.visual_effects[menu_name]) != effect_id:
		menu_name = "%s (Dev)" % clean_name if n == 1 else "%s (Dev %d)" % [clean_name, n]
		n += 1
	return menu_name


# Frees the compiled pipeline each track compositor cached for this path so the next frame uses the new shader.
func _evict_compositor_cache(shader_path : String) -> void:
	for compositor : VisualCompositor in EditorCore.compositors:
		if compositor != null && compositor.effects_cache.has(shader_path):
			compositor.effects_cache[shader_path].free_rids(compositor.device)
			compositor.effects_cache.erase(shader_path)


func create_clip_on_timeline(title : String, config : Dictionary, duration_sec : float = -1.0) -> Dictionary:
	if !Project.is_loaded:
		NotificationManager.warning("Open or create a GoZen project first.")
		return {}

	var dur_s : float = duration_sec if duration_sec > 0.0 else float(get_setting("default_duration_sec", 5.0))
	var duration_frames : int = maxi(1, int(round(dur_s * maxf(1.0, Project.get_framerate()))))
	var file := FileData.new()
	file.id = FileLogic.get_new_id()
	file.path = PATH_PREFIX + "%d_%d" % [Time.get_ticks_msec(), randi() % 100000]
	file.type = Type.SCENE
	file.nickname = title if !title.is_empty() else "GoZen Dev Clip"
	file.folder = "/"
	file.duration = duration_frames

	var cfg : Dictionary = config.duplicate(true)
	_configs[file.id] = cfg
	FileLogic.files[file.id] = file
	FileLogic.data[file.id] = _scene_template
	Project.unsaved_changes = true
	FileLogic.added.emit(file)
	_generate_thumbnail(file, cfg)

	var start_frame : int = maxi(0, EditorCore.frame_nr)
	var track_idx : int = _find_free_track(start_frame, duration_frames)
	var req := RequestClipAdd.new()
	req.file = file
	req.type = Type.SCENE
	req.track = track_idx
	req.frame = start_frame
	ClipLogic.add([req])

	var created : ClipData = null
	for c : ClipData in ClipLogic.clips.values():
		if c.file == file.id && c.start == start_frame && c.track == track_idx:
			created = c
			break
	if created != null:
		_selected_file_id = file.id
		_selected_clip_id = created.id
		ClipLogic.selected.emit(created)

	_save_project_configs()
	EditorCore.set_frame(EditorCore.frame_nr)
	NotificationManager.info("Added '%s' to Track 1." % file.nickname if track_idx == 0 else "Added '%s' to Track %d (drag above video track to overlay)." % [file.nickname, track_idx + 1])
	return { "file_id": file.id, "clip_id": created.id if created != null else -1, "track": track_idx }


func update_file_config(file_id : int, title : String, config : Dictionary) -> bool:
	var file : FileData = FileLogic.get_data(file_id)
	if !is_dev_file(file): return false
	var cfg : Dictionary = config.duplicate(true)
	_configs[file_id] = cfg
	if !title.is_empty(): file.nickname = title
	FileLogic.data[file_id] = _scene_template
	_generate_thumbnail(file, cfg)
	_save_project_configs()
	config_updated.emit(file_id)
	if Project.is_loaded: EditorCore.set_frame(EditorCore.frame_nr)
	return true


func _build_scene_template() -> void:
	_scene_template = GoZenModuleScene.new()
	_scene_template.default_duration = 150
	_scene_template.min_duration = 1
	_scene_template.max_duration = -1
	_scene_template.scene = load(SCENE_PATH) as PackedScene
	var specs : Array = [
		["use_manual_progress", "Manual Progress", "Enable to animate progress with keyframes instead of auto-playing across clip duration.", false, false, 0.0, 0.0, 0.0],
		["progress", "Progress", "Manual animation progress (0.0 to 1.0) when Manual Progress is enabled.", 1.0, true, 0.0, 1.0, 0.01],
		["bg_opacity", "Background Opacity", "Opacity of the window/card background (0 = transparent overlay over footage).", 0.94, true, 0.0, 1.0, 0.02],
		["zoom", "Content Zoom", "Scale factor for the rendered diagram or code card.", 1.0, true, 0.4, 2.0, 0.05],
		["focus_line", "Focus Line (Code)", "Highlight a specific 1-based line in Code mode (0 = use clip setting).", 0, true, 0, 200, 1.0],
	]
	var params : Array[EffectParam] = []
	for s : Array in specs:
		var p := EffectParam.new()
		p.id = str(s[0])
		p.nickname = str(s[1])
		p.tooltip = str(s[2])
		p.default_value = s[3]
		p.keyframeable = bool(s[4])
		if bool(s[4]):
			p.min_value = s[5]
			p.max_value = s[6]
			p.step = float(s[7])
		params.append(p)
	_scene_template.params = params


func _find_free_track(start_frame : int, duration : int) -> int:
	var end_frame : int = start_frame + duration
	var track_count : int = maxi(1, TrackLogic.tracks.size())
	for t : int in track_count:
		if !ClipLogic.clips.values().any(func(c : ClipData) -> bool: return c.track == t && c.start < end_frame && (c.start + c.duration) > start_frame):
			return t
	return track_count


func _generate_thumbnail(file : FileData, cfg : Dictionary) -> void:
	var accents : Dictionary = { "math": Color("#a6e3a1"), "algo": Color("#cba6f7"), "gamedev": Color("#fab387") }
	var accent : Color = accents.get(str(cfg.get("category", "code")), Color("#569cd6")) as Color
	var img := Image.create_empty(107, 60, false, Image.FORMAT_RGBA8)
	img.fill(Color("#1e1e2e"))
	img.fill_rect(Rect2i(0, 0, 107, 8), accent)
	img.fill_rect(Rect2i(12, 18, 83, 4), Color(accent, 0.75))
	img.fill_rect(Rect2i(12, 28, 60, 4), Color("#cdd6f4"))
	img.fill_rect(Rect2i(12, 38, 72, 4), Color("#7f849c"))
	if img.save_webp(Thumbnailer.folder_files.path_join(Thumbnailer.FILE_NAME % file.id)) == OK:
		Threader.mutex.lock()
		Thumbnailer.data[file.path] = file.id
		Thumbnailer._save_data()
		Threader.mutex.unlock()
	Thumbnailer.thumb_generated.emit(file)


func _try_auto_dock() -> void:
	if !bool(get_setting("auto_dock_right", true)): return
	var panel : Control = WorkspaceManager.active_panels.get(PANEL_NAME) as Control
	var effects : Control = WorkspaceManager.active_panels.get("EffectsPanel") as Control
	if panel == null || effects == null || !effects.is_inside_tree() || !(effects.get_parent() is TabContainer):
		_dock_attempts += 1
		if _dock_attempts < 25: get_tree().create_timer(0.25).timeout.connect(_try_auto_dock)
		return
	if !effects.tree_entered.is_connected(_on_effects_entered): effects.tree_entered.connect(_on_effects_entered)
	if panel.is_inside_tree(): return
	var tabs : TabContainer = effects.get_parent() as TabContainer
	var prev : int = tabs.current_tab
	if panel.get_parent() != null: panel.get_parent().remove_child(panel)
	tabs.add_child(panel)
	tabs.tabs_visible = true
	if prev >= 0 && prev < tabs.get_tab_count(): tabs.current_tab = prev


func _on_effects_entered() -> void:
	_dock_attempts = 0
	_try_auto_dock.call_deferred()


# Dev clip configs and shader sources are saved next to the project file, so they move and
# copy with the project folder. Projects that were never saved use the user config folder.
func _configs_file_path(project_path : String = "") -> String:
	var eff : String = project_path if !project_path.is_empty() else Project.get_project_path()
	if !eff.is_empty():
		return eff.get_base_dir().path_join(eff.get_file().get_basename() + ".gozen_dev.json")
	var dir_path : String = Utils.get_config_dir().path_join(MODULE_FOLDER)
	DirAccess.make_dir_recursive_absolute(dir_path)
	return dir_path.path_join("unsaved.json")


# Where older versions saved the data (user config folder, keyed by the project path).
func _legacy_configs_file_path(project_path : String) -> String:
	return Utils.get_config_dir().path_join(MODULE_FOLDER).path_join(project_path.md5_text() + ".json")


func _save_project_configs() -> void:
	if !Project.is_loaded: return
	var cur : String = Project.get_project_path()
	var by_id : Dictionary = {}
	var by_path : Dictionary = {}
	for fid : Variant in _configs.keys():
		var file : FileData = FileLogic.get_data(int(fid))
		if file != null:
			by_id[str(fid)] = _configs[fid]
			by_path[file.path] = _configs[fid]
	var f : FileAccess = FileAccess.open(_configs_file_path(cur), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({ "project_path": cur, "files": by_id, "paths": by_path, "shaders": _shaders }, "\t"))
		f.close()
		_last_project_path = cur


func _set_selection(fid : int, cid : int) -> void:
	_selected_file_id = fid
	_selected_clip_id = cid
	selection_changed.emit(fid, cid)


func _on_project_ready() -> void:
	# Drop the previous project's shaders from the Effects menu and caches.
	for eid : String in _shaders.keys():
		_unregister_shader(eid)
	_configs.clear()
	_shaders.clear()
	_selected_file_id = -1
	_selected_clip_id = -1
	_selected_visual_clip_id = -1
	var p : String = _configs_file_path()
	if !FileAccess.file_exists(p) && !Project.get_project_path().is_empty():
		p = _legacy_configs_file_path(Project.get_project_path())
	var migrate : bool = p != _configs_file_path() && FileAccess.file_exists(p)
	var parsed : Variant = JSON.parse_string(FileAccess.get_file_as_string(p)) if FileAccess.file_exists(p) else {}
	var saved : Dictionary = parsed as Dictionary if parsed is Dictionary else {}
	var by_id : Dictionary = saved.get("files", {}) as Dictionary
	var by_path : Dictionary = saved.get("paths", {}) as Dictionary
	var hydrated : bool = false
	for file : FileData in FileLogic.files.values():
		if !is_dev_file(file): continue
		var raw : Variant = by_id.get(str(file.id), by_path.get(file.path, {}))
		var cfg : Dictionary = (raw as Dictionary).duplicate(true) if raw is Dictionary else {}
		_configs[file.id] = cfg
		FileLogic.data[file.id] = _scene_template
		_generate_thumbnail(file, cfg)
		hydrated = true

	var saved_shaders : Dictionary = saved.get("shaders", {}) as Dictionary
	for eid : String in saved_shaders.keys():
		if !(saved_shaders[eid] is Dictionary): continue
		var sd : Dictionary = saved_shaders[eid] as Dictionary
		var res : Dictionary = _register_shader(eid, str(sd.get("name", "Custom Shader")), str(sd.get("source", "")), str(sd.get("format", "")), int(sd.get("passes", 1)))
		if !bool(res.get("ok", false)):
			# Keep the source and a placeholder effect (no shader, so it renders nothing) so clips keep
			# their entry and keyframes until the shader compiles again on a later load.
			var placeholder_params : Array[Dictionary] = []
			_register_templates(eid, "%s (compile error)" % str(sd.get("name", "Custom Shader")), "", placeholder_params, 1, false)
			_shaders[eid] = { "name": sd.get("name", "Custom Shader"), "source": sd.get("source", ""), "format": sd.get("format", ""), "passes": sd.get("passes", 1), "error": str(res.get("error", "")) }
			NotificationManager.warning("GoZen Dev: shader '%s' failed to compile: %s" % [str(sd.get("name", eid)), str(res.get("error", ""))])

	# GoZen drops unknown effect ids while loading clips, so put dev shader effects back now that they are registered.
	var referenced : Dictionary = _restore_dropped_shader_effects()
	for eid : String in _shaders.keys():
		if !referenced.has(eid):
			_unregister_shader(eid)
			_shaders.erase(eid)

	# Shader effects without a saved source (for example a project copied without its
	# .gozen_dev.json, or ids left over from the previous project) cannot render, so remove them and say so.
	var missing : Array = referenced.keys().filter(func(eid : String) -> bool: return !_shaders.has(eid))
	if !missing.is_empty():
		for clip : ClipData in ClipLogic.clips.values():
			for i : int in range(clip.effects.video.size() - 1, -1, -1):
				var eff : Effect = clip.effects.video[i]
				if eff != null && missing.has(_base_id(eff.id)):
					clip.effects.video.remove_at(i)
		NotificationManager.warning("GoZen Dev: %d shader effect(s) could not be restored because '%s' is missing. Saving the project will remove them." % [missing.size(), _configs_file_path().get_file()])

	if hydrated || !_shaders.is_empty() || !missing.is_empty():
		EffectsHandler.sync_project_effects(Project.data.clips, Project.data.files)
		EffectsHandler.effects_updated.emit()
	_last_project_path = Project.get_project_path()
	if migrate:
		_save_project_configs()
	selection_changed.emit(-1, -1)
	visual_clip_selected.emit(-1)


# Re-inserts saved dev shader effects that GoZen skipped while loading, at their saved positions.
# Returns the dev shader ids the saved project uses.
func _restore_dropped_shader_effects() -> Dictionary:
	var referenced : Dictionary = {}
	var project_path : String = Project.get_project_path()
	var raw : Variant = str_to_var(FileAccess.get_file_as_string(project_path)) if FileAccess.file_exists(project_path) else null
	var clips_data : Dictionary = (raw as Dictionary).get("clips", {}) as Dictionary if raw is Dictionary else {}
	for cid : Variant in clips_data.keys():
		var clip_data : Dictionary = clips_data[cid] as Dictionary if clips_data[cid] is Dictionary else {}
		var effects_data : Dictionary = clip_data.get("effects", {}) as Dictionary if clip_data.get("effects") is Dictionary else {}
		if !ClipLogic.has(int(cid)):
			continue
		var clip : ClipData = ClipLogic.clips[int(cid)]
		var live_i : int = 0
		for entry : Variant in effects_data.get("video", []) as Array:
			var eid : String = str((entry as Dictionary).get("id", "")) if entry is Dictionary else ""
			if eid.begins_with(SHADER_ID_PREFIX):
				referenced[_base_id(eid)] = true
			if live_i < clip.effects.video.size() && clip.effects.video[live_i] != null && clip.effects.video[live_i].id == eid:
				if EffectsHandler.visual_effect_instances.has(eid) && _shaders.has(_base_id(eid)):
					var fresh : Effect = EffectsHandler.visual_effect_instances[eid].deep_copy()
					fresh.deserialize(entry as Dictionary)
					clip.effects.video[live_i] = fresh
				live_i += 1
			elif EffectsHandler.visual_effect_instances.has(eid) && _shaders.has(_base_id(eid)):
				var eff : Effect = EffectsHandler.visual_effect_instances[eid].deep_copy()
				eff.deserialize(entry as Dictionary)
				clip.effects.video.insert(live_i, eff)
				live_i += 1
	for clip : ClipData in ClipLogic.clips.values():
		for eff : Effect in clip.effects.video:
			if eff != null && eff.id.begins_with(SHADER_ID_PREFIX):
				referenced[_base_id(eff.id)] = true
	return referenced


func _on_file_deleted(file_id : int) -> void:
	if _configs.erase(file_id):
		if _selected_file_id == file_id: _set_selection(-1, -1)
		_save_project_configs()


func _on_clip_selected(clip : ClipData) -> void:
	if clip != null && (clip.type & Type.GROUP_VISUAL) != 0:
		_selected_visual_clip_id = clip.id
	else:
		_selected_visual_clip_id = -1
	visual_clip_selected.emit(_selected_visual_clip_id)

	if clip != null && is_dev_file(FileLogic.get_data(clip.file)):
		_set_selection(clip.file, clip.id)
	else:
		_set_selection(-1, -1)
