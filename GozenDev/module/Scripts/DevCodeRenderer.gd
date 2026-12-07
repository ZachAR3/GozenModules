class_name DevCodeRenderer
extends RefCounted


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")


# Constants

const LANGUAGES : PackedStringArray = [
	"GDScript",
	"C#",
	"C++",
	"Python",
	"Rust",
	"GLSL",
	"JavaScript / TS",
	"Plain",
]

const REVEAL_MODES : PackedStringArray = [
	"Line-by-Line (Recommended)",
	"Typing Cursor",
	"Instant",
]

const KEYWORDS_BY_LANG : Dictionary = {
	0: ["func", "var", "const", "if", "elif", "else", "for", "while", "match", "return", "pass", "break", "continue", "class", "class_name", "extends", "signal", "enum", "static", "export", "onready", "await", "as", "is", "in", "and", "or", "not", "true", "false", "null", "self", "super"],
	1: ["public", "private", "protected", "class", "struct", "void", "return", "if", "else", "for", "foreach", "while", "switch", "case", "new", "static", "readonly", "override", "virtual", "using", "namespace", "async", "await", "var", "true", "false", "null", "this"],
	2: ["int", "float", "double", "void", "bool", "char", "auto", "const", "constexpr", "struct", "class", "public", "private", "return", "if", "else", "for", "while", "switch", "case", "template", "typename", "namespace", "using", "include", "true", "false", "nullptr", "this"],
	3: ["def", "class", "return", "if", "elif", "else", "for", "while", "in", "not", "and", "or", "import", "from", "as", "with", "try", "except", "pass", "break", "continue", "yield", "lambda", "True", "False", "None", "self", "async", "await"],
	4: ["fn", "let", "mut", "const", "struct", "enum", "impl", "trait", "pub", "use", "mod", "match", "if", "else", "for", "while", "loop", "return", "in", "as", "where", "async", "await", "true", "false", "self", "Self"],
	5: ["shader_type", "uniform", "varying", "void", "return", "if", "else", "for", "while", "const", "in", "out", "inout", "struct", "discard", "true", "false"],
	6: ["function", "const", "let", "var", "return", "if", "else", "for", "while", "switch", "case", "class", "extends", "import", "export", "from", "new", "async", "await", "try", "catch", "type", "interface", "true", "false", "null", "undefined", "this"],
}

const BUILTIN_TYPES : PackedStringArray = [
	"int", "float", "bool", "String", "Vector2", "Vector2i", "Vector3", "Vector3i", "Color",
	"Array", "Dictionary", "Node", "Node2D", "Node3D", "Control", "Transform2D", "Transform3D",
	"Rect2", "PackedScene", "Texture2D", "vec2", "vec3", "vec4", "mat3", "mat4", "sampler2D",
	"i32", "u32", "f32", "f64", "usize", "Option", "Result", "Vec", "string", "List", "size_t",
]


# Public API

static func draw(
		canvas : CanvasItem,
		rect : Rect2,
		cfg : Dictionary,
		progress : float,
		bg_opacity : float,
		focus_override : int,
		mono_font : Font,
		ui_font : Font) -> void:
	var pal : Dictionary = DevTheme.get_palette(int(cfg.get("theme", 0)))
	var scale_f : float = clampf(rect.size.y / 1080.0, 0.35, 2.5)
	var title : String = str(cfg.get("title", "player_controller.gd"))
	var lang_idx : int = int(cfg.get("language", 0))
	var header_title : String = "%s  -  %s" % [title, LANGUAGES[clampi(lang_idx, 0, LANGUAGES.size() - 1)]]

	var pad : float = 56.0 * scale_f
	var card_rect := Rect2(rect.position + Vector2(pad, pad), rect.size - Vector2(pad * 2.0, pad * 2.0))
	var body_rect : Rect2 = DevTheme.draw_window_chrome(canvas, card_rect, header_title, pal, ui_font, bg_opacity, scale_f)

	var is_diff : bool = int(cfg.get("mode", 0)) == 1
	if is_diff:
		_draw_diff(canvas, body_rect, cfg, pal, progress, scale_f, mono_font)
	else:
		_draw_single(canvas, body_rect, cfg, pal, progress, focus_override, scale_f, mono_font)


# Internal functions

