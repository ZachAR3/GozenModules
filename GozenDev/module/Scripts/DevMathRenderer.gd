class_name DevMathRenderer
extends RefCounted


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")

const MODES : PackedStringArray = ["2D Function Plot (Recommended)", "2D Vectors & Linear Algebra", "Formula / Equation Card"]


static func draw(canvas : CanvasItem, rect : Rect2, cfg : Dictionary, progress : float, bg_opacity : float, mono_font : Font, ui_font : Font) -> void:
	var pal : Dictionary = DevTheme.get_palette(int(cfg.get("theme", 0)))
	var sf : float = clampf(rect.size.y / 1080.0, 0.35, 2.5)
	var body : Rect2 = DevTheme.draw_card(canvas, rect, str(cfg.get("title", "Math Visualizer")), pal, ui_font, bg_opacity, sf)
	match int(cfg.get("mode", 0)):
		1: _draw_vectors(canvas, body, cfg, pal, progress, sf, mono_font)
		2: _draw_formula(canvas, body, cfg, pal, progress, sf, mono_font, ui_font)
		_: _draw_function_plot(canvas, body, cfg, pal, progress, sf, mono_font)


static func _draw_function_plot(canvas : CanvasItem, body : Rect2, cfg : Dictionary, pal : Dictionary, progress : float, sf : float, mono_font : Font) -> void:
	var x0 : float = float(cfg.get("x_min", -6.0))
	var x1 : float = maxf(x0 + 0.5, float(cfg.get("x_max", 6.0)))
	var y0 : float = float(cfg.get("y_min", -3.5))
	var y1 : float = maxf(y0 + 0.5, float(cfg.get("y_max", 3.5)))
	var bounds := Rect2(x0, y0, x1 - x0, y1 - y0)
	var plot := body.grow(-44.0 * sf)
	if bool(cfg.get("show_grid", true)): _draw_axes(canvas, plot, bounds, pal, sf, mono_font)

	var lines : PackedStringArray = str(cfg.get("expressions", "sin(x)\n0.25 * x * x - 1.5")).split("\n", false)
	var colors : Array[Color] = DevTheme.accent_colors(pal)
	var max_i : int = maxi(2, int(round(240.0 * DevTheme.ease_out_cubic(clampf(progress / 0.85, 0.0, 1.0)))))
	var legend_y : float = plot.position.y + 16.0 * sf
	var lfs : int = maxi(12, int(round(22.0 * sf)))

	for idx : int in mini(lines.size(), 4):
		var raw : String = lines[idx].strip_edges()
		if raw.is_empty(): continue
		var col : Color = colors[idx % colors.size()]
		var expr := Expression.new()
		if expr.parse(raw.replace("PI", str(PI)).replace("TAU", str(TAU)).replace("pi", str(PI)), PackedStringArray(["x", "t"])) != OK:
			canvas.draw_string(mono_font, Vector2(plot.position.x + 14.0 * sf, legend_y + float(lfs)), "Invalid expr: " + raw, HORIZONTAL_ALIGNMENT_LEFT, -1.0, lfs, pal["accent2"] as Color)
			legend_y += float(lfs) * 1.45
			continue
		var prev_ok : bool = false
		var prev_pt := Vector2.ZERO
		var tip_pt := Vector2.ZERO
		var has_tip : bool = false
		for i : int in max_i + 1:
			var x : float = lerpf(x0, x1, float(i) / 240.0)
			var val : Variant = expr.execute([x, progress], null, false)
			if expr.has_execute_failed() || !(val is float || val is int):
				prev_ok = false
				continue
			var y : float = float(val)
			if is_nan(y) || is_inf(y) || absf(y) > bounds.size.y * 8.0:
				prev_ok = false
				continue
			var pt : Vector2 = _to_plot(Vector2(x, y), plot, bounds)
			if prev_ok && plot.grow(10.0).has_point(pt) && plot.grow(10.0).has_point(prev_pt):
				canvas.draw_line(prev_pt, pt, col, 4.0 * sf, true)
			prev_pt = pt
			prev_ok = true
			if plot.has_point(pt):
				tip_pt = pt
				has_tip = true
		if has_tip:
			canvas.draw_circle(tip_pt, 7.5 * sf, col)
			canvas.draw_circle(tip_pt, 3.5 * sf, pal["bg"] as Color)
		DevTheme.draw_pill(canvas, mono_font, Vector2(plot.position.x + 12.0 * sf, legend_y), "f%d(x) = %s" % [idx + 1, raw], lfs, col, Color(pal["surface"] as Color, 0.88), sf)
		legend_y += float(lfs) + 22.0 * sf


