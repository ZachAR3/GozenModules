class_name DevTheme
extends RefCounted


const THEME_NAMES : PackedStringArray = [
	"VS Code Dark+ (Recommended)", "Catppuccin Mocha", "Dracula", "Monokai", "Solarized Light",
]
const PALETTE_KEYS : PackedStringArray = [
	"bg", "surface", "header", "border", "text", "muted", "accent", "accent2", "accent3", "accent4",
	"keyword", "type", "string", "number", "comment", "func", "diff_add", "diff_del", "grid", "axis",
]
const PALETTE_HEX : Array = [
	["#1e1e1e", "#252526", "#2d2d30", "#3e3e42", "#d4d4d4", "#858585", "#569cd6", "#f44747", "#4ec9b0", "#dcdcaa", "#c586c0", "#4ec9b0", "#ce9178", "#b5cea8", "#6a9955", "#dcdcaa", "#4ec9b0", "#f44747", "#323236", "#858585"],
	["#1e1e2e", "#181825", "#11111b", "#313244", "#cdd6f4", "#7f849c", "#89b4fa", "#f38ba8", "#a6e3a1", "#f9e2af", "#cba6f7", "#f9e2af", "#a6e3a1", "#fab387", "#6c7086", "#89b4fa", "#a6e3a1", "#f38ba8", "#313244", "#9399b2"],
	["#282a36", "#21222c", "#191a21", "#44475a", "#f8f8f2", "#6272a4", "#8be9fd", "#ff79c6", "#50fa7b", "#ffb86c", "#ff79c6", "#8be9fd", "#f1fa8c", "#bd93f9", "#6272a4", "#50fa7b", "#50fa7b", "#ff5555", "#3b3e52", "#9ca6cc"],
	["#272822", "#1e1f1c", "#171814", "#3e3d32", "#f8f8f2", "#75715e", "#66d9ef", "#f92672", "#a6e22e", "#e6db74", "#f92672", "#66d9ef", "#e6db74", "#ae81ff", "#75715e", "#a6e22e", "#a6e22e", "#f92672", "#3e3d32", "#a59f85"],
	["#fdf6e3", "#eee8d5", "#e4dec9", "#d3cbb7", "#3b4a50", "#839496", "#268bd2", "#dc322f", "#859900", "#b58900", "#859900", "#b58900", "#2aa198", "#d33682", "#93a1a1", "#268bd2", "#5d8a00", "#dc322f", "#ded7c2", "#657b83"],
]

static var _cache : Dictionary = {}
static var _mono_font : Font = null
static var _ui_font : Font = null


static func get_palette(theme_idx : int) -> Dictionary:
	var idx : int = clampi(theme_idx, 0, PALETTE_HEX.size() - 1)
	if !_cache.has(idx):
		var pal : Dictionary = {}
		var row : Array = PALETTE_HEX[idx]
		for i : int in PALETTE_KEYS.size():
			pal[PALETTE_KEYS[i]] = Color(str(row[i]))
		_cache[idx] = pal
	return _cache[idx] as Dictionary


static func accent_colors(pal : Dictionary) -> Array[Color]:
	return [pal["accent"] as Color, pal["accent2"] as Color, pal["accent3"] as Color, pal["accent4"] as Color]


static func get_mono_font() -> Font:
	if _mono_font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["JetBrains Mono", "Fira Code", "Cascadia Code", "SF Mono", "Menlo", "DejaVu Sans Mono", "Liberation Mono", "Consolas", "monospace"])
		_mono_font = sf
	return _mono_font


static func get_ui_font() -> Font:
	if _ui_font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["Inter", "SF Pro Text", "Helvetica Neue", "Noto Sans", "DejaVu Sans", "Liberation Sans", "Segoe UI", "sans-serif"])
		_ui_font = sf
	return _ui_font


static func ease_out_cubic(t : float) -> float:
	return 1.0 - pow(1.0 - clampf(t, 0.0, 1.0), 3.0)


static func ease_in_out_cubic(t : float) -> float:
	var c : float = clampf(t, 0.0, 1.0)
	return 4.0 * c * c * c if c < 0.5 else 1.0 - pow(-2.0 * c + 2.0, 3.0) * 0.5


