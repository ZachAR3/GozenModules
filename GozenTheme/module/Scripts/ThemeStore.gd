class_name ThemeStore
extends RefCounted

# Self-contained Theme cloning, GoZen theme registration, and .tres / .gzmodule I/O.

const MODULE_SCRIPT_PATH : String = "res://scripts/classes/modules/gozen_module.gd"
const MODULE_SCRIPT_UID : String = "uid://bupjtpen4yap5"
const MODULE_THEME_SCRIPT_PATH : String = "res://scripts/classes/modules/gozen_module_theme.gd"
const MODULE_THEME_SCRIPT_UID : String = "uid://bc60ffhh1gpmq"
const UNSAFE_CHARS : String = "/\\:*?\"<>|"
const MAX_PCK_ENTRIES : int = 2048
const MAX_PCK_NAME_LEN : int = 1024
const MAX_PCK_ENTRY_BYTES : int = 64 * 1024 * 1024
const MAX_PCK_TOTAL_BYTES : int = 128 * 1024 * 1024
const SAFE_TRES_TYPES : PackedStringArray = [
	"Theme", "StyleBox", "StyleBoxFlat", "StyleBoxTexture", "StyleBoxLine", "StyleBoxEmpty",
	"Texture2D", "ImageTexture", "CompressedTexture2D", "GradientTexture1D", "GradientTexture2D",
	"AtlasTexture", "CanvasTexture", "DPITexture", "PortableCompressedTexture2D", "Gradient", "Image",
	"Font", "FontFile", "FontVariation", "SystemFont",
]
const SAFE_RAW_EXTS : PackedStringArray = [".png", ".webp", ".jpg", ".jpeg", ".svg", ".ttf", ".otf", ".woff", ".woff2"]
# Value constructors allowed in imported .tres files; anything else (Object, Resource, ...) is rejected.
const SAFE_CALLS : PackedStringArray = [
	"Vector2", "Vector2i", "Vector3", "Vector3i", "Vector4", "Vector4i", "Rect2", "Rect2i", "Color",
	"Transform2D", "Transform3D", "Basis", "Quaternion", "Plane", "AABB", "Projection", "Array", "Dictionary",
	"PackedByteArray", "PackedInt32Array", "PackedInt64Array", "PackedFloat32Array", "PackedFloat64Array",
	"PackedStringArray", "PackedVector2Array", "PackedVector3Array", "PackedVector4Array", "PackedColorArray",
	"ExtResource", "SubResource",
]
# Sections and attributes allowed in imported .tres files.
const TAG_ATTRS : Dictionary = {
	"gd_resource": ["type", "format", "load_steps", "uid"],
	"ext_resource": ["type", "path", "uid", "id"],
	"sub_resource": ["type", "id"],
	"resource": [],
}


static func clone_self_contained(src : Theme) -> Theme:
	var copy : Theme = src.duplicate(true) as Theme if src != null else null
	if copy == null:
		return Theme.new()
	copy.resource_path = ""
	# Embed StyleBoxes, textures, icons, and fonts so edits never mutate res:// files
	# and saved/exported themes stay portable across machines.
	if copy.default_font != null:
		copy.default_font = _detach_font(copy.default_font)
	for type_name : String in copy.get_type_list():
		for sb_name : String in copy.get_stylebox_list(type_name):
			var sb : StyleBox = copy.get_stylebox(sb_name, type_name)
			var sb_copy : StyleBox = sb.duplicate(true) as StyleBox if sb != null else null
			if sb_copy != null:
				sb_copy.resource_path = ""
				if sb_copy is StyleBoxTexture && (sb_copy as StyleBoxTexture).texture != null:
					(sb_copy as StyleBoxTexture).texture = _detach_texture((sb_copy as StyleBoxTexture).texture)
				copy.set_stylebox(sb_name, type_name, sb_copy)
		for icon_name : String in copy.get_icon_list(type_name):
			var icon_tex : Texture2D = copy.get_icon(icon_name, type_name)
			if icon_tex != null:
				copy.set_icon(icon_name, type_name, _detach_texture(icon_tex))
		for font_name : String in copy.get_font_list(type_name):
			var f : Font = copy.get_font(font_name, type_name)
			if f != null:
				copy.set_font(font_name, type_name, _detach_font(f))
	return copy


