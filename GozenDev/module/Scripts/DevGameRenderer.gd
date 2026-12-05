class_name DevGameRenderer
extends RefCounted


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")


# Constants

const MODES : PackedStringArray = [
	"Keycap / Shortcut Callout (Recommended)",
	"2D Shape & Vector Canvas",
	"Data Chart (Bar / Line)",
]

const CHART_TYPES : PackedStringArray = [
	"Horizontal Bars (Recommended)",
	"Vertical Bars",
	"Line / Trend Chart",
]


# Public API

static func draw(
		canvas : CanvasItem,
		rect : Rect2,
		cfg : Dictionary,
		progress : float,
		bg_opacity : float,
		mono_font : Font,
		ui_font : Font) -> void:
	var pal : Dictionary = DevTheme.get_palette(int(cfg.get("theme", 0)))
	var scale_f : float = clampf(rect.size.y / 1080.0, 0.35, 2.5)
	var mode : int = int(cfg.get("mode", 0))

	match mode:
		1:
			_draw_shape_canvas(canvas, rect, cfg, pal, progress, bg_opacity, scale_f, mono_font, ui_font)
		2:
			_draw_chart(canvas, rect, cfg, pal, progress, bg_opacity, scale_f, mono_font, ui_font)
		_:
			_draw_keycaps(canvas, rect, cfg, pal, progress, bg_opacity, scale_f, mono_font, ui_font)


# 1. Keycap / Shortcut Callout

static func _draw_keycaps(
		canvas : CanvasItem,
		rect : Rect2,
		cfg : Dictionary,
		pal : Dictionary,
		progress : float,
		bg_opacity : float,
		scale_f : float,
		mono_font : Font,
		ui_font : Font) -> void:
	var keys_spec : String = str(cfg.get("keys", "Ctrl + Shift + D"))
	var subtitle : String = str(cfg.get("caption", "Duplicate Selected Node"))
	var parts : PackedStringArray = keys_spec.split("+", false)
	var keys : Array[String] = []
	for p : String in parts:
		var trimmed : String = p.strip_edges()
		if !trimmed.is_empty():
			keys.append(trimmed)
	if keys.is_empty():
		return

	var key_fs : int = maxi(18, int(round(44.0 * scale_f)))
	var cap_fs : int = maxi(14, int(round(28.0 * scale_f)))
	var key_h : float = 96.0 * scale_f
	var plus_w : float = 42.0 * scale_f
	var total_w : float = 0.0
	var widths : Array[float] = []

	for k : String in keys:
		var tw : float = mono_font.get_string_size(k, HORIZONTAL_ALIGNMENT_LEFT, -1.0, key_fs).x
		var w : float = maxf(key_h, tw + 52.0 * scale_f)
		widths.append(w)
		total_w += w
	total_w += plus_w * float(maxi(0, keys.size() - 1))

	var pop_t : float = DevTheme.ease_out_cubic(clampf(progress / 0.25, 0.0, 1.0))
	var press_t : float = sin(clampf((progress - 0.30) / 0.35, 0.0, 1.0) * PI)
	var cx : float = rect.position.x + (rect.size.x - total_w) * 0.5
	var cy : float = rect.position.y + rect.size.y * 0.44 - (1.0 - pop_t) * 28.0 * scale_f

	if bg_opacity > 0.02:
		var pad_x : float = 44.0 * scale_f
		var pad_y : float = 34.0 * scale_f
		var pill_h : float = key_h + pad_y * 2.0 + (54.0 * scale_f if !subtitle.is_empty() else 0.0)
		var pill_rect := Rect2(cx - pad_x, cy - pad_y, total_w + pad_x * 2.0, pill_h)
		var bg_c : Color = pal["bg"] as Color
		bg_c.a = bg_opacity * pop_t
		var bd_c : Color = pal["border"] as Color
		bd_c.a = bg_opacity * pop_t
		DevTheme.draw_rounded_box(canvas, pill_rect, bg_c, bd_c, 22.0 * scale_f, 2.0 * scale_f)

	var x : float = cx
	for i : int in keys.size():
		var w : float = widths[i]
		var depth : float = (10.0 - 6.0 * press_t) * scale_f
		var y_shift : float = 6.0 * press_t * scale_f

		var base_col : Color = pal["header"] as Color
		base_col.a *= pop_t
		DevTheme.draw_rounded_box(canvas, Rect2(x, cy + y_shift + depth, w, key_h), base_col, Color.TRANSPARENT, 14.0 * scale_f, 0.0)

		var face_col : Color = (pal["accent"] if press_t > 0.4 else pal["surface"]) as Color
		face_col.a *= pop_t
		var border_col : Color = pal["accent"] as Color
		border_col.a *= pop_t
		var txt_col : Color = (pal["bg"] if press_t > 0.4 else pal["text"]) as Color
		txt_col.a *= pop_t
		DevTheme.draw_rounded_box(canvas, Rect2(x, cy + y_shift, w, key_h), face_col, border_col, 14.0 * scale_f, 2.5 * scale_f)
		canvas.draw_string(mono_font, Vector2(x, cy + y_shift + key_h * 0.64), keys[i], HORIZONTAL_ALIGNMENT_CENTER, w, key_fs, txt_col)

		x += w
		if i < keys.size() - 1:
			var pc : Color = pal["muted"] as Color
			pc.a *= pop_t
			canvas.draw_string(ui_font, Vector2(x, cy + key_h * 0.62), "+", HORIZONTAL_ALIGNMENT_CENTER, plus_w, key_fs, pc)
			x += plus_w

	if !subtitle.is_empty():
		var sc : Color = pal["text"] as Color
		sc.a *= pop_t
		canvas.draw_string(ui_font, Vector2(rect.position.x, cy + key_h + 52.0 * scale_f), subtitle, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, cap_fs, sc)