static func _draw_single(
		canvas : CanvasItem,
		body : Rect2,
		cfg : Dictionary,
		pal : Dictionary,
		progress : float,
		focus_override : int,
		scale_f : float,
		mono_font : Font) -> void:
	var code : String = str(cfg.get("code", ""))
	var lines : PackedStringArray = code.replace("\t", "    ").split("\n")
	var font_size : int = maxi(12, int(round(float(cfg.get("font_size", 28)) * scale_f)))
	var line_h : float = float(font_size) * 1.48
	var show_nums : bool = bool(cfg.get("show_line_numbers", true))
	var reveal_mode : int = int(cfg.get("reveal_mode", 0))
	var lang_idx : int = int(cfg.get("language", 0))
	var focus_range : Vector2i = _parse_focus_range(str(cfg.get("focus_lines", "")), focus_override)

	var total_chars : int = maxi(1, code.length())
	var char_budget : int = int(round(float(total_chars) * DevTheme.ease_out_cubic(progress)))
	var chars_seen : int = 0

	var gutter_w : float = (68.0 if show_nums else 18.0) * scale_f
	var start_x : float = body.position.x + gutter_w + 18.0 * scale_f
	var start_y : float = body.position.y + 28.0 * scale_f
	var max_lines : int = maxi(1, int(floor((body.size.y - 44.0 * scale_f) / line_h)))

	for i : int in mini(lines.size(), max_lines):
		var line_num : int = i + 1
		var text : String = lines[i]
		var y : float = start_y + float(i) * line_h
		var line_alpha : float = 1.0
		var y_offset : float = 0.0
		var visible_text : String = text
		var draw_cursor := false

		if reveal_mode == 0: # Line-by-line
			var line_t : float = clampf((progress * float(maxi(1, lines.size())) - float(i)) * 1.6, 0.0, 1.0)
			if line_t <= 0.001:
				continue
			line_alpha = DevTheme.ease_out_cubic(line_t)
			y_offset = (1.0 - line_alpha) * 14.0 * scale_f
		elif reveal_mode == 1: # Typing cursor
			var remaining : int = char_budget - chars_seen
			chars_seen += text.length() + 1
			if remaining <= 0:
				continue
			if remaining < text.length():
				visible_text = text.substr(0, remaining)
				draw_cursor = true

		var is_focused : bool = focus_range.x <= 0 || (line_num >= focus_range.x && line_num <= focus_range.y)
		var dim_mult : float = 1.0 if is_focused else 0.30
		var final_alpha : float = line_alpha * dim_mult

		if focus_range.x > 0 && is_focused:
			var hi : Color = pal["accent"] as Color
			hi.a = 0.14 * line_alpha
			canvas.draw_rect(Rect2(body.position.x + 6.0 * scale_f, y + y_offset - 2.0, body.size.x - 12.0 * scale_f, line_h), hi)
			var bar : Color = pal["accent"] as Color
			bar.a = 0.85 * line_alpha
			canvas.draw_rect(Rect2(body.position.x + 6.0 * scale_f, y + y_offset - 2.0, 5.0 * scale_f, line_h), bar)

		var baseline_y : float = y + y_offset + float(font_size) * 1.02
		if show_nums:
			var num_col : Color = pal["muted"] as Color
			num_col.a *= final_alpha
			canvas.draw_string(
				mono_font,
				Vector2(body.position.x + 14.0 * scale_f, baseline_y),
				str(line_num).lpad(3),
				HORIZONTAL_ALIGNMENT_LEFT,
				gutter_w,
				font_size,
				num_col
			)

		var end_x : float = _draw_highlighted_line(canvas, mono_font, visible_text, Vector2(start_x, baseline_y), font_size, lang_idx, pal, final_alpha)
		if draw_cursor:
			var cur_col : Color = pal["accent"] as Color
			canvas.draw_rect(Rect2(end_x + 2.0, y + y_offset + 4.0 * scale_f, 3.0 * scale_f, float(font_size) * 1.15), cur_col)


