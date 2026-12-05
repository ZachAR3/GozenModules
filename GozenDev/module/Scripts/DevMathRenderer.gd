class_name DevMathRenderer
extends RefCounted


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")


# Constants

const MODES : PackedStringArray = [
	"2D Function Plot (Recommended)",
	"2D Vectors & Linear Algebra",
	"Formula / Equation Card",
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
	var title : String = str(cfg.get("title", "Math Visualizer"))
	var pad : float = 56.0 * scale_f
	var card := Rect2(rect.position + Vector2(pad, pad), rect.size - Vector2(pad * 2.0, pad * 2.0))
	var body : Rect2 = DevTheme.draw_window_chrome(canvas, card, title, pal, ui_font, bg_opacity, scale_f)

	match mode:
		1:
			_draw_vectors(canvas, body, cfg, pal, progress, scale_f, mono_font, ui_font)
		2:
			_draw_formula(canvas, body, cfg, pal, progress, scale_f, mono_font, ui_font)
		_:
			_draw_function_plot(canvas, body, cfg, pal, progress, scale_f, mono_font, ui_font)


# Internal functions

static func _draw_function_plot(
		canvas : CanvasItem,
		body : Rect2,
		cfg : Dictionary,
		pal : Dictionary,
		progress : float,
		scale_f : float,
		mono_font : Font,
		ui_font : Font) -> void:
	var x_min : float = float(cfg.get("x_min", -6.0))
	var x_max : float = maxf(x_min + 0.5, float(cfg.get("x_max", 6.0)))
	var y_min : float = float(cfg.get("y_min", -3.5))
	var y_max : float = maxf(y_min + 0.5, float(cfg.get("y_max", 3.5)))
	var show_grid : bool = bool(cfg.get("show_grid", true))

	var margin : float = 44.0 * scale_f
	var plot := Rect2(body.position + Vector2(margin, margin), body.size - Vector2(margin * 2.0, margin * 2.0))
	if show_grid:
		_draw_axes(canvas, plot, x_min, x_max, y_min, y_max, pal, scale_f, mono_font)

	var expr_lines : PackedStringArray = str(cfg.get("expressions", "sin(x)\n0.25 * x * x - 1.5")).split("\n", false)
	var curve_colors : Array[Color] = [pal["accent"] as Color, pal["accent2"] as Color, pal["accent3"] as Color, pal["accent4"] as Color]
	var draw_t : float = DevTheme.ease_out_cubic(clampf(progress / 0.85, 0.0, 1.0))
	var samples : int = 240

	var legend_y : float = plot.position.y + 16.0 * scale_f
	var legend_fs : int = maxi(12, int(round(22.0 * scale_f)))

	for idx : int in mini(expr_lines.size(), 4):
		var raw_expr : String = expr_lines[idx].strip_edges()
		if raw_expr.is_empty():
			continue
		var col : Color = curve_colors[idx % curve_colors.size()]
		var expr := Expression.new()
		var parse_err : Error = expr.parse(_normalize_expr(raw_expr), PackedStringArray(["x", "t"]))
		if parse_err != OK:
			canvas.draw_string(mono_font, Vector2(plot.position.x + 14.0 * scale_f, legend_y + float(legend_fs)), "Invalid expr: " + raw_expr, HORIZONTAL_ALIGNMENT_LEFT, -1.0, legend_fs, pal["accent2"] as Color)
			legend_y += float(legend_fs) * 1.45
			continue

		var max_i : int = maxi(2, int(round(float(samples) * draw_t)))
		var prev_valid := false
		var prev_pt := Vector2.ZERO
		var tip_pt := Vector2.ZERO
		var has_tip := false

		for i : int in max_i + 1:
			var u : float = float(i) / float(samples)
			var x : float = lerpf(x_min, x_max, u)
			var val : Variant = expr.execute([x, progress], null, false)
			if expr.has_execute_failed() || !(val is float || val is int):
				prev_valid = false
				continue
			var y : float = float(val)
			if is_nan(y) || is_inf(y) || absf(y) > (y_max - y_min) * 8.0:
				prev_valid = false
				continue
			var pt : Vector2 = _world_to_plot(Vector2(x, y), plot, x_min, x_max, y_min, y_max)
			if prev_valid && plot.grow(10.0).has_point(pt) && plot.grow(10.0).has_point(prev_pt):
				canvas.draw_line(prev_pt, pt, col, 4.0 * scale_f, true)
			prev_pt = pt
			prev_valid = true
			if plot.has_point(pt):
				tip_pt = pt
				has_tip = true

		if has_tip:
			canvas.draw_circle(tip_pt, 7.5 * scale_f, col)
			canvas.draw_circle(tip_pt, 3.5 * scale_f, pal["bg"] as Color)

		# Legend pill
		var label_text : String = "f%d(x) = %s" % [idx + 1, raw_expr]
		var lw : float = mono_font.get_string_size(label_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, legend_fs).x + 34.0 * scale_f
		var pill := Rect2(plot.position.x + 12.0 * scale_f, legend_y, lw, float(legend_fs) * 1.45)
		var pill_bg : Color = pal["surface"] as Color
		pill_bg.a = 0.88
		DevTheme.draw_rounded_box(canvas, pill, pill_bg, col, 8.0 * scale_f, 1.5 * scale_f)
		canvas.draw_string(mono_font, Vector2(pill.position.x + 14.0 * scale_f, pill.position.y + float(legend_fs) * 1.05), label_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, legend_fs, col)
		legend_y += pill.size.y + 8.0 * scale_f


static func _draw_vectors(
		canvas : CanvasItem,
		body : Rect2,
		cfg : Dictionary,
		pal : Dictionary,
		progress : float,
		scale_f : float,
		mono_font : Font,
		ui_font : Font) -> void:
	var margin : float = 44.0 * scale_f
	var plot := Rect2(body.position + Vector2(margin, margin), body.size - Vector2(margin * 2.0, margin * 2.0))
	var x_min : float = -6.0
	var x_max : float = 6.0
	var y_min : float = -3.5
	var y_max : float = 3.5

	var vecs : Array[Dictionary] = _parse_vectors(str(cfg.get("vectors_spec", "A = 3, 1\nB = 1, 2")))
	var show_sum : bool = bool(cfg.get("show_sum", true))
	var show_matrix : bool = bool(cfg.get("show_matrix", false))
	var mat_t : float = DevTheme.ease_in_out_cubic(progress) if show_matrix else 0.0

	var m_a : float = lerpf(1.0, float(cfg.get("mat_a", 1.2)), mat_t)
	var m_b : float = lerpf(0.0, float(cfg.get("mat_b", 0.5)), mat_t)
	var m_c : float = lerpf(0.0, float(cfg.get("mat_c", -0.3)), mat_t)
	var m_d : float = lerpf(1.0, float(cfg.get("mat_d", 1.1)), mat_t)

	_draw_axes(canvas, plot, x_min, x_max, y_min, y_max, pal, scale_f, mono_font)

	# Optional transformed basis grid
	if show_matrix:
		var tgrid_col : Color = pal["accent"] as Color
		tgrid_col.a = 0.22
		for k : int in range(-4, 5):
			var p1 : Vector2 = _world_to_plot(_apply_mat2(Vector2(float(k), -4.0), m_a, m_b, m_c, m_d), plot, x_min, x_max, y_min, y_max)
			var p2 : Vector2 = _world_to_plot(_apply_mat2(Vector2(float(k), 4.0), m_a, m_b, m_c, m_d), plot, x_min, x_max, y_min, y_max)
			canvas.draw_line(p1, p2, tgrid_col, 1.5 * scale_f, true)
			var q1 : Vector2 = _world_to_plot(_apply_mat2(Vector2(-4.0, float(k)), m_a, m_b, m_c, m_d), plot, x_min, x_max, y_min, y_max)
			var q2 : Vector2 = _world_to_plot(_apply_mat2(Vector2(4.0, float(k)), m_a, m_b, m_c, m_d), plot, x_min, x_max, y_min, y_max)
			canvas.draw_line(q1, q2, tgrid_col, 1.5 * scale_f, true)

		var mfs : int = maxi(12, int(round(20.0 * scale_f)))
		var m_txt : String = "M = [[%.2f, %.2f], [%.2f, %.2f]]" % [m_a, m_b, m_c, m_d]
		var mw : float = mono_font.get_string_size(m_txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, mfs).x + 28.0 * scale_f
		var mrect := Rect2(plot.end.x - mw - 12.0 * scale_f, plot.position.y + 12.0 * scale_f, mw, float(mfs) * 1.55)
		DevTheme.draw_rounded_box(canvas, mrect, pal["surface"] as Color, pal["accent"] as Color, 8.0 * scale_f, 1.5 * scale_f)
		canvas.draw_string(mono_font, Vector2(mrect.position.x + 14.0 * scale_f, mrect.position.y + float(mfs) * 1.1), m_txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, mfs, pal["accent"] as Color)

	var origin : Vector2 = _world_to_plot(Vector2.ZERO, plot, x_min, x_max, y_min, y_max)
	var colors : Array[Color] = [pal["accent"] as Color, pal["accent2"] as Color, pal["accent3"] as Color, pal["accent4"] as Color]
	var grow : float = DevTheme.ease_out_cubic(clampf(progress / 0.65, 0.0, 1.0)) if !show_matrix else 1.0
	var fs : int = maxi(12, int(round(22.0 * scale_f)))

	var sum_vec := Vector2.ZERO
	var transformed : Array[Vector2] = []
	for i : int in vecs.size():
		var v_raw : Vector2 = vecs[i]["vec"] as Vector2
		var v : Vector2 = _apply_mat2(v_raw, m_a, m_b, m_c, m_d) * grow
		transformed.append(v)
		sum_vec += v
		var tip : Vector2 = _world_to_plot(v, plot, x_min, x_max, y_min, y_max)
		var col : Color = colors[i % colors.size()]
		DevTheme.draw_arrow(canvas, origin, tip, col, 4.5 * scale_f, 16.0 * scale_f)
		var lbl : String = "%s (%.1f, %.1f)" % [str(vecs[i]["name"]), v.x, v.y]
		canvas.draw_string(mono_font, tip + Vector2(10.0 * scale_f, -10.0 * scale_f), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, col)

	if show_sum && transformed.size() >= 2:
		var sum_t : float = DevTheme.ease_out_cubic(clampf((progress - 0.35) / 0.45, 0.0, 1.0))
		if sum_t > 0.01:
			var tip_a : Vector2 = _world_to_plot(transformed[0], plot, x_min, x_max, y_min, y_max)
			var tip_sum : Vector2 = _world_to_plot(transformed[0] + transformed[1] * sum_t, plot, x_min, x_max, y_min, y_max)
			var ghost : Color = colors[1]
			ghost.a = 0.45
			canvas.draw_dashed_line(tip_a, tip_sum, ghost, 2.5 * scale_f, 8.0 * scale_f)
			var col_sum : Color = pal["accent3"] as Color
			var final_tip : Vector2 = _world_to_plot(sum_vec * sum_t, plot, x_min, x_max, y_min, y_max)
			DevTheme.draw_arrow(canvas, origin, final_tip, col_sum, 5.0 * scale_f, 18.0 * scale_f)
			canvas.draw_string(mono_font, final_tip + Vector2(10.0 * scale_f, 22.0 * scale_f), "A + B (%.1f, %.1f)" % [sum_vec.x, sum_vec.y], HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, col_sum)

			# Dot product readout badge
			var dot_val : float = transformed[0].dot(transformed[1])
			var badge := "A · B = %.2f" % dot_val
			var bw : float = mono_font.get_string_size(badge, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs).x + 28.0 * scale_f
			var brect := Rect2(plot.position.x + 12.0 * scale_f, plot.position.y + 12.0 * scale_f, bw, float(fs) * 1.55)
			DevTheme.draw_rounded_box(canvas, brect, pal["surface"] as Color, pal["accent4"] as Color, 8.0 * scale_f, 1.5 * scale_f)
			canvas.draw_string(mono_font, Vector2(brect.position.x + 14.0 * scale_f, brect.position.y + float(fs) * 1.1), badge, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, pal["accent4"] as Color)


static func _draw_formula(
		canvas : CanvasItem,
		body : Rect2,
		cfg : Dictionary,
		pal : Dictionary,
		progress : float,
		scale_f : float,
		mono_font : Font,
		ui_font : Font) -> void:
	var raw : String = str(cfg.get("formula", "v(t) = v0 + a * t\nE = mc^2\nlerp(a, b, t) = a + (b - a) * t"))
	var lines : PackedStringArray = raw.split("\n", false)
	var subtitle : String = str(cfg.get("subtitle", "Kinematic & Interpolation Identities"))
	var fs : int = maxi(18, int(round(float(cfg.get("font_size", 46)) * scale_f)))
	var sub_fs : int = maxi(14, int(round(24.0 * scale_f)))
	var line_h : float = float(fs) * 1.65

	var total_h : float = float(lines.size()) * line_h + (float(sub_fs) * 2.2 if !subtitle.is_empty() else 0.0)
	var start_y : float = body.position.y + (body.size.y - total_h) * 0.5

	if !subtitle.is_empty():
		var sub_a : float = DevTheme.ease_out_cubic(clampf(progress * 3.0, 0.0, 1.0))
		var sc : Color = pal["muted"] as Color
		sc.a *= sub_a
		canvas.draw_string(ui_font, Vector2(body.position.x, start_y + float(sub_fs)), subtitle, HORIZONTAL_ALIGNMENT_CENTER, body.size.x, sub_fs, sc)
		start_y += float(sub_fs) * 2.3

	for i : int in lines.size():
		var lt : float = DevTheme.ease_out_cubic(clampf((progress * float(maxi(1, lines.size())) - float(i)) * 1.5, 0.0, 1.0))
		if lt <= 0.005:
			continue
		var pretty : String = _pretty_math(lines[i].strip_edges())
		var y : float = start_y + float(i) * line_h + (1.0 - lt) * 20.0 * scale_f
		var col : Color = (pal["accent"] if i == 0 else pal["text"]) as Color
		col.a *= lt
		canvas.draw_string(mono_font, Vector2(body.position.x + 24.0 * scale_f, y + float(fs)), pretty, HORIZONTAL_ALIGNMENT_CENTER, body.size.x - 48.0 * scale_f, fs, col)


static func _draw_axes(
		canvas : CanvasItem,
		plot : Rect2,
		x_min : float,
		x_max : float,
		y_min : float,
		y_max : float,
		pal : Dictionary,
		scale_f : float,
		mono_font : Font) -> void:
	var grid_col : Color = pal["grid"] as Color
	var axis_col : Color = pal["axis"] as Color
	var fs : int = maxi(10, int(round(16.0 * scale_f)))

	for gx : int in range(int(ceil(x_min)), int(floor(x_max)) + 1):
		var px : float = _world_to_plot(Vector2(float(gx), 0.0), plot, x_min, x_max, y_min, y_max).x
		canvas.draw_line(Vector2(px, plot.position.y), Vector2(px, plot.end.y), axis_col if gx == 0 else grid_col, (2.5 if gx == 0 else 1.0) * scale_f)
		if gx != 0:
			var oy : float = clampf(_world_to_plot(Vector2.ZERO, plot, x_min, x_max, y_min, y_max).y, plot.position.y + 18.0, plot.end.y - 18.0)
			canvas.draw_string(mono_font, Vector2(px - 8.0 * scale_f, oy + 20.0 * scale_f), str(gx), HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, pal["muted"] as Color)

	for gy : int in range(int(ceil(y_min)), int(floor(y_max)) + 1):
		var py : float = _world_to_plot(Vector2(0.0, float(gy)), plot, x_min, x_max, y_min, y_max).y
		canvas.draw_line(Vector2(plot.position.x, py), Vector2(plot.end.x, py), axis_col if gy == 0 else grid_col, (2.5 if gy == 0 else 1.0) * scale_f)
		if gy != 0:
			var ox : float = clampf(_world_to_plot(Vector2.ZERO, plot, x_min, x_max, y_min, y_max).x, plot.position.x + 12.0, plot.end.x - 28.0)
			canvas.draw_string(mono_font, Vector2(ox + 8.0 * scale_f, py + 5.0 * scale_f), str(gy), HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, pal["muted"] as Color)


static func _world_to_plot(w : Vector2, plot : Rect2, x_min : float, x_max : float, y_min : float, y_max : float) -> Vector2:
	var u : float = (w.x - x_min) / (x_max - x_min)
	var v : float = 1.0 - (w.y - y_min) / (y_max - y_min)
	return Vector2(plot.position.x + u * plot.size.x, plot.position.y + v * plot.size.y)


static func _apply_mat2(v : Vector2, a : float, b : float, c : float, d : float) -> Vector2:
	return Vector2(a * v.x + b * v.y, c * v.x + d * v.y)


static func _parse_vectors(spec : String) -> Array[Dictionary]:
	var out : Array[Dictionary] = []
	var idx : int = 0
	for raw_line : String in spec.split("\n", false):
		var line : String = raw_line.strip_edges()
		if line.is_empty():
			continue
		var label : String = char(65 + (idx % 26))
		var coords_str : String = line
		if line.contains("="):
			var sp : PackedStringArray = line.split("=", true, 1)
			label = sp[0].strip_edges()
			coords_str = sp[1].strip_edges() if sp.size() > 1 else ""
		coords_str = coords_str.replace("(", "").replace(")", "")
		var parts : PackedStringArray = coords_str.split(",", false)
		if parts.size() >= 2:
			out.append({ "name": label, "vec": Vector2(float(parts[0].strip_edges()), float(parts[1].strip_edges())) })
			idx += 1
	return out


static func _normalize_expr(s : String) -> String:
	return s.replace("PI", str(PI)).replace("TAU", str(TAU)).replace("pi", str(PI))


static func _pretty_math(s : String) -> String:
	return s.replace("^2", "²").replace("^3", "³").replace("^n", "ⁿ").replace("sqrt", "√").replace("pi", "π").replace("theta", "θ").replace("alpha", "α").replace("beta", "β").replace("delta", "Δ").replace("->", "→").replace("<=", "≤").replace(">=", "≥").replace("!=", "≠").replace("inf", "∞").replace(" * ", " · ")
