class_name DevGameRenderer
extends RefCounted


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")

const MODES : PackedStringArray = ["Keycap / Shortcut Callout (Recommended)", "2D Shape & Vector Canvas", "Data Chart (Bar / Line)"]
const CHART_TYPES : PackedStringArray = ["Horizontal Bars (Recommended)", "Vertical Bars", "Line / Trend Chart"]


static func draw(canvas : CanvasItem, rect : Rect2, cfg : Dictionary, progress : float, bg_opacity : float, mono_font : Font, ui_font : Font) -> void:
	var pal : Dictionary = DevTheme.get_palette(int(cfg.get("theme", 0)))
	var sf : float = clampf(rect.size.y / 1080.0, 0.35, 2.5)
	match int(cfg.get("mode", 0)):
		1: _draw_shape_canvas(canvas, rect, cfg, pal, progress, bg_opacity, sf, mono_font, ui_font)
		2: _draw_chart(canvas, rect, cfg, pal, progress, bg_opacity, sf, mono_font, ui_font)
		_: _draw_keycaps(canvas, rect, cfg, pal, progress, bg_opacity, sf, mono_font, ui_font)


static func _draw_keycaps(canvas : CanvasItem, rect : Rect2, cfg : Dictionary, pal : Dictionary, progress : float, bg_opacity : float, sf : float, mono_font : Font, ui_font : Font) -> void:
	var keys : Array[String] = []
	for p : String in str(cfg.get("keys", "Ctrl + Shift + D")).split("+", false):
		if !p.strip_edges().is_empty(): keys.append(p.strip_edges())
	if keys.is_empty(): return
	var sub : String = str(cfg.get("caption", "Duplicate Selected Node"))
	var kfs : int = maxi(18, int(round(44.0 * sf)))
	var kh : float = 96.0 * sf
	var plus_w : float = 42.0 * sf
	var widths : Array[float] = []
	var total_w : float = plus_w * float(maxi(0, keys.size() - 1))
	for k : String in keys:
		var w : float = maxf(kh, mono_font.get_string_size(k, HORIZONTAL_ALIGNMENT_LEFT, -1.0, kfs).x + 52.0 * sf)
		widths.append(w)
		total_w += w

	var pop : float = DevTheme.ease_out_cubic(clampf(progress / 0.25, 0.0, 1.0))
	var press : float = sin(clampf((progress - 0.30) / 0.35, 0.0, 1.0) * PI)
	var cx : float = rect.position.x + (rect.size.x - total_w) * 0.5
	var cy : float = rect.position.y + rect.size.y * 0.44 - (1.0 - pop) * 28.0 * sf
	if bg_opacity > 0.02:
		DevTheme.draw_rounded_box(canvas, Rect2(cx - 44.0 * sf, cy - 34.0 * sf, total_w + 88.0 * sf, kh + 68.0 * sf + (54.0 * sf if !sub.is_empty() else 0.0)), Color(pal["bg"] as Color, bg_opacity * pop), Color(pal["border"] as Color, bg_opacity * pop), 22.0 * sf, 2.0 * sf)

	var x : float = cx
	for i : int in keys.size():
		var w : float = widths[i]
		var y_shift : float = 6.0 * press * sf
		DevTheme.draw_rounded_box(canvas, Rect2(x, cy + y_shift + (10.0 - 6.0 * press) * sf, w, kh), Color(pal["header"] as Color, pop), Color.TRANSPARENT, 14.0 * sf, 0.0)
		DevTheme.draw_rounded_box(canvas, Rect2(x, cy + y_shift, w, kh), Color((pal["accent"] if press > 0.4 else pal["surface"]) as Color, pop), Color(pal["accent"] as Color, pop), 14.0 * sf, 2.5 * sf)
		canvas.draw_string(mono_font, Vector2(x, cy + y_shift + kh * 0.64), keys[i], HORIZONTAL_ALIGNMENT_CENTER, w, kfs, Color((pal["bg"] if press > 0.4 else pal["text"]) as Color, pop))
		x += w
		if i < keys.size() - 1:
			canvas.draw_string(ui_font, Vector2(x, cy + kh * 0.62), "+", HORIZONTAL_ALIGNMENT_CENTER, plus_w, kfs, Color(pal["muted"] as Color, pop))
			x += plus_w
	if !sub.is_empty():
		canvas.draw_string(ui_font, Vector2(rect.position.x, cy + kh + 52.0 * sf), sub, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, maxi(14, int(round(28.0 * sf))), Color(pal["text"] as Color, pop))