static func _draw_diff(
		canvas : CanvasItem,
		body : Rect2,
		cfg : Dictionary,
		pal : Dictionary,
		progress : float,
		scale_f : float,
		mono_font : Font) -> void:
	var before_lines : PackedStringArray = str(cfg.get("code", "")).replace("\t", "    ").split("\n")
	var after_lines : PackedStringArray = str(cfg.get("code_after", "")).replace("\t", "    ").split("\n")
	var diff_ops : Array[Dictionary] = _compute_line_diff(before_lines, after_lines)

	var font_size : int = maxi(12, int(round(float(cfg.get("font_size", 26)) * scale_f)))
	var line_h : float = float(font_size) * 1.48
	var lang_idx : int = int(cfg.get("language", 0))
	var collapse_removed : bool = bool(cfg.get("collapse_removed", false))

	var del_t : float = DevTheme.ease_in_out_cubic(clampf((progress - 0.15) / 0.35, 0.0, 1.0))
	var add_t : float = DevTheme.ease_out_cubic(clampf((progress - 0.35) / 0.40, 0.0, 1.0))
	var collapse_t : float = DevTheme.ease_in_out_cubic(clampf((progress - 0.78) / 0.20, 0.0, 1.0)) if collapse_removed else 0.0

	var gutter_w : float = 96.0 * scale_f
	var start_x : float = body.position.x + gutter_w + 18.0 * scale_f
	var y : float = body.position.y + 26.0 * scale_f
	var max_y : float = body.end.y - 20.0 * scale_f

	var old_num : int = 0
	var new_num : int = 0
	for op : Dictionary in diff_ops:
		if y + line_h * 0.5 > max_y:
			break
		var kind : String = str(op["kind"])
		var text : String = str(op["text"])
		var row_h : float = line_h
		var alpha : float = 1.0
		var badge : String = " "
		var tint := Color.TRANSPARENT

		if kind == "same":
			old_num += 1
			new_num += 1
		elif kind == "del":
			old_num += 1
			row_h = line_h * (1.0 - collapse_t)
			if row_h < 2.0:
				continue
			tint = pal["diff_del"] as Color
			tint.a = 0.22 * del_t * (1.0 - collapse_t)
			alpha = (1.0 - 0.45 * del_t) * (1.0 - collapse_t)
			badge = "-" if del_t > 0.1 else " "
		elif kind == "add":
			new_num += 1
			if add_t <= 0.005:
				continue
			row_h = line_h * add_t
			tint = pal["diff_add"] as Color
			tint.a = 0.22 * add_t
			alpha = add_t
			badge = "+"

		if tint.a > 0.001:
			canvas.draw_rect(Rect2(body.position.x + 6.0 * scale_f, y - 2.0, body.size.x - 12.0 * scale_f, row_h), tint)
			var bar : Color = tint
			bar.a = clampf(tint.a * 3.8, 0.0, 0.95)
			canvas.draw_rect(Rect2(body.position.x + 6.0 * scale_f, y - 2.0, 5.0 * scale_f, row_h), bar)

		var baseline_y : float = y + float(font_size) * 1.0
		var num_str : String = str(new_num if kind != "del" else old_num).lpad(3)
		var num_col : Color = pal["muted"] as Color
		num_col.a *= alpha
		canvas.draw_string(mono_font, Vector2(body.position.x + 14.0 * scale_f, baseline_y), num_str, HORIZONTAL_ALIGNMENT_LEFT, 54.0 * scale_f, font_size, num_col)

		if badge != " ":
			var b_col : Color = (pal["diff_add"] if badge == "+" else pal["diff_del"]) as Color
			b_col.a *= alpha
			canvas.draw_string(mono_font, Vector2(body.position.x + 76.0 * scale_f, baseline_y), badge, HORIZONTAL_ALIGNMENT_LEFT, 24.0 * scale_f, font_size, b_col)

		var end_x : float = _draw_highlighted_line(canvas, mono_font, text, Vector2(start_x, baseline_y), font_size, lang_idx, pal, alpha)
		if kind == "del" && del_t > 0.25 && !text.strip_edges().is_empty():
			var strike : Color = pal["diff_del"] as Color
			strike.a = 0.65 * del_t * (1.0 - collapse_t)
			var mid_y : float = y + row_h * 0.52
			canvas.draw_line(Vector2(start_x, mid_y), Vector2(end_x, mid_y), strike, 2.0 * scale_f)

		y += row_h


static func _draw_highlighted_line(
		canvas : CanvasItem,
		font : Font,
		line : String,
		pos : Vector2,
		font_size : int,
		lang_idx : int,
		pal : Dictionary,
		alpha : float) -> float:
	if line.is_empty():
		return pos.x

	var tokens : Array[Dictionary] = _tokenize_line(line, lang_idx, pal)
	var x : float = pos.x
	for tok : Dictionary in tokens:
		var t : String = str(tok["text"])
		var c : Color = tok["color"] as Color
		c.a *= alpha
		canvas.draw_string(font, Vector2(x, pos.y), t, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, c)
		x += font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x
	return x


