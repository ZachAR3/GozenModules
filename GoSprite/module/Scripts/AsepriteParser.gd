extends RefCounted


const AsepriteDocument = preload("res://modules/gosprite/Scripts/AsepriteDocument.gd")


# Constants

const BINARY_EXTS : PackedStringArray = ["ase", "aseprite"]
const JSON_EXTS : PackedStringArray = ["json", "aseprite-data"]
const FLIC_EXTS : PackedStringArray = ["fli", "flc"]


# Public API

static func is_supported_file(path : String) -> bool:
	if path.is_empty() || !FileAccess.file_exists(path):
		return false
	var ext : String = path.get_extension().to_lower()
	if ext in BINARY_EXTS || ext in FLIC_EXTS:
		return true
	return ext in JSON_EXTS && _is_aseprite_json(path)


static func parse_file(path : String) -> AsepriteDocument:
	if path.is_empty() || !FileAccess.file_exists(path):
		return null
	var ext : String = path.get_extension().to_lower()
	if ext in BINARY_EXTS:
		return _parse_aseprite(path)
	if ext in JSON_EXTS:
		return _parse_json(path)
	if ext in FLIC_EXTS:
		return _parse_flic(path)
	return null


# Binary parser (.ase / .aseprite)

static func _parse_aseprite(path : String) -> AsepriteDocument:
	var raw : PackedByteArray = FileAccess.get_file_as_bytes(path)
	if raw.size() < 128:
		return null

	var spb := StreamPeerBuffer.new()
	spb.data_array = raw
	spb.get_u32() # File size
	if spb.get_u16() != 0xA5E0:
		return null

	var doc := AsepriteDocument.new()
	doc.source_path = path
	doc.format = "aseprite"

	var frame_count : int = spb.get_u16()
	doc.width = spb.get_u16()
	doc.height = spb.get_u16()
	doc.color_depth = spb.get_u16()
	var header_flags : int = spb.get_u32()
	var layer_opacity_valid : bool = (header_flags & 1) != 0
	var default_speed : int = maxi(1, spb.get_u16())

	spb.seek(28)
	doc.transparent_index = spb.get_u8()
	spb.seek(32)
	var color_count : int = spb.get_u16()
	doc.palette.resize(color_count if color_count > 0 else 256)
	spb.seek(128)

	var has_new_palette := false
	for _f : int in frame_count:
		if spb.get_position() + 16 > raw.size():
			break

		var frame_start : int = spb.get_position()
		var frame_bytes : int = spb.get_u32()
		if spb.get_u16() != 0xF1FA:
			break

		var old_chunks : int = spb.get_u16()
		var duration_ms : int = spb.get_u16()
		if duration_ms <= 0:
			duration_ms = default_speed
		spb.get_u16()
		var new_chunks : int = spb.get_u32()
		var chunk_count : int = new_chunks if new_chunks != 0 else old_chunks

		var cels : Array = []
		for _c : int in chunk_count:
			if spb.get_position() + 6 > raw.size():
				break
			var chunk_start : int = spb.get_position()
			var chunk_size : int = spb.get_u32()
			var chunk_type : int = spb.get_u16()
			var chunk_end : int = mini(raw.size(), chunk_start + maxi(6, chunk_size))

			match chunk_type:
				0x2019:
					has_new_palette = true
					_read_new_palette(spb, doc)
				0x0004:
					if !has_new_palette:
						_read_old_palette(spb, doc, false)
				0x0011:
					if !has_new_palette:
						_read_old_palette(spb, doc, true)
				0x2004:
					_read_layer(spb, doc, layer_opacity_valid)
				0x2005:
					var cel : Dictionary = _read_cel(spb, chunk_end)
					if !cel.is_empty():
						cels.append(cel)
				0x2018:
					_read_tags(spb, doc)
				0x2022:
					_read_slice(spb, doc)
				0x2023:
					_read_tileset(spb, doc)

			spb.seek(chunk_end)

		doc.frames.append({ "duration_ms": duration_ms, "cels": cels })
		spb.seek(mini(raw.size(), frame_start + maxi(16, frame_bytes)))

	# Decode pixel buffers after reading all frames so the final palette is ready
	for ts : Dictionary in doc.tilesets.values():
		var px : PackedByteArray = ts.get("raw_pixels", PackedByteArray())
		if !px.is_empty():
			ts["image"] = _pixels_to_image(px, int(ts["tile_width"]), int(ts["tile_height"]) * int(ts["tile_count"]), doc.color_depth, doc.palette, doc.transparent_index, false)
		ts.erase("raw_pixels")

	for frame_data : Dictionary in doc.frames:
		for cel : Dictionary in frame_data["cels"]:
			if !cel.has("raw_pixels"):
				continue
			var lidx : int = int(cel.get("layer_index", -1))
			var is_bg : bool = lidx >= 0 && lidx < doc.layers.size() && bool(doc.layers[lidx].get("is_background", false))
			cel["image"] = _pixels_to_image(cel["raw_pixels"] as PackedByteArray, int(cel["width"]), int(cel["height"]), doc.color_depth, doc.palette, doc.transparent_index, is_bg)
			cel.erase("raw_pixels")

	return doc