static func _draw_shape_canvas(canvas : CanvasItem, rect : Rect2, cfg : Dictionary, pal : Dictionary, progress : float, bg_opacity : float, sf : float, mono_font : Font, ui_font : Font) -> void:
	var body : Rect2 = DevTheme.draw_card(canvas, rect, str(cfg.get("title", "2D Diagram Canvas")), pal, ui_font, bg_opacity, sf)
	var gw : float = maxf(2.0, float(cfg.get("canvas_cols", 12)))
	var gh : float = maxf(2.0, float(cfg.get("canvas_rows", 7)))
	var plot := body.grow(-40.0 * sf)
	var pt : Callable = func(gx : float, gy : float) -> Vector2: return Vector2(plot.position.x + gx / gw * plot.size.x, plot.position.y + gy / gh * plot.size.y)

	if bool(cfg.get("show_grid", true)):
		for gx : int in int(gw) + 1:
			var px : float = plot.position.x + float(gx) / gw * plot.size.x
			canvas.draw_line(Vector2(px, plot.position.y), Vector2(px, plot.end.y), pal["grid"] as Color, sf)
		for gy : int in int(gh) + 1:
			var py : float = plot.position.y + float(gy) / gh * plot.size.y
			canvas.draw_line(Vector2(plot.position.x, py), Vector2(plot.end.x, py), pal["grid"] as Color, sf)

	var spec : String = str(cfg.get("shapes_spec", "rect Player | 1.5, 2.5, 1.8, 2.2 -> 5.8, 2.5, 1.8, 2.2 | accent\nrect Wall | 8.0, 1.2, 1.6, 4.6 | muted\narrow Ray | 2.4, 3.6, 8.0, 3.6 -> 6.7, 3.6, 8.0, 3.6 | accent4\ncircle Hit | 8.0, 3.6, 0.18 | accent2\narrow Normal | 8.0, 3.6, 6.8, 3.6 | accent3"))
	var t : float = DevTheme.ease_in_out_cubic(progress)
	var fs : int = maxi(12, int(round(20.0 * sf)))
	for raw : String in spec.split("\n", false):
		var line : String = raw.strip_edges()
		if line.is_empty() || line.begins_with("#"): continue
		var parts : PackedStringArray = line.split("|")
		if parts.size() < 2: continue
		var head : PackedStringArray = parts[0].strip_edges().split(" ", false, 1)
		if head.is_empty(): continue
		var kind : String = head[0].to_lower()
		var lbl : String = head[1].strip_edges() if head.size() > 1 else ""
		var col : Color = _resolve_color(parts[2].strip_edges() if parts.size() >= 3 else "accent", pal)
		var sp : PackedStringArray = parts[1].strip_edges().split("->", true, 1)
		var a_nums : Array[float] = _parse_floats(sp[0])
		var b_nums : Array[float] = _parse_floats(sp[1]) if sp.size() > 1 else a_nums
		var v : Array[float] = []
		for i : int in a_nums.size(): v.append(lerpf(a_nums[i], b_nums[i] if i < b_nums.size() else a_nums[i], t))

		match kind:
			"rect":
				if v.size() < 4: continue
				var p : Vector2 = pt.call(v[0], v[1])
				DevTheme.draw_rounded_box(canvas, Rect2(p, Vector2(v[2] / gw * plot.size.x, v[3] / gh * plot.size.y)), Color(col, 0.22), col, 6.0 * sf, 3.0 * sf)
				if !lbl.is_empty(): canvas.draw_string(mono_font, p + Vector2(0.0, -10.0 * sf), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, col)
			"circle":
				if v.size() < 3: continue
				var c : Vector2 = pt.call(v[0], v[1])
				var r : float = v[2] / gw * plot.size.x
				canvas.draw_circle(c, r, Color(col, 0.28))
				canvas.draw_arc(c, r, 0.0, TAU, 36, col, 3.0 * sf, true)
				if !lbl.is_empty(): canvas.draw_string(mono_font, c + Vector2(r + 10.0 * sf, 6.0 * sf), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, col)
			"arrow", "line":
				if v.size() < 4: continue
				var p1 : Vector2 = pt.call(v[0], v[1])
				var p2 : Vector2 = pt.call(v[2], v[3])
				if kind == "arrow": DevTheme.draw_arrow(canvas, p1, p2, col, 3.8 * sf, 15.0 * sf)
				else: canvas.draw_line(p1, p2, col, 3.5 * sf, true)
				if !lbl.is_empty(): canvas.draw_string(mono_font, (p1 + p2) * 0.5 + Vector2(8.0, -12.0) * sf, lbl, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, col)
			"label":
				if v.size() >= 2: canvas.draw_string(ui_font, pt.call(v[0], v[1]), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1.0, maxi(14, int(round(24.0 * sf))), col)