# 2. Flexible 2D Shape & Vector Canvas

static func _draw_shape_canvas(
		canvas : CanvasItem,
		rect : Rect2,
		cfg : Dictionary,
		pal : Dictionary,
		progress : float,
		bg_opacity : float,
		scale_f : float,
		mono_font : Font,
		ui_font : Font) -> void:
	var pad : float = 56.0 * scale_f
	var card := Rect2(rect.position + Vector2(pad, pad), rect.size - Vector2(pad * 2.0, pad * 2.0))
	var title : String = str(cfg.get("title", "2D Diagram Canvas"))
	var body : Rect2 = DevTheme.draw_window_chrome(canvas, card, title, pal, ui_font, bg_opacity, scale_f)

	var grid_w : float = maxf(2.0, float(cfg.get("canvas_cols", 12)))
	var grid_h : float = maxf(2.0, float(cfg.get("canvas_rows", 7)))
	var margin : float = 40.0 * scale_f
	var plot := Rect2(body.position + Vector2(margin, margin), body.size - Vector2(margin * 2.0, margin * 2.0))
	var show_grid : bool = bool(cfg.get("show_grid", true))

	if show_grid:
		var g_col : Color = pal["grid"] as Color
		for gx : int in int(grid_w) + 1:
			var px : float = plot.position.x + (float(gx) / grid_w) * plot.size.x
			canvas.draw_line(Vector2(px, plot.position.y), Vector2(px, plot.end.y), g_col, 1.0 * scale_f)
		for gy : int in int(grid_h) + 1:
			var py : float = plot.position.y + (float(gy) / grid_h) * plot.size.y
			canvas.draw_line(Vector2(plot.position.x, py), Vector2(plot.end.x, py), g_col, 1.0 * scale_f)

	var spec : String = str(cfg.get("shapes_spec", "rect Player | 1.5, 2.5, 1.8, 2.2 -> 5.8, 2.5, 1.8, 2.2 | accent\nrect Wall | 8.0, 1.2, 1.6, 4.6 | muted\narrow Ray | 2.4, 3.6, 8.0, 3.6 -> 6.7, 3.6, 8.0, 3.6 | accent4\ncircle Hit | 8.0, 3.6, 0.18 | accent2\narrow Normal | 8.0, 3.6, 6.8, 3.6 | accent3"))
	var anim_t : float = DevTheme.ease_in_out_cubic(progress)
	var fs : int = maxi(12, int(round(20.0 * scale_f)))

	for raw : String in spec.split("\n", false):
		var line : String = raw.strip_edges()
		if line.is_empty() || line.begins_with("#"):
			continue
		var parts : PackedStringArray = line.split("|")
		if parts.size() < 2:
			continue
		var head : PackedStringArray = parts[0].strip_edges().split(" ", false, 1)
		if head.is_empty():
			continue
		var kind : String = head[0].to_lower()
		var label : String = head[1].strip_edges() if head.size() > 1 else ""
		var col : Color = _resolve_color(parts[2].strip_edges() if parts.size() >= 3 else "accent", pal)

		var coord_spec : String = parts[1].strip_edges()
		var start_nums : Array[float] = []
		var end_nums : Array[float] = []
		if coord_spec.contains("->"):
			var sp : PackedStringArray = coord_spec.split("->", true, 1)
			start_nums = _parse_floats(sp[0])
			end_nums = _parse_floats(sp[1]) if sp.size() > 1 else start_nums
		else:
			start_nums = _parse_floats(coord_spec)
			end_nums = start_nums

		var vals : Array[float] = []
		for i : int in start_nums.size():
			var b : float = end_nums[i] if i < end_nums.size() else start_nums[i]
			vals.append(lerpf(start_nums[i], b, anim_t))

		if kind == "rect" && vals.size() >= 4:
			var p : Vector2 = _grid_pt(vals[0], vals[1], plot, grid_w, grid_h)
			var sz := Vector2((vals[2] / grid_w) * plot.size.x, (vals[3] / grid_h) * plot.size.y)
			var fill : Color = col
			fill.a = 0.22
			DevTheme.draw_rounded_box(canvas, Rect2(p, sz), fill, col, 6.0 * scale_f, 3.0 * scale_f)
			if !label.is_empty():
				canvas.draw_string(mono_font, p + Vector2(0.0, -10.0 * scale_f), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, col)
		elif kind == "circle" && vals.size() >= 3:
			var c : Vector2 = _grid_pt(vals[0], vals[1], plot, grid_w, grid_h)
			var r : float = (vals[2] / grid_w) * plot.size.x
			var fill : Color = col
			fill.a = 0.28
			canvas.draw_circle(c, r, fill)
			canvas.draw_arc(c, r, 0.0, TAU, 36, col, 3.0 * scale_f, true)
			if !label.is_empty():
				canvas.draw_string(mono_font, c + Vector2(r + 10.0 * scale_f, 6.0 * scale_f), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, col)
		elif (kind == "arrow" || kind == "line") && vals.size() >= 4:
			var p1 : Vector2 = _grid_pt(vals[0], vals[1], plot, grid_w, grid_h)
			var p2 : Vector2 = _grid_pt(vals[2], vals[3], plot, grid_w, grid_h)
			if kind == "arrow":
				DevTheme.draw_arrow(canvas, p1, p2, col, 3.8 * scale_f, 15.0 * scale_f)
			else:
				canvas.draw_line(p1, p2, col, 3.5 * scale_f, true)
			if !label.is_empty():
				canvas.draw_string(mono_font, (p1 + p2) * 0.5 + Vector2(8.0 * scale_f, -12.0 * scale_f), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, col)
		elif kind == "label" && vals.size() >= 2:
			var p : Vector2 = _grid_pt(vals[0], vals[1], plot, grid_w, grid_h)
			canvas.draw_string(ui_font, p, label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, maxi(14, int(round(24.0 * scale_f))), col)