static func _read_str(spb : StreamPeerBuffer) -> String:
	var length : int = spb.get_u16()
	return (spb.get_data(length)[1] as PackedByteArray).get_string_from_utf8() if length > 0 else ""


static func _read_new_palette(spb : StreamPeerBuffer, doc : AsepriteDocument) -> void:
	var new_size : int = spb.get_u32()
	var first : int = spb.get_u32()
	var last : int = spb.get_u32()
	spb.seek(spb.get_position() + 8)
	doc.palette.resize(maxi(doc.palette.size(), maxi(new_size, last + 1)))
	for i : int in range(first, last + 1):
		var flags : int = spb.get_u16()
		var r : int = spb.get_u8()
		var g : int = spb.get_u8()
		var b : int = spb.get_u8()
		var a : int = spb.get_u8()
		if (flags & 1) != 0:
			_read_str(spb)
		doc.palette[i] = Color(r / 255.0, g / 255.0, b / 255.0, a / 255.0)


static func _read_old_palette(spb : StreamPeerBuffer, doc : AsepriteDocument, scale_64 : bool) -> void:
	var idx : int = 0
	for _p : int in spb.get_u16():
		idx += spb.get_u8()
		var count : int = spb.get_u8()
		if count == 0:
			count = 256
		doc.palette.resize(maxi(doc.palette.size(), idx + count))
		for _c : int in count:
			var div : float = 63.0 if scale_64 else 255.0
			doc.palette[idx] = Color(spb.get_u8() / div, spb.get_u8() / div, spb.get_u8() / div, 1.0)
			idx += 1


static func _read_layer(spb : StreamPeerBuffer, doc : AsepriteDocument, opacity_valid : bool) -> void:
	var flags : int = spb.get_u16()
	var layer_type : int = spb.get_u16()
	var child_level : int = spb.get_u16()
	spb.seek(spb.get_position() + 4) # Default width/height
	var blend_mode : int = spb.get_u16()
	var opacity : int = spb.get_u8()
	if !opacity_valid:
		opacity = 255
	spb.seek(spb.get_position() + 3)
	var layer_name : String = _read_str(spb)
	var tileset_idx : int = spb.get_u32() if layer_type == 2 else -1

	doc.layers.append({
		"index": doc.layers.size(), "name": layer_name, "visible": (flags & 1) != 0,
		"is_background": (flags & 8) != 0, "is_reference": (flags & 64) != 0, "type": layer_type, "child_level": child_level,
		"blend_mode": blend_mode, "opacity": opacity, "tileset_index": tileset_idx,
	})


static func _read_cel(spb : StreamPeerBuffer, chunk_end : int) -> Dictionary:
	var cel : Dictionary = {
		"layer_index": spb.get_u16(), "x": spb.get_16(), "y": spb.get_16(),
		"opacity": spb.get_u8(), "type": spb.get_u16(), "z_index": spb.get_16(),
	}
	spb.seek(spb.get_position() + 5)

	match int(cel["type"]):
		0, 2:
			var w : int = spb.get_u16()
			var h : int = spb.get_u16()
			var rem : int = chunk_end - spb.get_position()
			if w > 0 && h > 0 && rem > 0:
				var data : PackedByteArray = spb.get_data(rem)[1]
				cel["width"] = w
				cel["height"] = h
				cel["raw_pixels"] = data if int(cel["type"]) == 0 else _decompress(data)
		1:
			cel["linked_frame"] = spb.get_u16()
		3:
			cel["tile_width"] = spb.get_u16()
			cel["tile_height"] = spb.get_u16()
			var bpt : int = spb.get_u16()
			cel["mask_id"] = spb.get_u32()
			cel["mask_x"] = spb.get_u32()
			cel["mask_y"] = spb.get_u32()
			cel["mask_d"] = spb.get_u32()
			spb.seek(spb.get_position() + 10)
			var rem : int = chunk_end - spb.get_position()
			if rem > 0:
				cel["tiles"] = _unpack_tiles(_decompress(spb.get_data(rem)[1] as PackedByteArray), bpt)
	return cel