static func _draw_vectors(canvas : CanvasItem, body : Rect2, cfg : Dictionary, pal : Dictionary, progress : float, sf : float, mono_font : Font) -> void:
	var plot := body.grow(-44.0 * sf)
	var bounds := Rect2(-6.0, -3.5, 12.0, 7.0)
	var vecs : Array[Dictionary] = _parse_vectors(str(cfg.get("vectors_spec", "A = 3, 1\nB = 1, 2")))
	var show_mat : bool = bool(cfg.get("show_matrix", false))
	var mt : float = DevTheme.ease_in_out_cubic(progress) if show_mat else 0.0
	var ma : float = lerpf(1.0, float(cfg.get("mat_a", 1.2)), mt)
	var mb : float = lerpf(0.0, float(cfg.get("mat_b", 0.5)), mt)
	var mc : float = lerpf(0.0, float(cfg.get("mat_c", -0.3)), mt)
	var md : float = lerpf(1.0, float(cfg.get("mat_d", 1.1)), mt)
	var mat2 : Callable = func(v : Vector2) -> Vector2: return Vector2(ma * v.x + mb * v.y, mc * v.x + md * v.y)

	_draw_axes(canvas, plot, bounds, pal, sf, mono_font)
	if show_mat:
		var tcol : Color = Color(pal["accent"] as Color, 0.22)
		for k : int in range(-4, 5):
			canvas.draw_line(_to_plot(mat2.call(Vector2(float(k), -4.0)), plot, bounds), _to_plot(mat2.call(Vector2(float(k), 4.0)), plot, bounds), tcol, 1.5 * sf, true)
			canvas.draw_line(_to_plot(mat2.call(Vector2(-4.0, float(k))), plot, bounds), _to_plot(mat2.call(Vector2(4.0, float(k))), plot, bounds), tcol, 1.5 * sf, true)
		DevTheme.draw_pill(canvas, mono_font, Vector2(plot.end.x - 12.0 * sf, plot.position.y + 12.0 * sf), "M = [[%.2f, %.2f], [%.2f, %.2f]]" % [ma, mb, mc, md], maxi(12, int(round(20.0 * sf))), pal["accent"] as Color, pal["surface"] as Color, sf, true)

	var origin : Vector2 = _to_plot(Vector2.ZERO, plot, bounds)
	var colors : Array[Color] = DevTheme.accent_colors(pal)
	var grow : float = 1.0 if show_mat else DevTheme.ease_out_cubic(clampf(progress / 0.65, 0.0, 1.0))
	var fs : int = maxi(12, int(round(22.0 * sf)))
	var sum_v := Vector2.ZERO
	var xformed : Array[Vector2] = []

	for i : int in vecs.size():
		var v : Vector2 = (mat2.call(vecs[i]["vec"] as Vector2) as Vector2) * grow
		xformed.append(v)
		sum_v += v
		var tip : Vector2 = _to_plot(v, plot, bounds)
		var col : Color = colors[i % colors.size()]
		DevTheme.draw_arrow(canvas, origin, tip, col, 4.5 * sf, 16.0 * sf)
		canvas.draw_string(mono_font, tip + Vector2(10.0, -10.0) * sf, "%s (%.1f, %.1f)" % [str(vecs[i]["name"]), v.x, v.y], HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, col)

	if bool(cfg.get("show_sum", true)) && xformed.size() >= 2:
		var st : float = DevTheme.ease_out_cubic(clampf((progress - 0.35) / 0.45, 0.0, 1.0))
		if st > 0.01:
			canvas.draw_dashed_line(_to_plot(xformed[0], plot, bounds), _to_plot(xformed[0] + xformed[1] * st, plot, bounds), Color(colors[1], 0.45), 2.5 * sf, 8.0 * sf)
			var ftip : Vector2 = _to_plot(sum_v * st, plot, bounds)
			DevTheme.draw_arrow(canvas, origin, ftip, pal["accent3"] as Color, 5.0 * sf, 18.0 * sf)
			canvas.draw_string(mono_font, ftip + Vector2(10.0, 22.0) * sf, "A + B (%.1f, %.1f)" % [sum_v.x, sum_v.y], HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, pal["accent3"] as Color)
			DevTheme.draw_pill(canvas, mono_font, plot.position + Vector2(12.0, 12.0) * sf, "A · B = %.2f" % xformed[0].dot(xformed[1]), fs, pal["accent4"] as Color, pal["surface"] as Color, sf)