# 3. Flexible Data Chart (Horizontal Bar / Vertical Bar / Line)

static func _draw_chart(
		canvas : CanvasItem,
		rect : Rect2,
		cfg : Dictionary,
		pal : Dictionary,
		progress : float,
		bg_opacity : float,
		scale_f : float,
		mono_font : Font,
		ui_font : Font) -> void:
	var pad : float = 56.0 * scale_f
	var card := Rect2(rect.position + Vector2(pad, pad), rect.size - Vector2(pad * 2.0, pad * 2.0))
	var title : String = str(cfg.get("title", "Data Comparison"))
	var body : Rect2 = DevTheme.draw_window_chrome(canvas, card, title, pal, ui_font, bg_opacity, scale_f)

	var items : Array[Dictionary] = _parse_metrics(str(cfg.get("metrics_spec", "Naive Loop : 42\nSpatial Hash : 118\nQuadtree + MultiMesh : 240")))
	if items.is_empty():
		return
	var unit : String = str(cfg.get("unit", "FPS"))
	var chart_type : int = int(cfg.get("chart_type", 0))

	var max_v : float = 1.0
	for it : Dictionary in items:
		max_v = maxf(max_v, float(it["value"]))

	var grow : float = DevTheme.ease_out_cubic(clampf(progress / 0.78, 0.0, 1.0))
	var colors : Array[Color] = [pal["accent"] as Color, pal["accent3"] as Color, pal["accent4"] as Color, pal["accent2"] as Color]
	var fs : int = maxi(14, int(round(24.0 * scale_f)))
	var val_fs : int = maxi(15, int(round(26.0 * scale_f)))

	if chart_type == 1: # Vertical Bars
		var area := Rect2(body.position + Vector2(72.0, 64.0) * scale_f, body.size - Vector2(144.0, 148.0) * scale_f)
		canvas.draw_line(Vector2(area.position.x, area.end.y), Vector2(area.end.x, area.end.y), pal["axis"] as Color, 2.0 * scale_f)
		var n : int = items.size()
		var gap : float = 36.0 * scale_f
		var bw : float = minf(160.0 * scale_f, (area.size.x - gap * float(n - 1)) / float(n))
		var total_w : float = bw * float(n) + gap * float(n - 1)
		var sx : float = area.position.x + (area.size.x - total_w) * 0.5
		for i : int in n:
			var v : float = float(items[i]["value"]) * grow
			var h : float = maxf(10.0 * scale_f, area.size.y * (v / max_v))
			var x : float = sx + float(i) * (bw + gap)
			var y : float = area.end.y - h
			var col : Color = colors[i % colors.size()]
			DevTheme.draw_rounded_box(canvas, Rect2(x, y, bw, h), col, Color.TRANSPARENT, 10.0 * scale_f, 0.0)
			canvas.draw_string(mono_font, Vector2(x, y - 12.0 * scale_f), "%.0f %s" % [v, unit], HORIZONTAL_ALIGNMENT_CENTER, bw, val_fs, col)
			canvas.draw_string(ui_font, Vector2(x - 16.0 * scale_f, area.end.y + 34.0 * scale_f), str(items[i]["label"]), HORIZONTAL_ALIGNMENT_CENTER, bw + 32.0 * scale_f, fs, pal["text"] as Color)
		return

	if chart_type == 2: # Line / Trend Chart
		var area := Rect2(body.position + Vector2(88.0, 64.0) * scale_f, body.size - Vector2(160.0, 148.0) * scale_f)
		canvas.draw_line(Vector2(area.position.x, area.position.y), Vector2(area.position.x, area.end.y), pal["axis"] as Color, 2.0 * scale_f)
		canvas.draw_line(Vector2(area.position.x, area.end.y), Vector2(area.end.x, area.end.y), pal["axis"] as Color, 2.0 * scale_f)
		var n : int = items.size()
		var pts : Array[Vector2] = []
		for i : int in n:
			var u : float = 0.5 if n <= 1 else float(i) / float(n - 1)
			var v : float = float(items[i]["value"]) / max_v
			pts.append(Vector2(area.position.x + u * area.size.x, area.end.y - v * area.size.y))

		var seg_budget : float = float(maxi(1, n - 1)) * grow
		var col : Color = pal["accent"] as Color
		for i : int in n - 1:
			var seg_t : float = clampf(seg_budget - float(i), 0.0, 1.0)
			if seg_t <= 0.001:
				break
			var p_end : Vector2 = pts[i].lerp(pts[i + 1], seg_t)
			canvas.draw_line(pts[i], p_end, col, 4.5 * scale_f, true)

		for i : int in n:
			var pt_vis : bool = i == 0 || seg_budget >= float(i) - 0.05
			if pt_vis:
				canvas.draw_circle(pts[i], 8.0 * scale_f, col)
				canvas.draw_circle(pts[i], 4.0 * scale_f, pal["bg"] as Color)
				canvas.draw_string(mono_font, pts[i] + Vector2(-28.0 * scale_f, -16.0 * scale_f), "%.0f %s" % [float(items[i]["value"]), unit], HORIZONTAL_ALIGNMENT_LEFT, -1.0, val_fs, pal["accent3"] as Color)
			canvas.draw_string(ui_font, Vector2(pts[i].x - 70.0 * scale_f, area.end.y + 34.0 * scale_f), str(items[i]["label"]), HORIZONTAL_ALIGNMENT_CENTER, 140.0 * scale_f, fs, pal["text"] as Color)
		return

	# Horizontal Bars (Default / Recommended)
	var inner_x : float = body.position.x + 64.0 * scale_f
	var inner_w : float = body.size.x - 128.0 * scale_f
	var row_h : float = minf(120.0 * scale_f, (body.size.y - 80.0 * scale_f) / float(items.size()))
	var start_y : float = body.position.y + (body.size.y - row_h * float(items.size())) * 0.5

	for i : int in items.size():
		var label : String = str(items[i]["label"])
		var cur_v : float = float(items[i]["value"]) * grow
		var col : Color = colors[i % colors.size()]
		var y : float = start_y + float(i) * row_h

		canvas.draw_string(ui_font, Vector2(inner_x, y + float(fs)), label, HORIZONTAL_ALIGNMENT_LEFT, inner_w, fs, pal["text"] as Color)

		var bar_y : float = y + float(fs) + 14.0 * scale_f
		var bar_h : float = 42.0 * scale_f
		var track_w : float = inner_w - 170.0 * scale_f
		DevTheme.draw_rounded_box(canvas, Rect2(inner_x, bar_y, track_w, bar_h), pal["surface"] as Color, pal["border"] as Color, 10.0 * scale_f, 1.5 * scale_f)

		var fill_w : float = maxf(12.0 * scale_f, track_w * (cur_v / max_v))
		DevTheme.draw_rounded_box(canvas, Rect2(inner_x, bar_y, fill_w, bar_h), col, Color.TRANSPARENT, 10.0 * scale_f, 0.0)

		var readout : String = "%.0f %s" % [cur_v, unit]
		canvas.draw_string(mono_font, Vector2(inner_x + track_w + 18.0 * scale_f, bar_y + bar_h * 0.72), readout, HORIZONTAL_ALIGNMENT_LEFT, 160.0 * scale_f, val_fs, col)