# Fast clone for already-detached working themes (live preview & undo snapshots):
# duplicates mutable StyleBoxes while sharing immutable Texture2D and Font buffers.
static func clone_shallow_assets(src : Theme) -> Theme:
	var copy : Theme = src.duplicate(false) as Theme if src != null else null
	if copy == null:
		return Theme.new()
	copy.resource_path = ""
	for type_name : String in copy.get_type_list():
		for sb_name : String in copy.get_stylebox_list(type_name):
			var sb : StyleBox = copy.get_stylebox(sb_name, type_name)
			var sb_copy : StyleBox = sb.duplicate(false) as StyleBox if sb != null else null
			if sb_copy != null:
				sb_copy.resource_path = ""
				copy.set_stylebox(sb_name, type_name, sb_copy)
	return copy


static func _detach_texture(tex : Texture2D) -> Texture2D:
	if tex == null:
		return null
	if !tex.resource_path.is_empty() || tex is CompressedTexture2D:
		var img : Image = tex.get_image()
		if img != null && !img.is_empty():
			return ImageTexture.create_from_image(img)
	var dup : Texture2D = tex.duplicate(true) as Texture2D
	if dup != null:
		dup.resource_path = ""
		return dup
	return tex


static func _detach_font(font : Font) -> Font:
	if font == null:
		return null
	var src_path : String = font.resource_path
	var dup : Font = font.duplicate(true) as Font
	if dup == null:
		return font
	dup.resource_path = ""
	if dup is FontFile:
		var ff : FontFile = dup as FontFile
		if ff.data.is_empty() && !src_path.is_empty() && FileAccess.file_exists(src_path):
			ff.data = FileAccess.get_file_as_bytes(src_path)
		var fbs : Array[Font] = []
		for fb : Font in ff.fallbacks:
			if fb != null:
				fbs.append(_detach_font(fb))
		ff.fallbacks = fbs
	elif dup is FontVariation:
		var fv : FontVariation = dup as FontVariation
		if fv.base_font != null:
			fv.base_font = _detach_font(fv.base_font)
	return dup


static func load_theme_copy(source_path : String = "", allowed_res : Dictionary = {}) -> Dictionary:
	var path : String = source_path if !source_path.is_empty() else Library.THEME_DEFAULT
	if !ResourceLoader.exists(path) && !FileAccess.file_exists(path):
		return _err("Theme file not found: " + path)
	# Trusted host res:// and uid:// paths may be binary-exported in release builds; only text-validate external files.
	if !_is_trusted_host_path(path):
		var check : Dictionary = _validate_safe_tres(path, allowed_res, true, {})
		if !bool(check.get("ok", false)):
			return check
	var res : Resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if !(res is Theme):
		return _err("Resource is not a valid Godot Theme: " + path.get_file())
	var theme : Theme = clone_self_contained(res as Theme)
	var name : String = theme.resource_name.strip_edges()
	if name.is_empty():
		name = path.get_file().get_basename().replace("_", " ").strip_edges()
	return { "ok": true, "theme": theme, "name": name if !name.is_empty() else "Custom Theme", "path": path }


static func sanitize_filename(display_name : String) -> String:
	var out : String = ""
	var prev_us : bool = false
	for i : int in display_name.strip_edges().length():
		var ch : String = display_name.strip_edges()[i]
		var code : int = ch.unicode_at(0)
		if code < 32 || UNSAFE_CHARS.contains(ch):
			continue
		if ch in [" ", "\t", "-", "_"]:
			if !prev_us && !out.is_empty():
				out += "_"
				prev_us = true
		else:
			out += ch
			prev_us = false
	out = out.lstrip("._").rstrip("._")
	return out if !out.is_empty() else "Custom_Theme"


static func get_module_id(display_name : String) -> String:
	var clean : String = display_name.strip_edges()
	if clean.is_empty():
		clean = "Custom Theme"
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
	return ("theme_%s_%s" % [ascii, h]) if !ascii.is_empty() else ("theme_%s" % h)


static func is_user_theme_path(path : String) -> bool:
	if path.is_empty():
		return false
	return path.replace("\\", "/").begins_with(Settings.get_themes_path().replace("\\", "/") + "/") && path.ends_with(".tres")


static func get_save_path(display_name : String) -> String:
	return Settings.get_themes_path().path_join(sanitize_filename(display_name) + ".tres")