static func draw_rounded_box(canvas : CanvasItem, rect : Rect2, fill : Color, border : Color = Color.TRANSPARENT, radius : float = 12.0, border_width : float = 2.0) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(int(round(border_width)) if border.a > 0.001 else 0)
	style.set_corner_radius_all(int(round(radius)))
	style.anti_aliasing = true
	style.anti_aliasing_size = 1.5
	canvas.draw_style_box(style, rect)


static func draw_arrow(canvas : CanvasItem, from : Vector2, to : Vector2, color : Color, width : float = 3.0, head_size : float = 14.0) -> void:
	var diff : Vector2 = to - from
	var length : float = diff.length()
	if length < 1.0: return
	var dir : Vector2 = diff / length
	var perp := Vector2(-dir.y, dir.x)
	var hs : float = minf(head_size, length * 0.45)
	canvas.draw_line(from, to - dir * (hs * 0.7), color, width, true)
	canvas.draw_colored_polygon(PackedVector2Array([to, to - dir * hs + perp * (hs * 0.48), to - dir * hs - perp * (hs * 0.48)]), color)


static func draw_window_chrome(canvas : CanvasItem, rect : Rect2, title : String, pal : Dictionary, ui_font : Font, bg_opacity : float, scale_f : float) -> Rect2:
	var bg_col : Color = Color(pal["bg"] as Color, (pal["bg"] as Color).a * bg_opacity)
	var border_col : Color = Color(pal["border"] as Color, clampf(bg_opacity + 0.15, 0.0, 1.0))
	draw_rounded_box(canvas, rect, bg_col, border_col, 16.0 * scale_f, 2.0 * scale_f)

	var header_h : float = 48.0 * scale_f
	var style := StyleBoxFlat.new()
	style.bg_color = Color(pal["header"] as Color, (pal["header"] as Color).a * bg_opacity)
	style.corner_radius_top_left = int(round(16.0 * scale_f))
	style.corner_radius_top_right = int(round(16.0 * scale_f))
	style.anti_aliasing = true
	canvas.draw_style_box(style, Rect2(rect.position, Vector2(rect.size.x, header_h)))
	canvas.draw_line(Vector2(rect.position.x, rect.position.y + header_h), Vector2(rect.end.x, rect.position.y + header_h), border_col, 1.5 * scale_f)

	var dot_y : float = rect.position.y + header_h * 0.5
	var dot_colors : Array[Color] = [Color("#ff5f56"), Color("#ffbd2e"), Color("#27c93f")]
	for i : int in 3:
		canvas.draw_circle(Vector2(rect.position.x + (24.0 + float(i) * 22.0) * scale_f, dot_y), 6.5 * scale_f, dot_colors[i])
	if !title.is_empty():
		var fsize : int = maxi(10, int(round(18.0 * scale_f)))
		canvas.draw_string(ui_font, Vector2(rect.position.x + 96.0 * scale_f, dot_y + float(fsize) * 0.35), title, HORIZONTAL_ALIGNMENT_LEFT, rect.size.x - 120.0 * scale_f, fsize, pal["muted"] as Color)
	return Rect2(rect.position.x, rect.position.y + header_h, rect.size.x, rect.size.y - header_h)


static func draw_card(canvas : CanvasItem, rect : Rect2, title : String, pal : Dictionary, ui_font : Font, bg_opacity : float, scale_f : float, pad : float = 56.0) -> Rect2:
	var p : float = pad * scale_f
	return draw_window_chrome(canvas, rect.grow(-p), title, pal, ui_font, bg_opacity, scale_f)


static func draw_pill(canvas : CanvasItem, font : Font, pos : Vector2, text : String, fs : int, fg : Color, bg : Color, scale_f : float, align_right : bool = false) -> float:
	var tw : float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var w : float = tw + 24.0 * scale_f
	var h : float = float(fs) + 14.0 * scale_f
	var x : float = (pos.x - w) if align_right else pos.x
	draw_rounded_box(canvas, Rect2(x, pos.y, w, h), bg, Color(fg, 0.45), 8.0 * scale_f, 1.5 * scale_f)
	canvas.draw_string(font, Vector2(x + 12.0 * scale_f, pos.y + float(fs) + 4.0 * scale_f), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, fg)
	return w