static func _tokenize_line(line : String, lang_idx : int, pal : Dictionary) -> Array[Dictionary]:
	if lang_idx == 7: # Plain
		return [{ "text": line, "color": pal["text"] }]

	var keywords : Array = KEYWORDS_BY_LANG.get(lang_idx, []) as Array
	var hash_comments : bool = lang_idx == 0 || lang_idx == 3
	var tokens : Array[Dictionary] = []
	var i : int = 0
	var n : int = line.length()

	while i < n:
		var ch : String = line[i]
		# Comments
		if (hash_comments && ch == "#") || (!hash_comments && ch == "/" && i + 1 < n && line[i + 1] == "/"):
			tokens.append({ "text": line.substr(i), "color": pal["comment"] })
			break
		# Strings
		if ch == "\"" || ch == "'":
			var quote : String = ch
			var j : int = i + 1
			while j < n:
				if line[j] == "\\" && j + 1 < n:
					j += 2
					continue
				if line[j] == quote:
					j += 1
					break
				j += 1
			tokens.append({ "text": line.substr(i, j - i), "color": pal["string"] })
			i = j
			continue
		# Numbers
		if _is_digit(ch):
			var j : int = i + 1
			while j < n && (_is_digit(line[j]) || line[j] == "." || line[j] == "_" || line[j] == "f" || line[j] == "x"):
				j += 1
			tokens.append({ "text": line.substr(i, j - i), "color": pal["number"] })
			i = j
			continue
		# Identifiers / keywords / types / functions
		if _is_ident_start(ch) || ch == "@":
			var j : int = i + 1
			while j < n && _is_ident_char(line[j]):
				j += 1
			var word : String = line.substr(i, j - i)
			var col : Color = pal["text"] as Color
			if ch == "@" || word in keywords:
				col = pal["keyword"] as Color
			elif word in BUILTIN_TYPES:
				col = pal["type"] as Color
			elif j < n && line[j] == "(":
				col = pal["func"] as Color
			tokens.append({ "text": word, "color": col })
			i = j
			continue
		# Punctuation / whitespace
		var j : int = i + 1
		while j < n && !_is_ident_start(line[j]) && !_is_digit(line[j]) && line[j] != "\"" && line[j] != "'" && line[j] != "#" && line[j] != "/" && line[j] != "@":
			j += 1
		tokens.append({ "text": line.substr(i, j - i), "color": pal["text"] })
		i = j

	return tokens


static func _compute_line_diff(a : PackedStringArray, b : PackedStringArray) -> Array[Dictionary]:
	var m : int = a.size()
	var n : int = b.size()
	var dp : Array = []
	for i : int in m + 1:
		var row : Array[int] = []
		row.resize(n + 1)
		row.fill(0)
		dp.append(row)

	for i : int in range(m - 1, -1, -1):
		for j : int in range(n - 1, -1, -1):
			if a[i] == b[j]:
				dp[i][j] = int(dp[i + 1][j + 1]) + 1
			else:
				dp[i][j] = maxi(int(dp[i + 1][j]), int(dp[i][j + 1]))

	var ops : Array[Dictionary] = []
	var i : int = 0
	var j : int = 0
	while i < m && j < n:
		if a[i] == b[j]:
			ops.append({ "kind": "same", "text": a[i] })
			i += 1
			j += 1
		elif int(dp[i + 1][j]) >= int(dp[i][j + 1]):
			ops.append({ "kind": "del", "text": a[i] })
			i += 1
		else:
			ops.append({ "kind": "add", "text": b[j] })
			j += 1
	while i < m:
		ops.append({ "kind": "del", "text": a[i] })
		i += 1
	while j < n:
		ops.append({ "kind": "add", "text": b[j] })
		j += 1
	return ops


static func _parse_focus_range(spec : String, override_line : int) -> Vector2i:
	if override_line > 0:
		return Vector2i(override_line, override_line)
	var s : String = spec.strip_edges()
	if s.is_empty():
		return Vector2i(0, 0)
	if s.contains("-"):
		var parts : PackedStringArray = s.split("-", false)
		if parts.size() >= 2:
			var a : int = int(parts[0].strip_edges())
			var b : int = int(parts[1].strip_edges())
			return Vector2i(mini(a, b), maxi(a, b))
	var single : int = int(s)
	return Vector2i(single, single) if single > 0 else Vector2i(0, 0)


static func _is_digit(ch : String) -> bool:
	var c : int = ch.unicode_at(0)
	return c >= 48 && c <= 57


static func _is_ident_start(ch : String) -> bool:
	var c : int = ch.unicode_at(0)
	return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95


static func _is_ident_char(ch : String) -> bool:
	return _is_ident_start(ch) || _is_digit(ch)
