extends RefCounted


enum Direction { FORWARD = 0, REVERSE = 1, PING_PONG = 2, PING_PONG_REVERSE = 3 }
enum BlendMode {
	NORMAL = 0, MULTIPLY = 1, SCREEN = 2, OVERLAY = 3, DARKEN = 4, LIGHTEN = 5,
	COLOR_DODGE = 6, COLOR_BURN = 7, HARD_LIGHT = 8, SOFT_LIGHT = 9, DIFFERENCE = 10,
	EXCLUSION = 11, HUE = 12, SATURATION = 13, COLOR = 14, LUMINOSITY = 15,
	ADDITION = 16, SUBTRACT = 17, DIVIDE = 18,
}

var source_path : String = ""
var format : String = "aseprite"
var width : int = 0
var height : int = 0
var color_depth : int = 32
var transparent_index : int = 0
var palette := PackedColorArray()
var layers : Array[Dictionary] = []
var tags : Array[Dictionary] = []
var slices : Array[Dictionary] = []
var frames : Array[Dictionary] = []
var tilesets : Dictionary = {}


func get_frame_count() -> int:
	return frames.size()


func find_tag(tag_name : String) -> Dictionary:
	return _find_by_name(tags, tag_name)


func find_slice(slice_name : String) -> Dictionary:
	return _find_by_name(slices, slice_name)


func get_tag_repeat(tag_name : String) -> int:
	var tag : Dictionary = find_tag(tag_name)
	return int(tag.get("repeat", 0)) if !tag.is_empty() else 0


func is_reference_layer(index : int) -> bool:
	return index >= 0 && index < layers.size() && bool(layers[index].get("is_reference", false))


static func sequence_duration_ms(seq : Array[Dictionary]) -> float:
	var total : float = 0.0
	for step : Dictionary in seq: total += float(step.get("duration_ms", 100))
	return total


static func step_at_time(seq : Array[Dictionary], time_ms : float) -> int:
	var acc : float = 0.0
	for i : int in seq.size():
		acc += float(seq[i].get("duration_ms", 100))
		if time_ms < acc: return i
	return seq.size() - 1


func get_playback_sequence(tag_name : String = "", direction_override : int = -1) -> Array[Dictionary]:
	var seq : Array[Dictionary] = []
	if frames.is_empty(): return seq
	var from_i : int = 0
	var to_i : int = frames.size() - 1
	var dir : int = Direction.FORWARD
	var tag : Dictionary = find_tag(tag_name)
	if !tag.is_empty():
		from_i = clampi(int(tag.get("from", 0)), 0, frames.size() - 1)
		to_i = clampi(int(tag.get("to", frames.size() - 1)), from_i, frames.size() - 1)
		dir = int(tag.get("direction", Direction.FORWARD))
	if direction_override >= 0: dir = direction_override

	var indices : Array[int] = []
	match dir:
		Direction.REVERSE: indices.assign(range(to_i, from_i - 1, -1))
		Direction.PING_PONG:
			indices.assign(range(from_i, to_i + 1))
			indices.append_array(range(to_i - 1, from_i, -1))
		Direction.PING_PONG_REVERSE:
			indices.assign(range(to_i, from_i - 1, -1))
			indices.append_array(range(from_i + 1, to_i))
		_: indices.assign(range(from_i, to_i + 1))
	for idx : int in indices:
		seq.append({ "frame_index": idx, "duration_ms": maxi(1, int(frames[idx].get("duration_ms", 100))) })
	return seq


