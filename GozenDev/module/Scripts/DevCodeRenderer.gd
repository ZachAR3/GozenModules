class_name DevCodeRenderer
extends RefCounted


const DevTheme = preload("res://modules/gozen_dev/Scripts/DevTheme.gd")

const LANGUAGES : PackedStringArray = ["GDScript", "C#", "C++", "Python", "Rust", "GLSL", "JavaScript / TS", "Plain"]
const REVEAL_MODES : PackedStringArray = ["Line-by-Line (Recommended)", "Typing Cursor", "Instant"]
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


static func draw(canvas : CanvasItem, rect : Rect2, cfg : Dictionary, progress : float, bg_opacity : float, focus_override : int, mono_font : Font, ui_font : Font) -> void:
	var pal : Dictionary = DevTheme.get_palette(int(cfg.get("theme", 0)))
	var sf : float = clampf(rect.size.y / 1080.0, 0.35, 2.5)
	var lang_idx : int = int(cfg.get("language", 0))
	var title : String = "%s  -  %s" % [str(cfg.get("title", "player_controller.gd")), LANGUAGES[clampi(lang_idx, 0, LANGUAGES.size() - 1)]]
	var body : Rect2 = DevTheme.draw_card(canvas, rect, title, pal, ui_font, bg_opacity, sf)
	if int(cfg.get("mode", 0)) == 1:
		_draw_diff(canvas, body, cfg, pal, progress, sf, mono_font)
	else:
		_draw_single(canvas, body, cfg, pal, progress, focus_override, sf, mono_font)


static func _draw_row_tint(canvas : CanvasItem, body : Rect2, y : float, h : float, col : Color, bg_a : float, bar_a : float, sf : float) -> void:
	canvas.draw_rect(Rect2(body.position.x + 6.0 * sf, y - 2.0, body.size.x - 12.0 * sf, h), Color(col, bg_a))
	canvas.draw_rect(Rect2(body.position.x + 6.0 * sf, y - 2.0, 5.0 * sf, h), Color(col, bar_a))


static func _draw_single(canvas : CanvasItem, body : Rect2, cfg : Dictionary, pal : Dictionary, progress : float, focus_override : int, sf : float, mono_font : Font) -> void:
	var code : String = str(cfg.get("code", ""))
	var lines : PackedStringArray = code.replace("\t", "    ").split("\n")
	var fs : int = maxi(12, int(round(float(cfg.get("font_size", 28)) * sf)))
	var line_h : float = float(fs) * 1.48
	var show_nums : bool = bool(cfg.get("show_line_numbers", true))
	var reveal : int = int(cfg.get("reveal_mode", 0))
	var lang_idx : int = int(cfg.get("language", 0))
	var focus : Vector2i = _parse_focus_range(str(cfg.get("focus_lines", "")), focus_override)
	var char_budget : int = int(round(float(maxi(1, code.length())) * DevTheme.ease_out_cubic(progress)))
	var chars_seen : int = 0
	var gutter_w : float = (68.0 if show_nums else 18.0) * sf
	var start_x : float = body.position.x + gutter_w + 18.0 * sf
	var start_y : float = body.position.y + 28.0 * sf

	for i : int in mini(lines.size(), maxi(1, int(floor((body.size.y - 44.0 * sf) / line_h)))):
		var text : String = lines[i]
		var y : float = start_y + float(i) * line_h
		var alpha : float = 1.0
		var y_off : float = 0.0
		var vis_text : String = text
		var cursor : bool = false
		if reveal == 0:
			var lt : float = clampf((progress * float(maxi(1, lines.size())) - float(i)) * 1.6, 0.0, 1.0)
			if lt <= 0.001: continue
			alpha = DevTheme.ease_out_cubic(lt)
			y_off = (1.0 - alpha) * 14.0 * sf
		elif reveal == 1:
			var rem : int = char_budget - chars_seen
			chars_seen += text.length() + 1
			if rem <= 0: continue
			if rem < text.length():
				vis_text = text.substr(0, rem)
				cursor = true

		var is_focused : bool = focus.x <= 0 || (i + 1 >= focus.x && i + 1 <= focus.y)
		var final_a : float = alpha * (1.0 if is_focused else 0.30)
		if focus.x > 0 && is_focused:
			_draw_row_tint(canvas, body, y + y_off, line_h, pal["accent"] as Color, 0.14 * alpha, 0.85 * alpha, sf)
		var base_y : float = y + y_off + float(fs) * 1.02
		if show_nums:
			canvas.draw_string(mono_font, Vector2(body.position.x + 14.0 * sf, base_y), str(i + 1).lpad(3), HORIZONTAL_ALIGNMENT_LEFT, gutter_w, fs, Color(pal["muted"] as Color, final_a))
		var end_x : float = _draw_highlighted_line(canvas, mono_font, vis_text, Vector2(start_x, base_y), fs, lang_idx, pal, final_a)
		if cursor:
			canvas.draw_rect(Rect2(end_x + 2.0, y + y_off + 4.0 * sf, 3.0 * sf, float(fs) * 1.15), pal["accent"] as Color)


