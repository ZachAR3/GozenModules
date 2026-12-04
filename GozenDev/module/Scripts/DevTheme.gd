class_name DevTheme
extends RefCounted


# Constants

const THEME_NAMES : PackedStringArray = [
	"VS Code Dark+ (Recommended)",
	"Catppuccin Mocha",
	"Dracula",
	"Monokai",
	"Solarized Light",
]


# Public API

static func get_palette(theme_idx : int) -> Dictionary:
	match clampi(theme_idx, 0, THEME_NAMES.size() - 1):
		1: # Catppuccin Mocha
			return {
				"bg": Color("#1e1e2e"),
				"surface": Color("#181825"),
				"header": Color("#11111b"),
				"border": Color("#313244"),
				"text": Color("#cdd6f4"),
				"muted": Color("#7f849c"),
				"accent": Color("#89b4fa"),
				"accent2": Color("#f38ba8"),
				"accent3": Color("#a6e3a1"),
				"accent4": Color("#f9e2af"),
				"keyword": Color("#cba6f7"),
				"type": Color("#f9e2af"),
				"string": Color("#a6e3a1"),
				"number": Color("#fab387"),
				"comment": Color("#6c7086"),
				"func": Color("#89b4fa"),
				"diff_add": Color("#a6e3a1"),
				"diff_del": Color("#f38ba8"),
				"grid": Color("#313244"),
				"axis": Color("#9399b2"),
			}
		2: # Dracula
			return {
				"bg": Color("#282a36"),
				"surface": Color("#21222c"),
				"header": Color("#191a21"),
				"border": Color("#44475a"),
				"text": Color("#f8f8f2"),
				"muted": Color("#6272a4"),
				"accent": Color("#8be9fd"),
				"accent2": Color("#ff79c6"),
				"accent3": Color("#50fa7b"),
				"accent4": Color("#ffb86c"),
				"keyword": Color("#ff79c6"),
				"type": Color("#8be9fd"),
				"string": Color("#f1fa8c"),
				"number": Color("#bd93f9"),
				"comment": Color("#6272a4"),
				"func": Color("#50fa7b"),
				"diff_add": Color("#50fa7b"),
				"diff_del": Color("#ff5555"),
				"grid": Color("#3b3e52"),
				"axis": Color("#9ca6cc"),
			}
		3: # Monokai
			return {
				"bg": Color("#272822"),
				"surface": Color("#1e1f1c"),
				"header": Color("#171814"),
				"border": Color("#3e3d32"),
				"text": Color("#f8f8f2"),
				"muted": Color("#75715e"),
				"accent": Color("#66d9ef"),
				"accent2": Color("#f92672"),
				"accent3": Color("#a6e22e"),
				"accent4": Color("#e6db74"),
				"keyword": Color("#f92672"),
				"type": Color("#66d9ef"),
				"string": Color("#e6db74"),
				"number": Color("#ae81ff"),
				"comment": Color("#75715e"),
				"func": Color("#a6e22e"),
				"diff_add": Color("#a6e22e"),
				"diff_del": Color("#f92672"),
				"grid": Color("#3e3d32"),
				"axis": Color("#a59f85"),
			}
		4: # Solarized Light
			return {
				"bg": Color("#fdf6e3"),
				"surface": Color("#eee8d5"),
				"header": Color("#e4dec9"),
				"border": Color("#d3cbb7"),
				"text": Color("#3b4a50"),
				"muted": Color("#839496"),
				"accent": Color("#268bd2"),
				"accent2": Color("#dc322f"),
				"accent3": Color("#859900"),
				"accent4": Color("#b58900"),
				"keyword": Color("#859900"),
				"type": Color("#b58900"),
				"string": Color("#2aa198"),
				"number": Color("#d33682"),
				"comment": Color("#93a1a1"),
				"func": Color("#268bd2"),
				"diff_add": Color("#5d8a00"),
				"diff_del": Color("#dc322f"),
				"grid": Color("#ded7c2"),
				"axis": Color("#657b83"),
			}
		_: # VS Code Dark+ (Default / Recommended)
			return {
				"bg": Color("#1e1e1e"),
				"surface": Color("#252526"),
				"header": Color("#2d2d30"),
				"border": Color("#3e3e42"),
				"text": Color("#d4d4d4"),
				"muted": Color("#858585"),
				"accent": Color("#569cd6"),
				"accent2": Color("#f44747"),
				"accent3": Color("#4ec9b0"),
				"accent4": Color("#dcdcaa"),
				"keyword": Color("#c586c0"),
				"type": Color("#4ec9b0"),
				"string": Color("#ce9178"),
				"number": Color("#b5cea8"),
				"comment": Color("#6a9955"),
				"func": Color("#dcdcaa"),
				"diff_add": Color("#4ec9b0"),
				"diff_del": Color("#f44747"),
				"grid": Color("#323236"),
				"axis": Color("#858585"),
			}