func composite_frame(frame_index : int, layer_overrides : Dictionary = {}, include_hidden : bool = false, slice_name : String = "") -> Image:
	if frame_index < 0 || frame_index >= frames.size():
		return Image.create_empty(maxi(1, width), maxi(1, height), false, Image.FORMAT_RGBA8)
	var fd : Dictionary = frames[frame_index]
	var canvas : Image
	if fd.get("image") is Image:
		canvas = (fd["image"] as Image).duplicate() as Image
		if canvas.get_format() != Image.FORMAT_RGBA8: canvas.convert(Image.FORMAT_RGBA8)
	else:
		canvas = Image.create_empty(maxi(1, width), maxi(1, height), false, Image.FORMAT_RGBA8)
		var vis_map : Dictionary = _layer_visibility_map(layer_overrides, include_hidden)
		var cels : Array[Dictionary] = []
		cels.assign(fd.get("cels", []))
		cels.sort_custom(func(a : Dictionary, b : Dictionary) -> bool:
			var la : int = int(a.get("layer_index", 0))
			var lb : int = int(b.get("layer_index", 0))
			var za : int = int(a.get("z_index", 0))
			var zb : int = int(b.get("z_index", 0))
			return (la + za < lb + zb) if la + za != lb + zb else (za < zb if za != zb else la < lb))
		for cel : Dictionary in cels:
			var lidx : int = int(cel.get("layer_index", -1))
			if lidx < 0 || lidx >= layers.size() || !bool(vis_map.get(lidx, false)): continue
			var layer : Dictionary = layers[lidx]
			var img : Image = _resolve_cel_image(cel, layer)
			var op : float = clampf(float(layer.get("opacity", 255)) / 255.0 * float(cel.get("opacity", 255)) / 255.0, 0.0, 1.0)
			if img != null && !img.is_empty() && op > 0.0:
				_blend_onto(canvas, img, int(cel.get("x", 0)), int(cel.get("y", 0)), op, int(layer.get("blend_mode", 0)))

	if !slice_name.is_empty():
		var clip : Rect2i = (find_slice(slice_name).get("bounds", Rect2i()) as Rect2i).intersection(Rect2i(Vector2i.ZERO, canvas.get_size()))
		if clip.size.x > 0 && clip.size.y > 0: canvas = canvas.get_region(clip)
	return canvas


func _find_by_name(list : Array[Dictionary], target : String) -> Dictionary:
	for item : Dictionary in list:
		if str(item.get("name", "")) == target: return item
	return {}


func _layer_visibility_map(overrides : Dictionary, include_hidden : bool) -> Dictionary:
	var result : Dictionary = {}
	var groups : Array[Dictionary] = []
	for i : int in layers.size():
		var layer : Dictionary = layers[i]
		var lv : int = int(layer.get("child_level", 0))
		while !groups.is_empty() && int(groups.back()["level"]) >= lv: groups.pop_back()
		var vis : bool = !is_reference_layer(i) && (include_hidden || bool(layer.get("visible", true)))
		if overrides.has(i) || overrides.has(str(i)): vis = bool(overrides.get(i, overrides.get(str(i), vis)))
		if groups.any(func(g : Dictionary) -> bool: return !bool(g["visible"])): vis = false
		if int(layer.get("type", 0)) == 1:
			groups.append({ "level": lv, "visible": vis })
			result[i] = false
		else:
			result[i] = vis
	return result


func _resolve_cel_image(cel : Dictionary, layer : Dictionary) -> Image:
	var ctype : int = int(cel.get("type", -1))
	if ctype == 1:
		var linked : int = int(cel.get("linked_frame", -1))
		if linked >= 0 && linked < frames.size():
			for other : Dictionary in frames[linked].get("cels", []):
				if int(other.get("layer_index", -1)) == int(cel.get("layer_index", -1)):
					return _resolve_cel_image(other, layer)
		return null
	if cel.get("image") is Image: return cel["image"] as Image
	if ctype == 3:
		cel["image"] = _build_tilemap_image(cel, layer)
		return cel["image"] as Image
	return null


func _build_tilemap_image(cel : Dictionary, layer : Dictionary) -> Image:
	var ts : Dictionary = tilesets.get(int(layer.get("tileset_index", -1)), {})
	var tw : int = int(ts.get("tile_width", 0))
	var th : int = int(ts.get("tile_height", 0))
	var ts_img : Image = ts.get("image", null) as Image
	var mw : int = int(cel.get("tile_width", 0))
	var mh : int = int(cel.get("tile_height", 0))
	var tiles : PackedInt64Array = cel.get("tiles", PackedInt64Array())
	if tw <= 0 || th <= 0 || mw <= 0 || mh <= 0 || ts_img == null || tiles.is_empty(): return null

	var out := Image.create_empty(mw * tw, mh * th, false, Image.FORMAT_RGBA8)
	var count : int = int(ts.get("tile_count", 0))
	for i : int in mini(mw * mh, tiles.size()):
		var raw : int = tiles[i]
		var tid : int = raw & int(cel.get("mask_id", 0x1FFFFFFF))
		if tid <= 0 || tid >= count: continue
		var tile : Image = ts_img.get_region(Rect2i(0, tid * th, tw, th))
		if (raw & int(cel.get("mask_d", 0x80000000))) != 0:
			var t := Image.create_empty(th, tw, false, tile.get_format())
			for y : int in th:
				for x : int in tw: t.set_pixel(y, x, tile.get_pixel(x, y))
			tile = t
		if (raw & int(cel.get("mask_x", 0x20000000))) != 0: tile.flip_x()
		if (raw & int(cel.get("mask_y", 0x40000000))) != 0: tile.flip_y()
		out.blit_rect(tile, Rect2i(0, 0, tw, th), Vector2i((i % mw) * tw, (i / mw) * th))
	return out