static func _draw_diff(canvas : CanvasItem, body : Rect2, cfg : Dictionary, pal : Dictionary, progress : float, sf : float, mono_font : Font) -> void:
	var diff_ops : Array[Dictionary] = _compute_line_diff(str(cfg.get("code", "")).replace("\t", "    ").split("\n"), str(cfg.get("code_after", "")).replace("\t", "    ").split("\n"))
	var fs : int = maxi(12, int(round(float(cfg.get("font_size", 26)) * sf)))
	var line_h : float = float(fs) * 1.48
	var lang_idx : int = int(cfg.get("language", 0))
	var del_t : float = DevTheme.ease_in_out_cubic(clampf((progress - 0.15) / 0.35, 0.0, 1.0))
	var add_t : float = DevTheme.ease_out_cubic(clampf((progress - 0.35) / 0.40, 0.0, 1.0))
	var col_t : float = DevTheme.ease_in_out_cubic(clampf((progress - 0.78) / 0.20, 0.0, 1.0)) if bool(cfg.get("collapse_removed", false)) else 0.0
	var start_x : float = body.position.x + 114.0 * sf
	var y : float = body.position.y + 26.0 * sf
	var old_n : int = 0
	var new_n : int = 0

	for op : Dictionary in diff_ops:
		if y + line_h * 0.5 > body.end.y - 20.0 * sf: break
		var kind : String = str(op["kind"])
		var text : String = str(op["text"])
		var row_h : float = line_h
		var alpha : float = 1.0
		var badge : String = " "
		var tint_col := Color.TRANSPARENT
		var tint_a : float = 0.0
		if kind == "same":
			old_n += 1
			new_n += 1
		elif kind == "del":
			old_n += 1
			row_h = line_h * (1.0 - col_t)
			if row_h < 2.0: continue
			tint_col = pal["diff_del"] as Color
			tint_a = 0.22 * del_t * (1.0 - col_t)
			alpha = (1.0 - 0.45 * del_t) * (1.0 - col_t)
			badge = "-" if del_t > 0.1 else " "
		else:
			new_n += 1
			if add_t <= 0.005: continue
			row_h = line_h * add_t
			tint_col = pal["diff_add"] as Color
			tint_a = 0.22 * add_t
			alpha = add_t
			badge = "+"
		if tint_a > 0.001:
			_draw_row_tint(canvas, body, y, row_h, tint_col, tint_a, clampf(tint_a * 3.8, 0.0, 0.95), sf)
		var base_y : float = y + float(fs)
		canvas.draw_string(mono_font, Vector2(body.position.x + 14.0 * sf, base_y), str(old_n if kind == "del" else new_n).lpad(3), HORIZONTAL_ALIGNMENT_LEFT, 54.0 * sf, fs, Color(pal["muted"] as Color, alpha))
		if badge != " ":
			canvas.draw_string(mono_font, Vector2(body.position.x + 76.0 * sf, base_y), badge, HORIZONTAL_ALIGNMENT_LEFT, 24.0 * sf, fs, Color((pal["diff_add"] if badge == "+" else pal["diff_del"]) as Color, alpha))
		var end_x : float = _draw_highlighted_line(canvas, mono_font, text, Vector2(start_x, base_y), fs, lang_idx, pal, alpha)
		if kind == "del" && del_t > 0.25 && !text.strip_edges().is_empty():
			canvas.draw_line(Vector2(start_x, y + row_h * 0.52), Vector2(end_x, y + row_h * 0.52), Color(pal["diff_del"] as Color, 0.65 * del_t * (1.0 - col_t)), 2.0 * sf)
		y += row_h


static func _draw_highlighted_line(canvas : CanvasItem, font : Font, line : String, pos : Vector2, fs : int, lang_idx : int, pal : Dictionary, alpha : float) -> float:
	if line.is_empty(): return pos.x
	var x : float = pos.x
	for tok : Dictionary in _tokenize_line(line, lang_idx, pal):
		var t : String = str(tok["text"])
		canvas.draw_string(font, Vector2(x, pos.y), t, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, Color(tok["color"] as Color, (tok["color"] as Color).a * alpha))
		x += font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs).x
	return x