static func _draw_formula(canvas : CanvasItem, body : Rect2, cfg : Dictionary, pal : Dictionary, progress : float, sf : float, mono_font : Font, ui_font : Font) -> void:
	var lines : PackedStringArray = str(cfg.get("formula", "v(t) = v0 + a * t\nE = mc^2\nlerp(a, b, t) = a + (b - a) * t")).split("\n", false)
	var sub : String = str(cfg.get("subtitle", "Kinematic & Interpolation Identities"))
	var fs : int = maxi(18, int(round(float(cfg.get("font_size", 46)) * sf)))
	var sfs : int = maxi(14, int(round(24.0 * sf)))
	var lh : float = float(fs) * 1.65
	var y : float = body.position.y + (body.size.y - (float(lines.size()) * lh + (float(sfs) * 2.2 if !sub.is_empty() else 0.0))) * 0.5
	if !sub.is_empty():
		canvas.draw_string(ui_font, Vector2(body.position.x, y + float(sfs)), sub, HORIZONTAL_ALIGNMENT_CENTER, body.size.x, sfs, Color(pal["muted"] as Color, DevTheme.ease_out_cubic(clampf(progress * 3.0, 0.0, 1.0))))
		y += float(sfs) * 2.3
	for i : int in lines.size():
		var lt : float = DevTheme.ease_out_cubic(clampf((progress * float(maxi(1, lines.size())) - float(i)) * 1.5, 0.0, 1.0))
		if lt <= 0.005: continue
		canvas.draw_string(mono_font, Vector2(body.position.x + 24.0 * sf, y + float(i) * lh + (1.0 - lt) * 20.0 * sf + float(fs)), _pretty_math(lines[i].strip_edges()), HORIZONTAL_ALIGNMENT_CENTER, body.size.x - 48.0 * sf, fs, Color((pal["accent"] if i == 0 else pal["text"]) as Color, lt))


static func _draw_axes(canvas : CanvasItem, plot : Rect2, bounds : Rect2, pal : Dictionary, sf : float, mono_font : Font) -> void:
	var fs : int = maxi(10, int(round(16.0 * sf)))
	var origin : Vector2 = _to_plot(Vector2.ZERO, plot, bounds)
	var oy : float = clampf(origin.y, plot.position.y + 18.0, plot.end.y - 18.0)
	var ox : float = clampf(origin.x, plot.position.x + 12.0, plot.end.x - 28.0)
	for gx : int in range(int(ceil(bounds.position.x)), int(floor(bounds.end.x)) + 1):
		var px : float = _to_plot(Vector2(float(gx), 0.0), plot, bounds).x
		canvas.draw_line(Vector2(px, plot.position.y), Vector2(px, plot.end.y), (pal["axis"] if gx == 0 else pal["grid"]) as Color, (2.5 if gx == 0 else 1.0) * sf)
		if gx != 0: canvas.draw_string(mono_font, Vector2(px - 8.0 * sf, oy + 20.0 * sf), str(gx), HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, pal["muted"] as Color)
	for gy : int in range(int(ceil(bounds.position.y)), int(floor(bounds.end.y)) + 1):
		var py : float = _to_plot(Vector2(0.0, float(gy)), plot, bounds).y
		canvas.draw_line(Vector2(plot.position.x, py), Vector2(plot.end.x, py), (pal["axis"] if gy == 0 else pal["grid"]) as Color, (2.5 if gy == 0 else 1.0) * sf)
		if gy != 0: canvas.draw_string(mono_font, Vector2(ox + 8.0 * sf, py + 5.0 * sf), str(gy), HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, pal["muted"] as Color)


static func _to_plot(w : Vector2, plot : Rect2, b : Rect2) -> Vector2:
	return Vector2(plot.position.x + (w.x - b.position.x) / b.size.x * plot.size.x, plot.position.y + (1.0 - (w.y - b.position.y) / b.size.y) * plot.size.y)


static func _parse_vectors(spec : String) -> Array[Dictionary]:
	var out : Array[Dictionary] = []
	for raw : String in spec.split("\n", false):
		var line : String = raw.strip_edges()
		if line.is_empty(): continue
		var sp : PackedStringArray = line.split("=", true, 1)
		var lbl : String = sp[0].strip_edges() if sp.size() > 1 else char(65 + (out.size() % 26))
		var parts : PackedStringArray = (sp[1] if sp.size() > 1 else line).replace("(", "").replace(")", "").split(",", false)
		if parts.size() >= 2:
			out.append({ "name": lbl, "vec": Vector2(float(parts[0].strip_edges()), float(parts[1].strip_edges())) })
	return out


static func _pretty_math(s : String) -> String:
	return s.replace("^2", "²").replace("^3", "³").replace("^n", "ⁿ").replace("sqrt", "√").replace("pi", "π").replace("theta", "θ").replace("alpha", "α").replace("beta", "β").replace("delta", "Δ").replace("->", "→").replace("<=", "≤").replace(">=", "≥").replace("!=", "≠").replace("inf", "∞").replace(" * ", " · ")