static func is_reserved_theme_name(display_name : String) -> bool:
	var reg_lower : String = sanitize_filename(display_name).replace("_", " ").to_lower()
	if reg_lower == "default":
		return true
	var themes : Dictionary = Settings.get_themes()
	for existing : String in themes.keys():
		if existing.is_empty():
			continue
		if existing.to_lower() == reg_lower && !is_user_theme_path(str(themes[existing])):
			return true
	return false


static func save_to_gozen(theme : Theme, display_name : String) -> Dictionary:
	var clean_name : String = display_name.strip_edges()
	if clean_name.is_empty():
		return _err("Enter a theme name before saving.")
	var stem : String = sanitize_filename(clean_name)
	var reg_name : String = stem.replace("_", " ")
	var themes_dir : String = Settings.get_themes_path()
	var save_path : String = themes_dir.path_join(stem + ".tres")
	var shadowed_by_module : bool = is_reserved_theme_name(clean_name)
	# Block 'Default' always, and block creating a brand-new user theme that shadows a module theme.
	# Allow updating an existing user .tres so installing your own exported pack never locks your source file.
	if reg_name.to_lower() == "default" || (shadowed_by_module && !FileAccess.file_exists(save_path)):
		return _err("'%s' is reserved by a built-in or module theme. Choose a different name." % reg_name)

	if !DirAccess.dir_exists_absolute(themes_dir):
		var mk_err : int = DirAccess.make_dir_recursive_absolute(themes_dir)
		if mk_err != OK && mk_err != ERR_ALREADY_EXISTS:
			return _err("Could not create GoZen themes directory.")

	var saved : Dictionary = export_tres(theme, reg_name, save_path)
	if !bool(saved.get("ok", false)):
		return saved

	# Refresh Godot's resource cache so Settings.apply_theme() picks up edits immediately.
	ResourceLoader.load(save_path, "", ResourceLoader.CACHE_MODE_REPLACE)
	for existing : String in Settings.custom_themes.keys():
		if str(Settings.custom_themes[existing]) == save_path && existing != reg_name:
			Settings.custom_themes.erase(existing)
	if !shadowed_by_module:
		Settings.custom_themes[reg_name] = save_path
	return { "ok": true, "path": save_path, "name": reg_name, "shadowed": shadowed_by_module }


static func delete_custom_theme(theme_name : String) -> Dictionary:
	if !Settings.custom_themes.has(theme_name):
		return _err("Theme '%s' is not registered." % theme_name)
	return delete_user_theme_path(str(Settings.custom_themes[theme_name]))


static func delete_user_theme_path(path : String) -> Dictionary:
	if !is_user_theme_path(path):
		return _err("Only user themes in GoZen's themes folder can be deleted.")
	if FileAccess.file_exists(path) && DirAccess.remove_absolute(path) != OK:
		return _err("Failed to delete file.")
	for existing : String in Settings.custom_themes.keys():
		if str(Settings.custom_themes[existing]) == path:
			Settings.custom_themes.erase(existing)
	if Settings.get_theme_path() == path:
		Settings.set_theme_path(Library.THEME_DEFAULT)
		Settings.save()
	return { "ok": true, "path": path }


static func export_tres(theme : Theme, display_name : String, out_path : String) -> Dictionary:
	var target : String = out_path.strip_edges()
	if target.is_empty():
		return _err("No export path chosen.")
	if !target.to_lower().ends_with(".tres"):
		target += ".tres"
	var to_save : Theme = clone_self_contained(theme)
	to_save.resource_name = display_name.strip_edges()
	var err : int = ResourceSaver.save(to_save, target)
	return { "ok": true, "path": target } if err == OK else _err("Failed to save .tres (error %d)." % err)