static func _draw_chart(canvas : CanvasItem, rect : Rect2, cfg : Dictionary, pal : Dictionary, progress : float, bg_opacity : float, sf : float, mono_font : Font, ui_font : Font) -> void:
	var body : Rect2 = DevTheme.draw_card(canvas, rect, str(cfg.get("title", "Data Comparison")), pal, ui_font, bg_opacity, sf)
	var items : Array[Dictionary] = _parse_metrics(str(cfg.get("metrics_spec", "Naive Loop : 42\nSpatial Hash : 118\nQuadtree + MultiMesh : 240")))
	if items.is_empty(): return
	var unit : String = str(cfg.get("unit", "FPS"))
	var ctype : int = int(cfg.get("chart_type", 0))
	var max_v : float = 1.0
	for it : Dictionary in items: max_v = maxf(max_v, float(it["value"]))
	var grow : float = DevTheme.ease_out_cubic(clampf(progress / 0.78, 0.0, 1.0))
	var colors : Array[Color] = [pal["accent"] as Color, pal["accent3"] as Color, pal["accent4"] as Color, pal["accent2"] as Color]
	var fs : int = maxi(14, int(round(24.0 * sf)))
	var vfs : int = maxi(15, int(round(26.0 * sf)))
	var n : int = items.size()

	if ctype == 1:
		var area := Rect2(body.position + Vector2(72.0, 64.0) * sf, body.size - Vector2(144.0, 148.0) * sf)
		canvas.draw_line(Vector2(area.position.x, area.end.y), area.end, pal["axis"] as Color, 2.0 * sf)
		var gap : float = 36.0 * sf
		var bw : float = minf(160.0 * sf, (area.size.x - gap * float(n - 1)) / float(n))
		var sx : float = area.position.x + (area.size.x - (bw * float(n) + gap * float(n - 1))) * 0.5
		for i : int in n:
			var v : float = float(items[i]["value"]) * grow
			var h : float = maxf(10.0 * sf, area.size.y * v / max_v)
			var x : float = sx + float(i) * (bw + gap)
			var col : Color = colors[i % colors.size()]
			DevTheme.draw_rounded_box(canvas, Rect2(x, area.end.y - h, bw, h), col, Color.TRANSPARENT, 10.0 * sf, 0.0)
			canvas.draw_string(mono_font, Vector2(x, area.end.y - h - 12.0 * sf), "%.0f %s" % [v, unit], HORIZONTAL_ALIGNMENT_CENTER, bw, vfs, col)
			canvas.draw_string(ui_font, Vector2(x - 16.0 * sf, area.end.y + 34.0 * sf), str(items[i]["label"]), HORIZONTAL_ALIGNMENT_CENTER, bw + 32.0 * sf, fs, pal["text"] as Color)
		return

	if ctype == 2:
		var area := Rect2(body.position + Vector2(88.0, 64.0) * sf, body.size - Vector2(160.0, 148.0) * sf)
		canvas.draw_line(area.position, Vector2(area.position.x, area.end.y), pal["axis"] as Color, 2.0 * sf)
		canvas.draw_line(Vector2(area.position.x, area.end.y), area.end, pal["axis"] as Color, 2.0 * sf)
		var pts : Array[Vector2] = []
		for i : int in n:
			pts.append(Vector2(area.position.x + (0.5 if n <= 1 else float(i) / float(n - 1)) * area.size.x, area.end.y - float(items[i]["value"]) / max_v * area.size.y))
		var budget : float = float(maxi(1, n - 1)) * grow
		var col : Color = pal["accent"] as Color
		for i : int in n - 1:
			var st : float = clampf(budget - float(i), 0.0, 1.0)
			if st <= 0.001: break
			canvas.draw_line(pts[i], pts[i].lerp(pts[i + 1], st), col, 4.5 * sf, true)
		for i : int in n:
			if i == 0 || budget >= float(i) - 0.05:
				canvas.draw_circle(pts[i], 8.0 * sf, col)
				canvas.draw_circle(pts[i], 4.0 * sf, pal["bg"] as Color)
				canvas.draw_string(mono_font, pts[i] + Vector2(-28.0, -16.0) * sf, "%.0f %s" % [float(items[i]["value"]), unit], HORIZONTAL_ALIGNMENT_LEFT, -1.0, vfs, pal["accent3"] as Color)
			canvas.draw_string(ui_font, Vector2(pts[i].x - 70.0 * sf, area.end.y + 34.0 * sf), str(items[i]["label"]), HORIZONTAL_ALIGNMENT_CENTER, 140.0 * sf, fs, pal["text"] as Color)
		return

	var ix : float = body.position.x + 64.0 * sf
	var iw : float = body.size.x - 128.0 * sf
	var rh : float = minf(120.0 * sf, (body.size.y - 80.0 * sf) / float(n))
	var sy : float = body.position.y + (body.size.y - rh * float(n)) * 0.5
	for i : int in n:
		var cv : float = float(items[i]["value"]) * grow
		var col : Color = colors[i % colors.size()]
		var y : float = sy + float(i) * rh
		var by : float = y + float(fs) + 14.0 * sf
		var tw : float = iw - 170.0 * sf
		canvas.draw_string(ui_font, Vector2(ix, y + float(fs)), str(items[i]["label"]), HORIZONTAL_ALIGNMENT_LEFT, iw, fs, pal["text"] as Color)
		DevTheme.draw_rounded_box(canvas, Rect2(ix, by, tw, 42.0 * sf), pal["surface"] as Color, pal["border"] as Color, 10.0 * sf, 1.5 * sf)
		DevTheme.draw_rounded_box(canvas, Rect2(ix, by, maxf(12.0 * sf, tw * cv / max_v), 42.0 * sf), col, Color.TRANSPARENT, 10.0 * sf, 0.0)
		canvas.draw_string(mono_font, Vector2(ix + tw + 18.0 * sf, by + 30.2 * sf), "%.0f %s" % [cv, unit], HORIZONTAL_ALIGNMENT_LEFT, 160.0 * sf, vfs, col)


static func _resolve_color(token : String, pal : Dictionary) -> Color:
	var t : String = token.to_lower()
	if pal.has(t): return pal[t] as Color
	return Color.html(t) if (t.begins_with("#") && Color.html_is_valid(t)) else pal["accent"] as Color


static func _parse_floats(spec : String) -> Array[float]:
	var out : Array[float] = []
	for p : String in spec.split(",", false):
		if p.strip_edges().is_valid_float(): out.append(float(p.strip_edges()))
	return out


static func _parse_metrics(spec : String) -> Array[Dictionary]:
	var out : Array[Dictionary] = []
	for raw : String in spec.split("\n", false):
		if !raw.contains(":"): continue
		var sp : PackedStringArray = raw.split(":", true, 1)
		out.append({ "label": sp[0].strip_edges(), "value": maxf(0.0, float(sp[1].strip_edges() if sp.size() > 1 else "0")) })
	return out