static func _read_tags(spb : StreamPeerBuffer, doc : AsepriteDocument) -> void:
	var count : int = spb.get_u16()
	spb.seek(spb.get_position() + 8)
	for _i : int in count:
		var from_f : int = spb.get_u16()
		var to_f : int = spb.get_u16()
		var dir : int = spb.get_u8()
		var rep : int = spb.get_u16()
		spb.seek(spb.get_position() + 6)
		var col := Color(spb.get_u8() / 255.0, spb.get_u8() / 255.0, spb.get_u8() / 255.0, 1.0)
		spb.get_u8()
		doc.tags.append({ "name": _read_str(spb), "from": from_f, "to": to_f, "direction": dir, "repeat": rep, "color": col })


static func _read_slice(spb : StreamPeerBuffer, doc : AsepriteDocument) -> void:
	var keys : int = spb.get_u32()
	var flags : int = spb.get_u32()
	spb.get_u32()
	var slice_name : String = _read_str(spb)
	if keys <= 0:
		return
	spb.get_u32() # First key frame index
	var bounds := Rect2i(spb.get_32(), spb.get_32(), spb.get_u32(), spb.get_u32())
	doc.slices.append({ "name": slice_name, "bounds": bounds })


static func _read_tileset(spb : StreamPeerBuffer, doc : AsepriteDocument) -> void:
	var tid : int = spb.get_u32()
	var flags : int = spb.get_u32()
	var count : int = spb.get_u32()
	var tw : int = spb.get_u16()
	var th : int = spb.get_u16()
	spb.seek(spb.get_position() + 16) # Base index + reserved
	_read_str(spb) # Name
	if (flags & 1) != 0:
		spb.seek(spb.get_position() + 8)
	var px := PackedByteArray()
	if (flags & 2) != 0:
		var dlen : int = spb.get_u32()
		if dlen > 0:
			px = _decompress(spb.get_data(dlen)[1] as PackedByteArray)
	doc.tilesets[tid] = { "tile_count": count, "tile_width": tw, "tile_height": th, "raw_pixels": px }


static func _decompress(data : PackedByteArray) -> PackedByteArray:
	if data.is_empty():
		return PackedByteArray()
	var out : PackedByteArray = data.decompress_dynamic(-1, FileAccess.COMPRESSION_DEFLATE)
	if !out.is_empty() || data.size() <= 6:
		return out
	return data.slice(2, data.size() - 4).decompress_dynamic(-1, FileAccess.COMPRESSION_DEFLATE)


static func _unpack_tiles(data : PackedByteArray, bpt : int) -> PackedInt64Array:
	var b : int = maxi(1, bpt / 8)
	var out := PackedInt64Array()
	out.resize(data.size() / b)
	for i : int in out.size():
		var o : int = i * b
		out[i] = data[o] if b == 1 else (data.decode_u16(o) if b == 2 else data.decode_u32(o))
	return out


static func _pixels_to_image(px : PackedByteArray, w : int, h : int, depth : int, pal : PackedColorArray, trans_idx : int, is_bg : bool) -> Image:
	if w <= 0 || h <= 0:
		return null
	var count : int = w * h
	if depth == 32:
		return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, px.slice(0, count * 4)) if px.size() >= count * 4 else null

	var rgba := PackedByteArray()
	rgba.resize(count * 4)
	if depth == 16:
		for i : int in mini(count, px.size() / 2):
			var v : int = px[i * 2]
			var o : int = i * 4
			rgba[o] = v; rgba[o + 1] = v; rgba[o + 2] = v; rgba[o + 3] = px[i * 2 + 1]
	elif depth == 8:
		for i : int in mini(count, px.size()):
			var idx : int = px[i]
			if (!is_bg && idx == trans_idx) || idx >= pal.size():
				continue
			var c : Color = pal[idx]
			var o : int = i * 4
			rgba[o] = int(round(c.r * 255.0)); rgba[o + 1] = int(round(c.g * 255.0))
			rgba[o + 2] = int(round(c.b * 255.0)); rgba[o + 3] = int(round(c.a * 255.0))
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, rgba)


# Sprite sheet JSON parser (.json / .aseprite-data)

static func _is_aseprite_json(path : String) -> bool:
	var parsed : Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if !(parsed is Dictionary):
		return false
	var meta : Variant = (parsed as Dictionary).get("meta")
	if !(parsed as Dictionary).has("frames") || !(meta is Dictionary):
		return false
	var m : Dictionary = meta as Dictionary
	return str(m.get("app", "")).to_lower().contains("aseprite") || (m.has("image") && (m.has("frameTags") || m.has("size")))