# Internal helpers

static func _grid_pt(gx : float, gy : float, plot : Rect2, grid_w : float, grid_h : float) -> Vector2:
	return Vector2(plot.position.x + (gx / grid_w) * plot.size.x, plot.position.y + (gy / grid_h) * plot.size.y)


static func _resolve_color(token : String, pal : Dictionary) -> Color:
	var t : String = token.to_lower()
	if pal.has(t):
		return pal[t] as Color
	if t.begins_with("#") && Color.html_is_valid(t):
		return Color.html(t)
	return pal["accent"] as Color


static func _parse_floats(spec : String) -> Array[float]:
	var out : Array[float] = []
	for p : String in spec.split(",", false):
		var s : String = p.strip_edges()
		if s.is_valid_float():
			out.append(float(s))
	return out


static func _parse_metrics(spec : String) -> Array[Dictionary]:
	var out : Array[Dictionary] = []
	for raw : String in spec.split("\n", false):
		var line : String = raw.strip_edges()
		if !line.contains(":"):
			continue
		var sp : PackedStringArray = line.split(":", true, 1)
		var value_str : String = sp[1].strip_edges() if sp.size() > 1 else ""
		out.append({ "label": sp[0].strip_edges(), "value": maxf(0.0, float(value_str)) })
	return out
