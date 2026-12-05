extends RefCounted


# Constants & enums

enum Direction { FORWARD = 0, REVERSE = 1, PING_PONG = 2, PING_PONG_REVERSE = 3 }

enum BlendMode {
	NORMAL = 0, MULTIPLY = 1, SCREEN = 2, OVERLAY = 3, DARKEN = 4, LIGHTEN = 5,
	COLOR_DODGE = 6, COLOR_BURN = 7, HARD_LIGHT = 8, SOFT_LIGHT = 9, DIFFERENCE = 10,
	EXCLUSION = 11, HUE = 12, SATURATION = 13, COLOR = 14, LUMINOSITY = 15,
	ADDITION = 16, SUBTRACT = 17, DIVIDE = 18,
}


# Document data

var source_path : String = ""
var format : String = "aseprite"
var width : int = 0
var height : int = 0
var color_depth : int = 32
var transparent_index : int = 0

var palette : PackedColorArray = PackedColorArray()
var layers : Array[Dictionary] = []
var tags : Array[Dictionary] = []
var slices : Array[Dictionary] = []
var frames : Array[Dictionary] = []
var tilesets : Dictionary = {}


# Public helpers

func get_frame_count() -> int:
	return frames.size()


func find_tag(tag_name : String) -> Dictionary:
	for tag : Dictionary in tags:
		if str(tag.get("name", "")) == tag_name:
			return tag
	return {}


func find_slice(slice_name : String) -> Dictionary:
	for slice_data : Dictionary in slices:
		if str(slice_data.get("name", "")) == slice_name:
			return slice_data
	return {}


func get_tag_repeat(tag_name : String) -> int:
	var tag : Dictionary = find_tag(tag_name)
	return int(tag.get("repeat", 0)) if !tag.is_empty() else 0


func get_playback_sequence(tag_name : String = "", direction_override : int = -1) -> Array[Dictionary]:
	var sequence : Array[Dictionary] = []
	if frames.is_empty():
		return sequence

	var from_idx : int = 0
	var to_idx : int = frames.size() - 1
	var direction : int = Direction.FORWARD

	var tag : Dictionary = find_tag(tag_name)
	if !tag.is_empty():
		from_idx = clampi(int(tag.get("from", 0)), 0, frames.size() - 1)
		to_idx = clampi(int(tag.get("to", frames.size() - 1)), from_idx, frames.size() - 1)
		direction = int(tag.get("direction", Direction.FORWARD))
	if direction_override >= 0:
		direction = direction_override

	var indices : Array[int] = []
	match direction:
		Direction.REVERSE:
			indices.assign(range(to_idx, from_idx - 1, -1))
		Direction.PING_PONG:
			indices.assign(range(from_idx, to_idx + 1))
			indices.append_array(range(to_idx - 1, from_idx, -1))
		Direction.PING_PONG_REVERSE:
			indices.assign(range(to_idx, from_idx - 1, -1))
			indices.append_array(range(from_idx + 1, to_idx))
		_:
			indices.assign(range(from_idx, to_idx + 1))

	for idx : int in indices:
		sequence.append({ "frame_index": idx, "duration_ms": maxi(1, int(frames[idx].get("duration_ms", 100))) })
	return sequence


func composite_frame(frame_index : int, layer_overrides : Dictionary = {}, include_hidden : bool = false, slice_name : String = "") -> Image:
	if frame_index < 0 || frame_index >= frames.size():
		return Image.create_empty(maxi(1, width), maxi(1, height), false, Image.FORMAT_RGBA8)

	var frame_data : Dictionary = frames[frame_index]
	var canvas : Image

	# Spritesheet JSON and FLIC frames are already decoded into Images
	if frame_data.get("image") is Image:
		canvas = (frame_data["image"] as Image).duplicate() as Image
		if canvas.get_format() != Image.FORMAT_RGBA8:
			canvas.convert(Image.FORMAT_RGBA8)
	else:
		canvas = Image.create_empty(maxi(1, width), maxi(1, height), false, Image.FORMAT_RGBA8)
		var visible_map : Dictionary = _layer_visibility_map(layer_overrides, include_hidden)
		var cels : Array[Dictionary] = []
		cels.assign(frame_data.get("cels", []))
		cels.sort_custom(_sort_cels)

		for cel : Dictionary in cels:
			var layer_idx : int = int(cel.get("layer_index", -1))
			if layer_idx < 0 || layer_idx >= layers.size() || !bool(visible_map.get(layer_idx, false)):
				continue

			var layer : Dictionary = layers[layer_idx]
			var cel_img : Image = _resolve_cel_image(cel, layer)
			var opacity : float = clampf((float(layer.get("opacity", 255)) / 255.0) * (float(cel.get("opacity", 255)) / 255.0), 0.0, 1.0)
			if cel_img == null || cel_img.is_empty() || opacity <= 0.0:
				continue

			_blend_onto(canvas, cel_img, int(cel.get("x", 0)), int(cel.get("y", 0)), opacity, int(layer.get("blend_mode", 0)))

	if !slice_name.is_empty():
		var slice_data : Dictionary = find_slice(slice_name)
		var bounds : Rect2i = slice_data.get("bounds", Rect2i())
		var clipped : Rect2i = bounds.intersection(Rect2i(Vector2i.ZERO, canvas.get_size()))
		if clipped.size.x > 0 && clipped.size.y > 0:
			canvas = canvas.get_region(clipped)

	return canvas