func _blend_onto(dst : Image, src : Image, ox : int, oy : int, opacity : float, mode : int) -> void:
	if mode == BlendMode.NORMAL && is_equal_approx(opacity, 1.0):
		dst.blend_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), Vector2i(ox, oy))
		return
	for sy : int in range(maxi(0, -oy), mini(src.get_height(), dst.get_height() - oy)):
		for sx : int in range(maxi(0, -ox), mini(src.get_width(), dst.get_width() - ox)):
			var sc : Color = src.get_pixel(sx, sy)
			var sa : float = sc.a * opacity
			if sa <= 0.0: continue
			var dc : Color = dst.get_pixel(sx + ox, sy + oy)
			if dc.a <= 0.0:
				dst.set_pixel(sx + ox, sy + oy, Color(sc, sa))
				continue
			var b : Color = _blend_color(dc, sc, mode)
			var oa : float = sa + dc.a * (1.0 - sa)
			var ws : float = sa * (1.0 - dc.a)
			var wd : float = dc.a * (1.0 - sa)
			var wb : float = sa * dc.a
			dst.set_pixel(sx + ox, sy + oy, Color(clampf((sc.r * ws + dc.r * wd + b.r * wb) / oa, 0.0, 1.0), clampf((sc.g * ws + dc.g * wd + b.g * wb) / oa, 0.0, 1.0), clampf((sc.b * ws + dc.b * wd + b.b * wb) / oa, 0.0, 1.0), clampf(oa, 0.0, 1.0)))


func _blend_color(d : Color, s : Color, mode : int) -> Color:
	match mode:
		BlendMode.HUE: return Color.from_hsv(s.h, d.s, d.v)
		BlendMode.SATURATION: return Color.from_hsv(d.h, s.s, d.v)
		BlendMode.COLOR: return Color.from_hsv(s.h, s.s, d.v)
		BlendMode.LUMINOSITY: return Color.from_hsv(d.h, d.s, s.v)
		BlendMode.NORMAL: return s
		_: return Color(_blend_ch(d.r, s.r, mode), _blend_ch(d.g, s.g, mode), _blend_ch(d.b, s.b, mode))


func _blend_ch(d : float, s : float, mode : int) -> float:
	match mode:
		BlendMode.MULTIPLY: return d * s
		BlendMode.SCREEN: return 1.0 - (1.0 - d) * (1.0 - s)
		BlendMode.OVERLAY: return 2.0 * d * s if d < 0.5 else 1.0 - 2.0 * (1.0 - d) * (1.0 - s)
		BlendMode.HARD_LIGHT: return 2.0 * s * d if s < 0.5 else 1.0 - 2.0 * (1.0 - s) * (1.0 - d)
		BlendMode.SOFT_LIGHT:
			if s <= 0.5: return d - (1.0 - 2.0 * s) * d * (1.0 - d)
			return d + (2.0 * s - 1.0) * ((((16.0 * d - 12.0) * d + 4.0) * d if d <= 0.25 else sqrt(d)) - d)
		BlendMode.DARKEN: return minf(d, s)
		BlendMode.LIGHTEN: return maxf(d, s)
		BlendMode.COLOR_DODGE: return minf(1.0, d / maxf(0.0001, 1.0 - s))
		BlendMode.COLOR_BURN: return 1.0 - minf(1.0, (1.0 - d) / maxf(0.0001, s))
		BlendMode.DIFFERENCE: return absf(d - s)
		BlendMode.EXCLUSION: return d + s - 2.0 * d * s
		BlendMode.ADDITION: return minf(1.0, d + s)
		BlendMode.SUBTRACT: return maxf(0.0, d - s)
		BlendMode.DIVIDE: return 1.0 if s <= 0.0 else minf(1.0, d / s)
		_: return s