static func _tokenize_line(line : String, lang_idx : int, pal : Dictionary) -> Array[Dictionary]:
	if lang_idx == 7: return [{ "text": line, "color": pal["text"] }]
	var keywords : Array = KEYWORDS_BY_LANG.get(lang_idx, []) as Array
	var hash_c : bool = lang_idx == 0 || lang_idx == 3
	var tokens : Array[Dictionary] = []
	var i : int = 0
	var n : int = line.length()
	while i < n:
		var ch : String = line[i]
		var u : int = ch.unicode_at(0)
		if (hash_c && ch == "#") || (!hash_c && ch == "/" && i + 1 < n && line[i + 1] == "/"):
			tokens.append({ "text": line.substr(i), "color": pal["comment"] })
			break
		if ch == "\"" || ch == "'":
			var j : int = i + 1
			while j < n:
				if line[j] == "\\" && j + 1 < n:
					j += 2
					continue
				if line[j] == ch:
					j += 1
					break
				j += 1
			tokens.append({ "text": line.substr(i, j - i), "color": pal["string"] })
			i = j
			continue
		if u >= 48 && u <= 57:
			var j : int = i + 1
			while j < n && ((line[j].unicode_at(0) >= 48 && line[j].unicode_at(0) <= 57) || line[j] in [".", "_", "f", "x"]):
				j += 1
			tokens.append({ "text": line.substr(i, j - i), "color": pal["number"] })
			i = j
			continue
		if (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || u == 95 || ch == "@":
			var j : int = i + 1
			while j < n:
				var c2 : int = line[j].unicode_at(0)
				if (c2 >= 65 && c2 <= 90) || (c2 >= 97 && c2 <= 122) || (c2 >= 48 && c2 <= 57) || c2 == 95:
					j += 1
				else:
					break
			var word : String = line.substr(i, j - i)
			var col : Color = pal["keyword"] as Color if (ch == "@" || word in keywords) else (pal["type"] as Color if word in BUILTIN_TYPES else (pal["func"] as Color if (j < n && line[j] == "(") else pal["text"] as Color))
			tokens.append({ "text": word, "color": col })
			i = j
			continue
		var j : int = i + 1
		while j < n:
			var c2 : int = line[j].unicode_at(0)
			if (c2 >= 65 && c2 <= 90) || (c2 >= 97 && c2 <= 122) || (c2 >= 48 && c2 <= 57) || c2 == 95 || line[j] in ["\"", "'", "#", "/", "@"]: break
			j += 1
		tokens.append({ "text": line.substr(i, j - i), "color": pal["text"] })
		i = j
	return tokens


static func _compute_line_diff(a : PackedStringArray, b : PackedStringArray) -> Array[Dictionary]:
	var m : int = a.size()
	var n : int = b.size()
	var stride : int = n + 1
	var dp := PackedInt32Array()
	dp.resize((m + 1) * stride)
	for i : int in range(m - 1, -1, -1):
		for j : int in range(n - 1, -1, -1):
			dp[i * stride + j] = (dp[(i + 1) * stride + j + 1] + 1) if a[i] == b[j] else maxi(dp[(i + 1) * stride + j], dp[i * stride + j + 1])
	var ops : Array[Dictionary] = []
	var i : int = 0
	var j : int = 0
	while i < m || j < n:
		if i < m && j < n && a[i] == b[j]:
			ops.append({ "kind": "same", "text": a[i] })
			i += 1
			j += 1
		elif i < m && (j == n || dp[(i + 1) * stride + j] >= dp[i * stride + j + 1]):
			ops.append({ "kind": "del", "text": a[i] })
			i += 1
		else:
			ops.append({ "kind": "add", "text": b[j] })
			j += 1
	return ops


static func _parse_focus_range(spec : String, override_line : int) -> Vector2i:
	if override_line > 0: return Vector2i(override_line, override_line)
	var s : String = spec.strip_edges()
	if s.is_empty(): return Vector2i.ZERO
	if s.contains("-"):
		var p : PackedStringArray = s.split("-", false)
		if p.size() >= 2:
			var a : int = int(p[0].strip_edges())
			var b : int = int(p[1].strip_edges())
			return Vector2i(mini(a, b), maxi(a, b))
	var v : int = int(s)
	return Vector2i(v, v) if v > 0 else Vector2i.ZERO