func is_reference_layer(index : int) -> bool:
	return index >= 0 && index < layers.size() && bool(layers[index].get("is_reference", false))


# Internal compositing helpers

func _layer_visibility_map(overrides : Dictionary, include_hidden : bool) -> Dictionary:
	var result : Dictionary = {}
	var group_stack : Array[Dictionary] = []

	for i : int in layers.size():
		var layer : Dictionary = layers[i]
		var level : int = int(layer.get("child_level", 0))
		while !group_stack.is_empty() && int(group_stack.back()["level"]) >= level:
			group_stack.pop_back()

		# Reference layers are hidden unless toggled on
		var vis : bool = !is_reference_layer(i) && (include_hidden || bool(layer.get("visible", true)))
		if overrides.has(i) || overrides.has(str(i)):
			vis = bool(overrides.get(i, overrides.get(str(i), vis)))

		for grp : Dictionary in group_stack:
			if !bool(grp["visible"]):
				vis = false
				break

		if int(layer.get("type", 0)) == 1:
			group_stack.append({ "level": level, "visible": vis })
			result[i] = false
		else:
			result[i] = vis

	return result


func _sort_cels(a : Dictionary, b : Dictionary) -> bool:
	var la : int = int(a.get("layer_index", 0))
	var lb : int = int(b.get("layer_index", 0))
	var za : int = int(a.get("z_index", 0))
	var zb : int = int(b.get("z_index", 0))
	if la + za != lb + zb:
		return la + za < lb + zb
	return za < zb if za != zb else la < lb


func _resolve_cel_image(cel : Dictionary, layer : Dictionary) -> Image:
	var cel_type : int = int(cel.get("type", -1))
	if cel_type == 1:
		var linked : int = int(cel.get("linked_frame", -1))
		var target_layer : int = int(cel.get("layer_index", -1))
		if linked >= 0 && linked < frames.size():
			for other : Dictionary in frames[linked].get("cels", []):
				if int(other.get("layer_index", -1)) == target_layer:
					return _resolve_cel_image(other, layer)
		return null

	if cel.get("image") is Image:
		return cel["image"] as Image
	if cel_type == 3:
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
	if tw <= 0 || th <= 0 || mw <= 0 || mh <= 0 || ts_img == null || tiles.is_empty():
		return null

	var out := Image.create_empty(mw * tw, mh * th, false, Image.FORMAT_RGBA8)
	var mask_id : int = int(cel.get("mask_id", 0x1FFFFFFF))
	var mask_x : int = int(cel.get("mask_x", 0x20000000))
	var mask_y : int = int(cel.get("mask_y", 0x40000000))
	var mask_d : int = int(cel.get("mask_d", 0x80000000))
	var count : int = int(ts.get("tile_count", 0))

	for i : int in mini(mw * mh, tiles.size()):
		var raw : int = tiles[i]
		var tid : int = raw & mask_id
		if tid <= 0 || tid >= count:
			continue
		var tile : Image = ts_img.get_region(Rect2i(0, tid * th, tw, th))
		if (raw & mask_d) != 0:
			var t := Image.create_empty(th, tw, false, tile.get_format())
			for y : int in th:
				for x : int in tw:
					t.set_pixel(y, x, tile.get_pixel(x, y))
			tile = t
		if (raw & mask_x) != 0:
			tile.flip_x()
		if (raw & mask_y) != 0:
			tile.flip_y()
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
			if sa <= 0.0:
				continue

			var dx : int = sx + ox
			var dy : int = sy + oy
			var dc : Color = dst.get_pixel(dx, dy)
			if dc.a <= 0.0:
				dst.set_pixel(dx, dy, Color(sc.r, sc.g, sc.b, sa))
				continue

			var b : Color = _blend_color(dc, sc, mode)
			var out_a : float = sa + dc.a * (1.0 - sa)
			var out_r : float = (sc.r * sa * (1.0 - dc.a) + dc.r * dc.a * (1.0 - sa) + b.r * sa * dc.a) / out_a
			var out_g : float = (sc.g * sa * (1.0 - dc.a) + dc.g * dc.a * (1.0 - sa) + b.g * sa * dc.a) / out_a
			var out_b : float = (sc.b * sa * (1.0 - dc.a) + dc.b * dc.a * (1.0 - sa) + b.b * sa * dc.a) / out_a
			dst.set_pixel(dx, dy, Color(clampf(out_r, 0.0, 1.0), clampf(out_g, 0.0, 1.0), clampf(out_b, 0.0, 1.0), clampf(out_a, 0.0, 1.0)))