static func export_gzmodule(theme : Theme, display_name : String, author : String, description : String, out_path : String) -> Dictionary:
	var clean_name : String = display_name.strip_edges()
	if clean_name.is_empty():
		clean_name = "Custom Theme"
	var target : String = out_path.strip_edges()
	if target.is_empty():
		return _err("No export path chosen.")
	if !target.to_lower().ends_with(".gzmodule"):
		target += ".gzmodule"

	# GoZen's ModuleManager matches an installed pack to its folder by file name, so the
	# internal folder must equal the file's base name for updates and uninstall to work.
	var mod_id : String = target.get_file().get_basename()
	if !_is_valid_module_folder(mod_id) || _is_other_module(mod_id):
		mod_id = get_module_id(clean_name)
		target = target.get_base_dir().path_join(mod_id + ".gzmodule")
	var virt_root : String = "res://modules/" + mod_id
	var tmp_dir : String = OS.get_cache_dir().path_join("gozen_theme_pack_%d" % Time.get_ticks_usec())
	if DirAccess.make_dir_recursive_absolute(tmp_dir) != OK:
		return _err("Failed to create temporary export folder.")

	# Use a fixed 'theme.tres' filename so a theme named 'Module' never collides with module.tres.
	var theme_file : String = tmp_dir.path_join("theme.tres")
	var module_file : String = tmp_dir.path_join("module.tres")
	var res : Dictionary = export_tres(theme, clean_name, theme_file)
	if !bool(res.get("ok", false)):
		_cleanup_dir(tmp_dir)
		return res

	var mod_author : String = author.strip_edges() if !author.strip_edges().is_empty() else "Custom"
	var mod_desc : String = description.strip_edges() if !description.strip_edges().is_empty() else ("Custom GoZen theme: %s" % clean_name)
	var mf : FileAccess = FileAccess.open(module_file, FileAccess.WRITE)
	if mf == null:
		_cleanup_dir(tmp_dir)
		return _err("Failed to write module.tres.")
	mf.store_string("""[gd_resource type="Resource" script_class="GoZenModule" format=3]

[ext_resource type="Script" uid="%s" path="%s" id="1_mod"]
[ext_resource type="Script" uid="%s" path="%s" id="2_theme_cls"]
[ext_resource type="Theme" path="%s/theme.tres" id="3_theme_res"]

[sub_resource type="Resource" id="Resource_theme"]
script = ExtResource("2_theme_cls")
theme = ExtResource("3_theme_res")

[resource]
script = ExtResource("1_mod")
name = %s
description = %s
author = %s
version = "1.0"
custom_themes = Array[ExtResource("2_theme_cls")]([SubResource("Resource_theme")])
""" % [MODULE_SCRIPT_UID, MODULE_SCRIPT_PATH, MODULE_THEME_SCRIPT_UID, MODULE_THEME_SCRIPT_PATH, virt_root, JSON.stringify(clean_name), JSON.stringify(mod_desc), JSON.stringify(mod_author)])
	mf.close()

	var packer := PCKPacker.new()
	var err : int = packer.pck_start(target)
	if err == OK:
		packer.add_file(virt_root + "/module.tres", module_file)
		packer.add_file(virt_root + "/theme.tres", theme_file)
		err = packer.flush()
	_cleanup_dir(tmp_dir)
	return { "ok": true, "path": target, "module_id": mod_id } if err == OK else _err("Failed to write .gzmodule pack (error %d)." % err)


# True when another installed module already uses this folder (for example gozen_theme itself).
# Only folders of earlier theme exports, which contain theme.tres, may be updated.
static func _is_other_module(folder : String) -> bool:
	var root : String = "res://modules/" + folder
	return ResourceLoader.exists(root + "/module.tres") && !FileAccess.file_exists(root + "/theme.tres")


