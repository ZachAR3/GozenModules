class_name DevShaderStore
extends RefCounted

# Safe import/export for .gdshader, .glsl, and installable GoZen effect .gzmodule packs.

const MODULE_SCRIPT_PATH : String = "res://scripts/classes/modules/gozen_module.gd"
const MODULE_SCRIPT_UID : String = "uid://bupjtpen4yap5"
const MODULE_EFFECT_SCRIPT_PATH : String = "res://scripts/classes/modules/gozen_module_effect.gd"
const MODULE_EFFECT_SCRIPT_UID : String = "uid://bxqfbvdauxheh"
const EFFECT_SCRIPT_PATH : String = "res://scripts/classes/effect.gd"
const EFFECT_SCRIPT_UID : String = "uid://jveevg12khsa"
const EFFECT_PARAM_SCRIPT_PATH : String = "res://scripts/classes/effect_param.gd"
const EFFECT_PARAM_SCRIPT_UID : String = "uid://c68tgvx8rgvd4"

const MAX_SOURCE_BYTES : int = 512 * 1024
const MAX_PCK_ENTRIES : int = 2048
const MAX_PCK_NAME_LEN : int = 1024
const MAX_PCK_ENTRY_BYTES : int = 16 * 1024 * 1024


static func get_module_id(display_name : String) -> String:
	var clean : String = display_name.strip_edges()
	if clean.is_empty():
		clean = "Custom Shader"
	var ascii : String = ""
	var prev_us : bool = false
	for ch : String in clean.to_lower():
		if ch in [" ", "\t", "-", "_"]:
			if !prev_us && !ascii.is_empty():
				ascii += "_"
				prev_us = true
		elif (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9"):
			ascii += ch
			prev_us = false
	ascii = ascii.lstrip("_").rstrip("_")
	var h : String = clean.sha256_text().substr(0, 8)
	return ("shader_%s_%s" % [ascii, h]) if !ascii.is_empty() else ("shader_%s" % h)


# True when another installed module already uses this folder (for example gozen_dev itself).
# Only folders of earlier shader exports, which contain shader_meta.json, may be updated.
static func _is_other_module(folder : String) -> bool:
	var root : String = "res://modules/" + folder
	return ResourceLoader.exists(root + "/module.tres") && !FileAccess.file_exists(root + "/shader_meta.json")


static func _is_valid_module_folder(folder : String) -> bool:
	if folder.is_empty() || folder.length() > 128 || folder.begins_with(".") || folder.begins_with("-"):
		return false
	for ch : String in folder:
		var u : int = ch.unicode_at(0)
		if !((u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || ch == "_" || ch == "-"):
			return false
	return true


static func export_source(source : String, fmt : String, out_path : String) -> Dictionary:
	var target : String = out_path.strip_edges()
	if target.is_empty():
		return _err("No export path chosen.")
	var ext : String = ".glsl" if fmt == "glsl" else ".gdshader"
	if !target.to_lower().ends_with(".gdshader") && !target.to_lower().ends_with(".glsl"):
		target += ext
	var f : FileAccess = FileAccess.open(target, FileAccess.WRITE)
	if f == null:
		return _err("Could not write file: " + target.get_file())
	f.store_string(source)
	f.close()
	return { "ok": true, "path": target }


static func export_gzmodule(display_name : String, author : String, description : String, source : String, fmt : String, passes : int, shader_file : RDShaderFile, param_specs : Array[Dictionary], out_path : String) -> Dictionary:
	var clean_name : String = display_name.strip_edges()
	if clean_name.is_empty():
		clean_name = "Custom Shader"
	var target : String = out_path.strip_edges()
	if target.is_empty():
		return _err("No export path chosen.")
	if !target.to_lower().ends_with(".gzmodule"):
		target += ".gzmodule"

	var mod_id : String = get_module_id(clean_name)
	# GoZen's ModuleManager matches an installed pack to its folder by file name, so the
	# internal folder must equal the file's base name for updates and uninstall to work.
	var folder : String = target.get_file().get_basename()
	if !_is_valid_module_folder(folder) || _is_other_module(folder):
		folder = mod_id
		target = target.get_base_dir().path_join(mod_id + ".gzmodule")
	var virt_root : String = "res://modules/" + folder
	var tmp_dir : String = OS.get_cache_dir().path_join("gozen_shader_pack_%d" % Time.get_ticks_usec())
	if DirAccess.make_dir_recursive_absolute(tmp_dir) != OK:
		return _err("Failed to create temporary export folder.")

	var mod_author : String = author.strip_edges() if !author.strip_edges().is_empty() else "Custom"
	var mod_desc : String = description.strip_edges() if !description.strip_edges().is_empty() else ("Custom GoZen shader effect: %s" % clean_name)
	var use_fmt : String = "glsl" if fmt == "glsl" else "gdshader"
	var src_name : String = "source." + use_fmt
	var safe_passes : int = clampi(passes, 1, 8)

	# 1. Save compiled RDShaderFile (.res) so GoZen loads it directly without Godot Editor import.
	var shader_res_path : String = tmp_dir.path_join("shader.res")
	var to_save_shader : RDShaderFile = shader_file if shader_file != null else RDShaderFile.new()
	if ResourceSaver.save(to_save_shader, shader_res_path) != OK:
		_cleanup_dir(tmp_dir)
		return _err("Failed to save compiled shader bytecode.")

	# 2. Write effect.tres referencing the packed shader.res.
	var effect_file : String = tmp_dir.path_join("effect.tres")
	if !_write_text(effect_file, _build_effect_tres(mod_id, clean_name, mod_desc, virt_root + "/shader.res", safe_passes, param_specs)):
		_cleanup_dir(tmp_dir)
		return _err("Failed to write effect.tres.")

	# 3. Write module.tres registering the GoZenModuleEffect.
	var module_file : String = tmp_dir.path_join("module.tres")
	if !_write_text(module_file, _build_module_tres(clean_name, mod_desc, mod_author, virt_root + "/effect.tres")):
		_cleanup_dir(tmp_dir)
		return _err("Failed to write module.tres.")

	# 4. Include editable source + metadata so exported packs can be re-imported into GoZen Dev.
	var src_file : String = tmp_dir.path_join(src_name)
	var meta_file : String = tmp_dir.path_join("shader_meta.json")
	var meta : Dictionary = {
		"name": clean_name,
		"author": mod_author,
		"description": mod_desc,
		"format": use_fmt,
		"passes": safe_passes,
		"source_file": src_name,
		"module_id": mod_id,
	}
	if !_write_text(src_file, source) || !_write_text(meta_file, JSON.stringify(meta, "\t")):
		_cleanup_dir(tmp_dir)
		return _err("Failed to write shader source metadata.")

	var packer := PCKPacker.new()
	var err : int = packer.pck_start(target)
	if err == OK:
		packer.add_file(virt_root + "/module.tres", module_file)
		packer.add_file(virt_root + "/effect.tres", effect_file)
		packer.add_file(virt_root + "/shader.res", shader_res_path)
		packer.add_file(virt_root + "/" + src_name, src_file)
		packer.add_file(virt_root + "/shader_meta.json", meta_file)
		err = packer.flush()
	_cleanup_dir(tmp_dir)
	return { "ok": true, "path": target, "module_id": mod_id } if err == OK else _err("Failed to write .gzmodule pack (error %d)." % err)


static func import_file(path : String) -> Dictionary:
	var lower : String = path.to_lower()
	if lower.ends_with(".gdshader") || lower.ends_with(".glsl"):
		return _import_text_shader(path, "glsl" if lower.ends_with(".glsl") else "gdshader")
	if lower.ends_with(".gzmodule") || lower.ends_with(".pck"):
		return _import_from_pck(path)
	return _err("Unsupported file type. Select a .gdshader, .glsl, or .gzmodule file.")


static func _import_text_shader(path : String, fmt : String) -> Dictionary:
	var f : FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return _err("Could not open shader file: " + path.get_file())
	if f.get_length() > MAX_SOURCE_BYTES:
		f.close()
		return _err("Shader file is too large (max 512 KB).")
	var text : String = f.get_as_text()
	f.close()
	var name : String = path.get_file().get_basename().replace("_", " ").strip_edges()
	return {
		"ok": true,
		"name": name if !name.is_empty() else "Custom Shader",
		"source": text,
		"format": fmt,
		"passes": 1,
		"path": path,
	}


static func _import_from_pck(pck_path : String) -> Dictionary:
	var f : FileAccess = FileAccess.open(pck_path, FileAccess.READ)
	if f == null:
		return _err("Could not open file: " + pck_path.get_file())
	var file_len : int = f.get_length()
	if file_len < 64 || f.get_buffer(4).get_string_from_ascii() != "GDPC":
		f.close()
		return _err("File is not a valid Godot module pack (.gzmodule).")

	var ver : int = f.get_32()
	f.seek(f.get_position() + 12) # engine major/minor/patch
	var flags : int = f.get_32()
	if (flags & 1) != 0:
		f.close()
		return _err("Encrypted module packs are not supported.")
	var file_base : int = f.get_64()
	var dir_pos : int = f.get_64() if ver >= 3 else (32 + 16 * 4)
	if (ver != 2 && ver < 3) || file_base < 0 || file_base > file_len || dir_pos < 0 || dir_pos + 4 > file_len:
		f.close()
		return _err("Corrupt or unsupported module pack header.")
	f.seek(dir_pos)

	var count : int = f.get_32()
	if count <= 0 || count > MAX_PCK_ENTRIES || f.get_position() + count * 36 > file_len:
		f.close()
		return _err("Corrupt module pack directory.")

	var files : Dictionary = {} # rel -> { ofs, size }
	for _i : int in count:
		if f.get_position() + 4 > file_len:
			f.close()
			return _err("Truncated module pack directory.")
		var name_len : int = f.get_32()
		if name_len <= 0 || name_len > MAX_PCK_NAME_LEN || f.get_position() + name_len + 36 > file_len:
			f.close()
			return _err("Corrupt entry in module pack.")
		var raw : PackedByteArray = f.get_buffer(name_len)
		var nul : int = raw.find(0)
		var entry_path : String = (raw.slice(0, nul) if nul != -1 else raw).get_string_from_utf8().strip_edges()
		var ofs : int = f.get_64()
		var size : int = f.get_64()
		f.seek(f.get_position() + 16) # md5
		var entry_flags : int = f.get_32()
		if (entry_flags & 1) != 0 || size <= 0:
			continue
		if ofs < 0 || size > MAX_PCK_ENTRY_BYTES || file_base + ofs < 0 || file_base + ofs + size > file_len:
			f.close()
			return _err("Corrupt file bounds in module pack.")
		var rel : String = entry_path.replace("\\", "/").trim_prefix("res://").lstrip("/")
		if !rel.is_empty() && !rel.contains(".."):
			files[rel] = { "ofs": file_base + ofs, "size": size }

	# 1. Prefer GoZen Dev shader_meta.json + bundled source file.
	var meta_key : String = ""
	for rel : String in files.keys():
		if rel.to_lower().ends_with("/shader_meta.json") || rel.to_lower() == "shader_meta.json":
			meta_key = rel
			break
	if !meta_key.is_empty():
		var meta_text : String = _read_pck_text(f, files[meta_key])
		var parsed : Variant = JSON.parse_string(meta_text)
		if parsed is Dictionary:
			var meta : Dictionary = parsed as Dictionary
			var src_file : String = str(meta.get("source_file", ""))
			var base_dir : String = meta_key.get_base_dir()
			var src_key : String = (base_dir + "/" + src_file) if !base_dir.is_empty() else src_file
			if files.has(src_key):
				var src_text : String = _read_pck_text(f, files[src_key])
				f.close()
				return {
					"ok": true,
					"name": str(meta.get("name", pck_path.get_file().get_basename())),
					"source": src_text,
					"format": str(meta.get("format", "gdshader")),
					"passes": clampi(int(meta.get("passes", 1)), 1, 8),
					"path": pck_path,
				}

	# 2. Fallback: extract any .gdshader or .glsl from a standard GoZen effect module.
	for rel : String in files.keys():
		var low : String = rel.to_lower()
		if low.ends_with(".gdshader") || low.ends_with(".glsl"):
			var src_text : String = _read_pck_text(f, files[rel])
			f.close()
			var name : String = rel.get_file().get_basename().replace("_", " ").capitalize()
			return {
				"ok": true,
				"name": name,
				"source": src_text,
				"format": "glsl" if low.ends_with(".glsl") else "gdshader",
				"passes": 1,
				"path": pck_path,
			}

	f.close()
	return _err("No .gdshader or .glsl shader source found inside " + pck_path.get_file())


static func _read_pck_text(f : FileAccess, entry : Dictionary) -> String:
	var sz : int = mini(int(entry["size"]), MAX_SOURCE_BYTES)
	f.seek(int(entry["ofs"]))
	return f.get_buffer(sz).get_string_from_utf8()


static func _build_effect_tres(effect_id : String, nickname : String, tooltip : String, shader_res_virt : String, passes : int, param_specs : Array[Dictionary]) -> String:
	var sub_blocks : PackedStringArray = []
	var sub_refs : PackedStringArray = []
	for i : int in param_specs.size():
		var p : Dictionary = param_specs[i]
		var sub_id : String = "Resource_p_%d" % i
		sub_refs.append('SubResource("%s")' % sub_id)
		var lines : PackedStringArray = [
			'[sub_resource type="Resource" id="%s"]' % sub_id,
			'script = ExtResource("2_param")',
			'id = %s' % JSON.stringify(str(p["id"])),
			'nickname = %s' % JSON.stringify(str(p.get("nickname", str(p["id"]).capitalize()))),
			'default_value = %s' % _tres_literal(p["default_value"]),
		]
		if p.get("min_value", null) != null:
			lines.append('min_value = %s' % _tres_literal(p["min_value"]))
		if p.get("max_value", null) != null:
			lines.append('max_value = %s' % _tres_literal(p["max_value"]))
		var st : float = float(p.get("step", 0.0))
		if st > 0.0:
			lines.append('step = %s' % str(st))
		if !bool(p.get("keyframeable", true)):
			lines.append('keyframeable = false')
		var def_t : int = typeof(p["default_value"])
		if p.get("min_value", null) != null && p.get("max_value", null) != null && (def_t == TYPE_FLOAT || def_t == TYPE_INT):
			lines.append('has_slider = true')
		sub_blocks.append("\n".join(lines))

	var subs_text : String = ("\n\n" + "\n\n".join(sub_blocks)) if !sub_blocks.is_empty() else ""
	return """[gd_resource type="Resource" script_class="Effect" format=3]

[ext_resource type="Script" uid="%s" path="%s" id="1_eff"]
[ext_resource type="Script" uid="%s" path="%s" id="2_param"]%s

[resource]
script = ExtResource("1_eff")
id = %s
nickname = %s
tooltip = %s
params = Array[ExtResource("2_param")]([%s])
shader_path = %s
shader_passes = %d
""" % [
		EFFECT_SCRIPT_UID, EFFECT_SCRIPT_PATH,
		EFFECT_PARAM_SCRIPT_UID, EFFECT_PARAM_SCRIPT_PATH,
		subs_text,
		JSON.stringify(effect_id),
		JSON.stringify(nickname),
		JSON.stringify(tooltip),
		", ".join(sub_refs),
		JSON.stringify(shader_res_virt),
		passes,
	]


static func _build_module_tres(display_name : String, desc : String, author : String, effect_virt : String) -> String:
	return """[gd_resource type="Resource" script_class="GoZenModule" format=3]

[ext_resource type="Script" uid="%s" path="%s" id="1_mod"]
[ext_resource type="Script" uid="%s" path="%s" id="2_eff_cls"]
[ext_resource type="Resource" path="%s" id="3_eff_res"]

[sub_resource type="Resource" id="Resource_eff"]
script = ExtResource("2_eff_cls")
effect = ExtResource("3_eff_res")

[resource]
script = ExtResource("1_mod")
name = %s
description = %s
author = %s
version = "1.0"
custom_effects = Array[ExtResource("2_eff_cls")]([SubResource("Resource_eff")])
""" % [
		MODULE_SCRIPT_UID, MODULE_SCRIPT_PATH,
		MODULE_EFFECT_SCRIPT_UID, MODULE_EFFECT_SCRIPT_PATH,
		effect_virt,
		JSON.stringify(display_name),
		JSON.stringify(desc),
		JSON.stringify(author),
	]


static func _tres_literal(val : Variant) -> String:
	match typeof(val):
		TYPE_BOOL: return "true" if bool(val) else "false"
		TYPE_INT: return str(int(val))
		TYPE_FLOAT: return str(float(val))
		TYPE_VECTOR2:
			var v : Vector2 = val as Vector2
			return "Vector2(%s, %s)" % [v.x, v.y]
		TYPE_VECTOR2I:
			var vi : Vector2i = val as Vector2i
			return "Vector2i(%d, %d)" % [vi.x, vi.y]
		TYPE_VECTOR3:
			var v3 : Vector3 = val as Vector3
			return "Vector3(%s, %s, %s)" % [v3.x, v3.y, v3.z]
		TYPE_VECTOR4:
			var v4 : Vector4 = val as Vector4
			return "Vector4(%s, %s, %s, %s)" % [v4.x, v4.y, v4.z, v4.w]
		TYPE_COLOR:
			var c : Color = val as Color
			return "Color(%s, %s, %s, %s)" % [c.r, c.g, c.b, c.a]
	return "0.0"


static func _write_text(path : String, content : String) -> bool:
	var f : FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(content)
	f.close()
	return true


static func _err(msg : String) -> Dictionary:
	return { "ok": false, "error": msg }


static func _cleanup_dir(dir_path : String) -> void:
	if !DirAccess.dir_exists_absolute(dir_path):
		return
	for sub : String in DirAccess.get_directories_at(dir_path):
		_cleanup_dir(dir_path.path_join(sub))
	for file_name : String in DirAccess.get_files_at(dir_path):
		DirAccess.remove_absolute(dir_path.path_join(file_name))
	DirAccess.remove_absolute(dir_path)