func _blend_color(d : Color, s : Color, mode : int) -> Color:
	match mode:
		BlendMode.MULTIPLY: return Color(d.r * s.r, d.g * s.g, d.b * s.b)
		BlendMode.SCREEN: return Color(1.0 - (1.0 - d.r) * (1.0 - s.r), 1.0 - (1.0 - d.g) * (1.0 - s.g), 1.0 - (1.0 - d.b) * (1.0 - s.b))
		BlendMode.OVERLAY: return Color(_overlay(d.r, s.r), _overlay(d.g, s.g), _overlay(d.b, s.b))
		BlendMode.HARD_LIGHT: return Color(_overlay(s.r, d.r), _overlay(s.g, d.g), _overlay(s.b, d.b))
		BlendMode.SOFT_LIGHT: return Color(_soft_light(d.r, s.r), _soft_light(d.g, s.g), _soft_light(d.b, s.b))
		BlendMode.DARKEN: return Color(minf(d.r, s.r), minf(d.g, s.g), minf(d.b, s.b))
		BlendMode.LIGHTEN: return Color(maxf(d.r, s.r), maxf(d.g, s.g), maxf(d.b, s.b))
		BlendMode.COLOR_DODGE: return Color(minf(1.0, d.r / maxf(0.0001, 1.0 - s.r)), minf(1.0, d.g / maxf(0.0001, 1.0 - s.g)), minf(1.0, d.b / maxf(0.0001, 1.0 - s.b)))
		BlendMode.COLOR_BURN: return Color(1.0 - minf(1.0, (1.0 - d.r) / maxf(0.0001, s.r)), 1.0 - minf(1.0, (1.0 - d.g) / maxf(0.0001, s.g)), 1.0 - minf(1.0, (1.0 - d.b) / maxf(0.0001, s.b)))
		BlendMode.DIFFERENCE: return Color(absf(d.r - s.r), absf(d.g - s.g), absf(d.b - s.b))
		BlendMode.EXCLUSION: return Color(d.r + s.r - 2.0 * d.r * s.r, d.g + s.g - 2.0 * d.g * s.g, d.b + s.b - 2.0 * d.b * s.b)
		BlendMode.ADDITION: return Color(minf(1.0, d.r + s.r), minf(1.0, d.g + s.g), minf(1.0, d.b + s.b))
		BlendMode.SUBTRACT: return Color(maxf(0.0, d.r - s.r), maxf(0.0, d.g - s.g), maxf(0.0, d.b - s.b))
		BlendMode.DIVIDE: return Color(1.0 if s.r <= 0.0 else minf(1.0, d.r / s.r), 1.0 if s.g <= 0.0 else minf(1.0, d.g / s.g), 1.0 if s.b <= 0.0 else minf(1.0, d.b / s.b))
		BlendMode.HUE: return Color.from_hsv(s.h, d.s, d.v)
		BlendMode.SATURATION: return Color.from_hsv(d.h, s.s, d.v)
		BlendMode.COLOR: return Color.from_hsv(s.h, s.s, d.v)
		BlendMode.LUMINOSITY: return Color.from_hsv(d.h, d.s, s.v)
		_: return s


func _overlay(a : float, b : float) -> float:
	return 2.0 * a * b if a < 0.5 else 1.0 - 2.0 * (1.0 - a) * (1.0 - b)


func _soft_light(d : float, s : float) -> float:
	if s <= 0.5:
		return d - (1.0 - 2.0 * s) * d * (1.0 - d)
	var g : float = ((16.0 * d - 12.0) * d + 4.0) * d if d <= 0.25 else sqrt(d)
	return d + (2.0 * s - 1.0) * (g - d)