static func _is_valid_module_folder(folder : String) -> bool:
	if folder.is_empty() || folder.length() > 128 || folder.begins_with(".") || folder.begins_with("-"):
		return false
	for ch : String in folder:
		var u : int = ch.unicode_at(0)
		if !((u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || ch == "_" || ch == "-"):
			return false
	return true


static func import_file(path : String) -> Dictionary:
	var lower : String = path.to_lower()
	if lower.begins_with("uid://") || lower.ends_with(".tres"):
		return load_theme_copy(path)
	if lower.ends_with(".gzmodule") || lower.ends_with(".pck"):
		return _import_from_pck(path)
	return _err("Unsupported file type. Select a .tres or .gzmodule file.")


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

	var entries : Array[Dictionary] = []
	var total_bytes : int = 0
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
		total_bytes += size
		if total_bytes > MAX_PCK_TOTAL_BYTES:
			f.close()
			return _err("Module pack exceeds safe size limit.")
		var rel : String = entry_path.replace("\\", "/").trim_prefix("res://").lstrip("/")
		if rel.is_empty() || rel.contains(".."):
			continue
		entries.append({ "rel": rel, "ofs": file_base + ofs, "size": size })

	var tmp_dir : String = OS.get_cache_dir().path_join("gozen_theme_import_%d" % Time.get_ticks_usec())
	var tmp_root_norm : String = tmp_dir.simplify_path() + "/"
	DirAccess.make_dir_recursive_absolute(tmp_dir)

	# Extract all pack files so bundled fonts, textures, and StyleBoxes resolve cleanly on import.
	var extracted : Dictionary = {} # "res://<rel>" -> abs tmp path
	var theme_files : Array[String] = []
	for entry : Dictionary in entries:
		var abs_path : String = tmp_dir.path_join(str(entry["rel"])).simplify_path()
		if !abs_path.begins_with(tmp_root_norm):
			continue
		DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
		f.seek(int(entry["ofs"]))
		var bytes : PackedByteArray = f.get_buffer(int(entry["size"]))
		var wf : FileAccess = FileAccess.open(abs_path, FileAccess.WRITE)
		if wf == null:
			continue
		wf.store_buffer(bytes)
		wf.close()
		extracted["res://" + str(entry["rel"])] = abs_path
		if str(entry["rel"]).to_lower().ends_with(".tres"):
			var head : String = bytes.slice(0, mini(bytes.size(), 128)).get_string_from_utf8()
			if head.contains('type="Theme"'):
				theme_files.append(abs_path)
	f.close()

	# Wrap extracted raw images/fonts as loadable .res resources and follow safe .import remaps.
	var generated_res : Dictionary = _prepare_extracted_assets(extracted)

	# Rewrite res:// ext_resource paths in extracted .tres files to point to sibling extracted files.
	for abs_path : String in extracted.values():
		if abs_path.to_lower().ends_with(".tres"):
			_rewrite_extracted_refs(abs_path, extracted)

	var result : Dictionary = _err("No Godot Theme (.tres) found inside " + pck_path.get_file())
	for tf : String in theme_files:
		var loaded : Dictionary = load_theme_copy(tf, generated_res)
		if bool(loaded.get("ok", false)):
			result = loaded
			break
		result = loaded
	_cleanup_dir(tmp_dir)
	return result


static func _prepare_extracted_assets(extracted : Dictionary) -> Dictionary:
	var generated_res : Dictionary = {}
	# Follow Godot .import remaps only to verified safe texture artifacts (GST2 .ctex), never arbitrary binary .res.
	for virt : String in extracted.keys():
		if !virt.to_lower().ends_with(".import"):
			continue
		var cfg := ConfigFile.new()
		if cfg.load(str(extracted[virt])) != OK:
			continue
		var remapped : String = str(cfg.get_value("remap", "path", ""))
		if !remapped.is_empty() && extracted.has(remapped) && _is_safe_ctex(str(extracted[remapped])):
			extracted[virt.trim_suffix(".import")] = extracted[remapped]

	# Convert raw images/fonts so ResourceLoader can resolve them outside res://.
	for virt : String in extracted.keys():
		var abs_path : String = str(extracted[virt])
		var low : String = abs_path.to_lower()
		if low.ends_with(".png") || low.ends_with(".webp") || low.ends_with(".jpg") || low.ends_with(".jpeg") || low.ends_with(".svg"):
			var img := Image.new()
			var ok : bool = false
			if low.ends_with(".svg"):
				var svg_f : FileAccess = FileAccess.open(abs_path, FileAccess.READ)
				ok = svg_f != null && img.load_svg_from_string(svg_f.get_as_text()) == OK
				if svg_f != null:
					svg_f.close()
			else:
				ok = img.load(abs_path) == OK
			if ok && !img.is_empty():
				var res_path : String = abs_path + ".res"
				if ResourceSaver.save(ImageTexture.create_from_image(img), res_path) == OK:
					extracted[virt] = res_path
					generated_res[res_path] = true
		elif low.ends_with(".ttf") || low.ends_with(".otf") || low.ends_with(".woff") || low.ends_with(".woff2"):
			var ff := FontFile.new()
			ff.data = FileAccess.get_file_as_bytes(abs_path)
			if !ff.data.is_empty():
				var res_path : String = abs_path + ".res"
				if ResourceSaver.save(ff, res_path) == OK:
					extracted[virt] = res_path
					generated_res[res_path] = true
	return generated_res


static func _is_safe_ctex(path : String) -> bool:
	if !path.to_lower().ends_with(".ctex"):
		return false
	var f : FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var magic : String = f.get_buffer(4).get_string_from_ascii()
	f.close()
	return magic == "GST2"


static func _is_trusted_host_path(path : String) -> bool:
	return path.begins_with("res://") || path.begins_with("uid://")


static func _validate_safe_tres(path : String, allowed_res : Dictionary, require_theme : bool, visited : Dictionary) -> Dictionary:
	if _is_trusted_host_path(path):
		return { "ok": true }
	if visited.has(path):
		return { "ok": true }
	visited[path] = true
	if !path.to_lower().ends_with(".tres"):
		return _err("Only text Godot Theme (.tres) files can be imported safely.")
	var rf : FileAccess = FileAccess.open(path, FileAccess.READ)
	if rf == null:
		return _err("Could not read theme file: " + path.get_file())
	if rf.get_length() > MAX_PCK_ENTRY_BYTES:
		rf.close()
		return _err("Theme file exceeds safe size limit.")
	var text : String = rf.get_as_text()
	rf.close()

	# Parse the whole file the way Godot's text loader does (tags, quoted/spaced keys, nested values)
	# and accept only allowlisted tags, attributes, resource types, constructors and file extensions.
	var sc := TresScanner.new(text)
	var base_dir : String = path.get_base_dir()
	var tag_count : int = 0
	var in_body : bool = false
	while true:
		sc.skip_ws()
		if sc.eof():
			break
		if sc.peek() == "[":
			var tag : Dictionary = sc.read_tag()
			if tag.is_empty():
				return _err("Theme file rejected: malformed tag (%s)." % sc.error)
			var tag_name : String = str(tag["name"])
			var attrs : Dictionary = tag["attrs"]
			if !TAG_ATTRS.has(tag_name):
				return _err("Theme file rejected: '[%s]' sections are not allowed." % tag_name)
			for attr : String in attrs.keys():
				if !(TAG_ATTRS[tag_name] as Array).has(attr):
					return _err("Theme file rejected: unexpected '%s' attribute on [%s]." % [attr, tag_name])
			if (tag_count == 0) != (tag_name == "gd_resource"):
				return _err("Theme file rejected: invalid header.")
			tag_count += 1
			var tag_type : String = str(attrs.get("type", ""))
			match tag_name:
				"gd_resource":
					if (require_theme && tag_type != "Theme") || (!require_theme && !SAFE_TRES_TYPES.has(tag_type)):
						return _err("Theme file rejected: unsupported resource type '%s'." % tag_type)
					in_body = false
				"sub_resource":
					if !SAFE_TRES_TYPES.has(tag_type) || tag_type == "Theme":
						return _err("Theme file rejected: unsafe sub-resource type '%s'." % tag_type)
					in_body = true
				"resource":
					in_body = true
				"ext_resource":
					in_body = false
					var ext_chk : Dictionary = _check_ext_resource(attrs, base_dir, allowed_res, visited)
					if !bool(ext_chk.get("ok", false)):
						return ext_chk
			continue
		if !in_body:
			return _err("Theme file rejected: property outside a resource section.")
		var key : String = sc.read_key()
		if !sc.error.is_empty():
			return _err("Theme file rejected: %s." % sc.error)
		if key.to_lower() == "script":
			return _err("Theme file rejected: script assignments are not allowed.")
		if !sc.read_value():
			return _err("Theme file rejected: %s." % sc.error)
	if tag_count == 0:
		return _err("Theme file is empty or invalid.")
	return { "ok": true }


static func _check_ext_resource(attrs : Dictionary, base_dir : String, allowed_res : Dictionary, visited : Dictionary) -> Dictionary:
	var ext_type : String = str(attrs.get("type", ""))
	if !SAFE_TRES_TYPES.has(ext_type):
		return _err("Theme file rejected: unsafe external resource type '%s'." % ext_type)
	# Godot prefers a registered uid over the path, so validate whichever target it would load.
	var ext_uid : String = str(attrs.get("uid", ""))
	if ext_uid.begins_with("uid://"):
		var uid_id : int = ResourceUID.text_to_id(ext_uid)
		if uid_id != ResourceUID.INVALID_ID && ResourceUID.has_id(uid_id):
			var uid_chk : Dictionary = _check_ext_target(ResourceUID.get_id_path(uid_id), allowed_res, visited)
			if !bool(uid_chk.get("ok", false)):
				return uid_chk
	var ext_path : String = str(attrs.get("path", ""))
	if ext_path.is_empty():
		return _err("Theme file rejected: external resource without a path.")
	return _check_ext_target(_resolve_ext_path(ext_path, base_dir), allowed_res, visited)


static func _check_ext_target(target : String, allowed_res : Dictionary, visited : Dictionary) -> Dictionary:
	if !_is_safe_ext_path(target, allowed_res):
		return _err("Theme file rejected: unsafe external resource '%s'." % target.get_file())
	if target.to_lower().ends_with(".tres") && !_is_trusted_host_path(target):
		if !FileAccess.file_exists(target):
			return _err("Theme file rejected: referenced file '%s' is missing." % target.get_file())
		return _validate_safe_tres(target, allowed_res, false, visited)
	return { "ok": true }


static func _resolve_ext_path(ext_path : String, base_dir : String) -> String:
	if ext_path.begins_with("uid://"):
		var uid_id : int = ResourceUID.text_to_id(ext_path)
		return ResourceUID.get_id_path(uid_id) if uid_id != ResourceUID.INVALID_ID && ResourceUID.has_id(uid_id) else ext_path
	# Matches Godot's text loader: relative paths resolve against the referencing file's folder.
	if ext_path.contains("://") || ext_path.is_absolute_path():
		return ext_path
	return base_dir.path_join(ext_path).simplify_path()


static func _is_safe_ext_path(ext_path : String, allowed_res : Dictionary) -> bool:
	var low : String = ext_path.to_lower()
	if low.ends_with(".tres"):
		return true
	if low.ends_with(".res"):
		return allowed_res.has(ext_path)
	if low.ends_with(".ctex"):
		return _is_safe_ctex(ext_path)
	for ext : String in SAFE_RAW_EXTS:
		if low.ends_with(ext):
			return true
	return false


static func _rewrite_extracted_refs(tres_path : String, extracted : Dictionary) -> void:
	var rf : FileAccess = FileAccess.open(tres_path, FileAccess.READ)
	if rf == null:
		return
	var text : String = rf.get_as_text()
	rf.close()
	var tag_re := RegEx.create_from_string("\\[ext_resource\\b[^\\]]*\\]")
	var uid_re := RegEx.create_from_string("\\s*uid=\"[^\"]*\"")
	var out : String = ""
	var last : int = 0
	var changed : bool = false
	for m : RegExMatch in tag_re.search_all(text):
		var tag : String = m.get_string()
		for virt : String in extracted.keys():
			var needle : String = 'path="%s"' % virt
			if tag.contains(needle):
				# Drop the uid so Godot loads the extracted copy instead of an installed module's file.
				tag = uid_re.sub(tag.replace(needle, 'path="%s"' % str(extracted[virt])), "", true)
				changed = true
				break
		out += text.substr(last, m.get_start() - last) + tag
		last = m.get_end()
	out += text.substr(last)
	if changed:
		var wf : FileAccess = FileAccess.open(tres_path, FileAccess.WRITE)
		if wf != null:
			wf.store_string(out)
			wf.close()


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


# Minimal tokenizer mirroring Godot's VariantParser for text resources, used only to validate imports.
class TresScanner:
	const MAX_DEPTH : int = 64
	var text : String
	var pos : int = 0
	var depth : int = 0
	var error : String = ""

	func _init(src : String) -> void:
		text = src

	func eof() -> bool:
		return pos >= text.length()

	func peek(offset : int = 0) -> String:
		var i : int = pos + offset
		return text[i] if i < text.length() else ""

	func fail(msg : String) -> bool:
		if error.is_empty():
			error = msg
		return false

	func skip_ws() -> void:
		while !eof():
			var c : String = text[pos]
			if c == ";":
				while !eof() && text[pos] != "\n":
					pos += 1
			elif c.unicode_at(0) <= 32:
				pos += 1
			else:
				return

	static func is_ident_char(c : String, first : bool) -> bool:
		if c.is_empty():
			return false
		var u : int = c.unicode_at(0)
		if (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || u == 95:
			return true
		return !first && u >= 48 && u <= 57

	func read_ident() -> String:
		var start : int = pos
		if !is_ident_char(peek(), true):
			return ""
		while is_ident_char(peek(), false):
			pos += 1
		return text.substr(start, pos - start)

	func read_string() -> String:
		pos += 1 # opening quote
		var out : String = ""
		while !eof():
			var c : String = text[pos]
			pos += 1
			if c == '"':
				return out
			if c != "\\":
				out += c
				continue
			if eof():
				break
			var e : String = text[pos]
			pos += 1
			match e:
				"n": out += "\n"
				"t": out += "\t"
				"r": out += "\r"
				"u", "U":
					var n : int = 4 if e == "u" else 6
					var hex : String = text.substr(pos, n)
					if hex.length() != n || !hex.is_valid_hex_number():
						fail("invalid unicode escape")
						return ""
					out += String.chr(hex.hex_to_int())
					pos += n
				_: out += e
		fail("unterminated string")
		return ""

	# Property names: Godot ignores whitespace and comments inside bare keys and accepts quoted keys.
	func read_key() -> String:
		var key : String = ""
		while !eof():
			var c : String = text[pos]
			if c == "=":
				pos += 1
				if key.is_empty():
					fail("empty property name")
				return key
			if c == ";":
				while !eof() && text[pos] != "\n":
					pos += 1
			elif c == '"':
				key += read_string()
				if !error.is_empty():
					return ""
			else:
				if c.unicode_at(0) > 32:
					key += c
				pos += 1
		fail("property without a value")
		return ""

	func read_tag() -> Dictionary:
		pos += 1 # '['
		skip_ws()
		var tag_name : String = read_ident()
		if tag_name.is_empty():
			fail("missing tag name")
			return {}
		var attrs : Dictionary = {}
		while true:
			skip_ws()
			var c : String = peek()
			if c.is_empty():
				fail("unterminated tag")
				return {}
			if c == "]":
				pos += 1
				return { "name": tag_name, "attrs": attrs }
			var key : String = read_ident()
			skip_ws()
			if key.is_empty() || peek() != "=" || attrs.has(key):
				fail("bad attribute in [%s]" % tag_name)
				return {}
			pos += 1
			skip_ws()
			if peek() == '"':
				attrs[key] = read_string()
				if !error.is_empty():
					return {}
			else:
				var start : int = pos
				while is_ident_char(peek(), false):
					pos += 1
				if pos == start:
					fail("unsupported value for '%s'" % key)
					return {}
				attrs[key] = text.substr(start, pos - start)
		return {}

	func read_value() -> bool:
		skip_ws()
		var c : String = peek()
		if c.is_empty():
			return fail("missing value")
		if c == "[" || c == "{" || c == "(":
			return read_group()
		if c == '"' || ((c == "&" || c == "^") && peek(1) == '"'):
			if c != '"':
				pos += 1
			read_string()
			return error.is_empty()
		if is_ident_char(c, true):
			var ident : String = read_ident()
			skip_ws()
			if (ident == "Array" || ident == "Dictionary") && peek() == "[":
				if !read_group():
					return false
				skip_ws()
			if peek() == "(":
				if !SAFE_CALLS.has(ident):
					return fail("'%s(...)' values are not allowed" % ident)
				return read_group()
			return true
		var start : int = pos
		if c == "-" || c == "+" || c == ".":
			pos += 1
		while !eof() && "0123456789abcdefABCDEFxX.+-_".contains(text[pos]):
			pos += 1
		var num : String = text.substr(start, pos - start)
		for d : String in "0123456789":
			if num.contains(d):
				return true
		return fail("unexpected character '%s'" % c)

	func read_group() -> bool:
		var open : String = text[pos]
		var close : String = "]" if open == "[" else ("}" if open == "{" else ")")
		pos += 1
		depth += 1
		if depth > MAX_DEPTH:
			return fail("values nested too deeply")
		while true:
			skip_ws()
			var c : String = peek()
			if c.is_empty():
				return fail("unterminated value")
			if c == close:
				pos += 1
				depth -= 1
				return true
			if c == "," || c == ":":
				pos += 1
				continue
			if !read_value():
				return false
		return false