static func get_mono_font() -> Font:
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(["JetBrains Mono", "Fira Code", "Cascadia Code", "DejaVu Sans Mono", "Liberation Mono", "Consolas", "monospace"])
	return sf


static func get_ui_font() -> Font:
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(["Inter", "Noto Sans", "DejaVu Sans", "Liberation Sans", "Segoe UI", "sans-serif"])
	return sf


static func ease_out_cubic(t : float) -> float:
	var c : float = clampf(t, 0.0, 1.0)
	return 1.0 - pow(1.0 - c, 3.0)


static func ease_in_out_cubic(t : float) -> float:
	var c : float = clampf(t, 0.0, 1.0)
	if c < 0.5:
		return 4.0 * c * c * c
	return 1.0 - pow(-2.0 * c + 2.0, 3.0) * 0.5


static func draw_rounded_box(
		canvas : CanvasItem,
		rect : Rect2,
		fill : Color,
		border : Color = Color.TRANSPARENT,
		radius : float = 12.0,
		border_width : float = 2.0) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	var bw : int = int(round(border_width)) if border.a > 0.001 else 0
	style.border_width_left = bw
	style.border_width_right = bw
	style.border_width_top = bw
	style.border_width_bottom = bw
	var r : int = int(round(radius))
	style.corner_radius_top_left = r
	style.corner_radius_top_right = r
	style.corner_radius_bottom_left = r
	style.corner_radius_bottom_right = r
	style.anti_aliasing = true
	style.anti_aliasing_size = 1.5
	canvas.draw_style_box(style, rect)


static func draw_arrow(
		canvas : CanvasItem,
		from : Vector2,
		to : Vector2,
		color : Color,
		width : float = 3.0,
		head_size : float = 14.0) -> void:
	var diff : Vector2 = to - from
	var length : float = diff.length()
	if length < 1.0:
		return
	var dir : Vector2 = diff / length
	var perp := Vector2(-dir.y, dir.x)
	var hs : float = minf(head_size, length * 0.45)
	var line_end : Vector2 = to - dir * (hs * 0.7)
	canvas.draw_line(from, line_end, color, width, true)
	var pts : PackedVector2Array = PackedVector2Array([
		to,
		to - dir * hs + perp * (hs * 0.48),
		to - dir * hs - perp * (hs * 0.48),
	])
	canvas.draw_colored_polygon(pts, color)


static func draw_window_chrome(
		canvas : CanvasItem,
		rect : Rect2,
		title : String,
		pal : Dictionary,
		ui_font : Font,
		bg_opacity : float,
		scale_f : float) -> Rect2:
	var bg_col : Color = pal["bg"] as Color
	bg_col.a *= bg_opacity
	var border_col : Color = pal["border"] as Color
	border_col.a *= clampf(bg_opacity + 0.15, 0.0, 1.0)
	draw_rounded_box(canvas, rect, bg_col, border_col, 16.0 * scale_f, 2.0 * scale_f)

	var header_h : float = 48.0 * scale_f
	var header_rect := Rect2(rect.position, Vector2(rect.size.x, header_h))
	var header_col : Color = pal["header"] as Color
	header_col.a *= bg_opacity
	var style := StyleBoxFlat.new()
	style.bg_color = header_col
	var r : int = int(round(16.0 * scale_f))
	style.corner_radius_top_left = r
	style.corner_radius_top_right = r
	style.anti_aliasing = true
	canvas.draw_style_box(style, header_rect)
	canvas.draw_line(
		Vector2(rect.position.x, rect.position.y + header_h),
		Vector2(rect.end.x, rect.position.y + header_h),
		border_col,
		1.5 * scale_f
	)

	# Traffic-light dots
	var dot_y : float = rect.position.y + header_h * 0.5
	var dot_r : float = 6.5 * scale_f
	var dot_colors : Array[Color] = [Color("#ff5f56"), Color("#ffbd2e"), Color("#27c93f")]
	for i : int in 3:
		var dot_x : float = rect.position.x + (24.0 + float(i) * 22.0) * scale_f
		canvas.draw_circle(Vector2(dot_x, dot_y), dot_r, dot_colors[i])

	if !title.is_empty():
		var fsize : int = maxi(10, int(round(18.0 * scale_f)))
		var title_col : Color = pal["muted"] as Color
		canvas.draw_string(
			ui_font,
			Vector2(rect.position.x + 96.0 * scale_f, dot_y + float(fsize) * 0.35),
			title,
			HORIZONTAL_ALIGNMENT_LEFT,
			rect.size.x - 120.0 * scale_f,
			fsize,
			title_col
		)

	return Rect2(
		rect.position.x,
		rect.position.y + header_h,
		rect.size.x,
		rect.size.y - header_h
	)