static func _parse_json(path : String) -> AsepriteDocument:
	var parsed : Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if !(parsed is Dictionary):
		return null

	var root : Dictionary = parsed as Dictionary
	var meta : Dictionary = root.get("meta", {}) as Dictionary
	var img_path : String = _find_sheet_image(path, str(meta.get("image", "")))
	if img_path.is_empty():
		return null

	var sheet : Image = Image.load_from_file(img_path)
	if sheet == null || sheet.is_empty():
		return null
	if sheet.get_format() != Image.FORMAT_RGBA8:
		sheet.convert(Image.FORMAT_RGBA8)

	var entries : Array[Dictionary] = []
	var raw_frames : Variant = root.get("frames", [])
	if raw_frames is Array:
		entries.assign(raw_frames)
	elif raw_frames is Dictionary:
		# Keep file order, frameTags index into it
		for k : Variant in (raw_frames as Dictionary).keys():
			entries.append((raw_frames as Dictionary)[k] as Dictionary)

	if entries.is_empty():
		return null

	var doc := AsepriteDocument.new()
	doc.source_path = path
	doc.format = "spritesheet_json"

	for e : Dictionary in entries:
		var r : Dictionary = e.get("frame", {}) as Dictionary
		var ss : Dictionary = e.get("sourceSize", r) as Dictionary
		var sp : Dictionary = e.get("spriteSourceSize", { "x": 0, "y": 0 }) as Dictionary
		var rot : bool = bool(e.get("rotated", false))
		var fw : int = int(r.get("w", 0))
		var fh : int = int(r.get("h", 0))
		var sw : int = maxi(1, int(ss.get("w", fw)))
		var sh : int = maxi(1, int(ss.get("h", fh)))
		doc.width = maxi(doc.width, sw)
		doc.height = maxi(doc.height, sh)

		var region : Image = sheet.get_region(Rect2i(int(r.get("x", 0)), int(r.get("y", 0)), fh if rot else fw, fw if rot else fh))
		if rot:
			region.rotate_90(COUNTERCLOCKWISE)
		var frame_img := Image.create_empty(sw, sh, false, Image.FORMAT_RGBA8)
		frame_img.blit_rect(region, Rect2i(Vector2i.ZERO, region.get_size()), Vector2i(int(sp.get("x", 0)), int(sp.get("y", 0))))
		doc.frames.append({ "duration_ms": maxi(1, int(e.get("duration", 100))), "image": frame_img })

	for tag : Dictionary in meta.get("frameTags", []):
		var dir_map : Dictionary = { "reverse": 1, "pingpong": 2, "pingpong_reverse": 3 }
		doc.tags.append({
			"name": str(tag.get("name", "")), "from": int(tag.get("from", 0)),
			"to": int(tag.get("to", doc.frames.size() - 1)),
			"direction": int(dir_map.get(str(tag.get("direction", "")).to_lower(), 0)),
			"repeat": int(tag.get("repeat", 0)),
		})

	for sl : Dictionary in meta.get("slices", []):
		var ks : Array = sl.get("keys", [])
		if !ks.is_empty() && ks[0] is Dictionary:
			var b : Dictionary = (ks[0] as Dictionary).get("bounds", {}) as Dictionary
			doc.slices.append({ "name": str(sl.get("name", "")), "bounds": Rect2i(int(b.get("x", 0)), int(b.get("y", 0)), int(b.get("w", 0)), int(b.get("h", 0))) })

	return doc


static func _find_sheet_image(json_path : String, meta_image : String) -> String:
	for candidate : String in [json_path.get_base_dir().path_join(meta_image), meta_image]:
		if !meta_image.is_empty() && FileAccess.file_exists(candidate):
			return candidate
	for ext : String in ["png", "webp", "bmp", "jpg", "jpeg"]:
		var fallback : String = json_path.get_basename() + "." + ext
		if FileAccess.file_exists(fallback):
			return fallback
	return ""


# FLIC parser (.fli / .flc)

static func _parse_flic(path : String) -> AsepriteDocument:
	var raw : PackedByteArray = FileAccess.get_file_as_bytes(path)
	if raw.size() < 128:
		return null

	var spb := StreamPeerBuffer.new()
	spb.data_array = raw
	spb.get_u32()
	var magic : int = spb.get_u16()
	if magic != 0xAF11 && magic != 0xAF12:
		return null

	var doc := AsepriteDocument.new()
	doc.source_path = path
	doc.format = "flic"
	doc.color_depth = 8

	var frame_count : int = spb.get_u16()
	doc.width = spb.get_u16()
	doc.height = spb.get_u16()
	spb.seek(16)
	var speed : int = spb.get_u32()
	var default_ms : int = 100 if speed == 0 else (maxi(1, int(round(speed * 1000.0 / 70.0))) if magic == 0xAF11 else maxi(1, speed))

	doc.palette.resize(256)
	var canvas := PackedByteArray()
	canvas.resize(doc.width * doc.height)
	spb.seek(128)

	while doc.frames.size() < frame_count && spb.get_position() + 16 <= raw.size():
		var start : int = spb.get_position()
		var size : int = spb.get_u32()
		var ctype : int = spb.get_u16()
		var end_pos : int = mini(raw.size(), start + maxi(6, size))
		if ctype != 0xF1FA:
			spb.seek(end_pos)
			continue

		var subs : int = spb.get_u16()
		var delay : int = spb.get_u16()
		spb.seek(spb.get_position() + 6)
		for _s : int in subs:
			if spb.get_position() + 6 > end_pos:
				break
			var ss : int = spb.get_position()
			var sz : int = spb.get_u32()
			var st : int = spb.get_u16()
			var se : int = mini(end_pos, ss + maxi(6, sz))
			match st:
				4, 11: _read_old_palette(spb, doc, st == 11)
				13: canvas.fill(0)
				16:
					var buf : PackedByteArray = spb.get_data(mini(canvas.size(), se - spb.get_position()))[1]
					for i : int in buf.size():
						canvas[i] = buf[i]
				15: _flic_brun(spb, canvas, doc.width, doc.height, se)
				12: _flic_lc(spb, canvas, doc.width, doc.height, se)
				7: _flic_ss2(spb, canvas, doc.width, doc.height, se)
			spb.seek(se)

		doc.frames.append({ "duration_ms": delay if delay > 0 else default_ms, "image": _pixels_to_image(canvas, doc.width, doc.height, 8, doc.palette, -1, true) })
		spb.seek(end_pos)

	return doc


static func _flic_brun(spb : StreamPeerBuffer, canvas : PackedByteArray, w : int, h : int, end_pos : int) -> void:
	for y : int in h:
		if spb.get_position() >= end_pos:
			return
		spb.get_u8()
		var x : int = 0
		while x < w:
			if spb.get_position() >= end_pos:
				return
			var n : int = spb.get_8()
			if n == 0:
				break
			if n < 0:
				for _i : int in -n:
					var lit : int = spb.get_u8()
					if x < w: canvas[y * w + x] = lit; x += 1
			else:
				var px : int = spb.get_u8()
				for _i : int in n:
					if x < w: canvas[y * w + x] = px; x += 1


static func _flic_lc(spb : StreamPeerBuffer, canvas : PackedByteArray, w : int, h : int, end_pos : int) -> void:
	var y0 : int = spb.get_u16()
	for i : int in spb.get_u16():
		var y : int = y0 + i
		if y >= h || spb.get_position() >= end_pos:
			break
		var x : int = 0
		for _p : int in spb.get_u8():
			if spb.get_position() >= end_pos:
				return
			x += spb.get_u8()
			var n : int = spb.get_8()
			if n >= 0:
				for _k : int in n:
					var lit : int = spb.get_u8()
					if x < w: canvas[y * w + x] = lit; x += 1
			else:
				var px : int = spb.get_u8()
				for _k : int in -n:
					if x < w: canvas[y * w + x] = px; x += 1


static func _flic_ss2(spb : StreamPeerBuffer, canvas : PackedByteArray, w : int, h : int, end_pos : int) -> void:
	var lines : int = spb.get_u16()
	var y : int = 0
	var done : int = 0
	while done < lines && y < h:
		if spb.get_position() + 2 > end_pos:
			return
		var word : int = spb.get_u16()
		var op : int = (word >> 14) & 3
		if op == 3:
			y += maxi(1, -(word - 65536) if word >= 32768 else -word)
			continue
		if op == 2:
			if w > 0: canvas[y * w + w - 1] = word & 0xFF
			continue
		var x : int = 0
		for _p : int in word:
			if spb.get_position() >= end_pos:
				return
			x += spb.get_u8()
			var n : int = spb.get_8()
			var pairs : int = n if n >= 0 else -n
			var b0 : int = 0
			var b1 : int = 0
			if n < 0:
				b0 = spb.get_u8(); b1 = spb.get_u8()
			for _k : int in pairs:
				if n >= 0:
					b0 = spb.get_u8(); b1 = spb.get_u8()
				if x < w: canvas[y * w + x] = b0; x += 1
				if x < w: canvas[y * w + x] = b1; x += 1
		y += 1
		done += 1
