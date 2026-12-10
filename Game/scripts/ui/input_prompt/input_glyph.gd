class_name InputGlyph
extends Control
## キー／ゲームパッドのボタンを、外部画像なしの自作ベクター描画で表示する（Phase 9-E 実機フィードバック補修）。
## 色だけに頼らず、必ず文字（A / B / LT など）か形（円・肩ボタン・十字・スティック・マウス）で区別できるようにする。

var glyph: Dictionary = {}:
	set(v):
		glyph = v
		_update_min_size()
		queue_redraw()
var glyph_height: float = 24.0:
	set(v):
		glyph_height = v
		_update_min_size()
		queue_redraw()


func _init(p_glyph: Dictionary = {}, p_height: float = 24.0) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	glyph_height = p_height
	glyph = p_glyph


func get_kind() -> String:
	return str(glyph.get("kind", ""))


func get_label() -> String:
	return str(glyph.get("label", ""))


func _font_size() -> int:
	return int(round(glyph_height * 0.52))


func _text_w(t: String) -> float:
	var f: Font = get_theme_default_font()
	if f == null or t == "":
		return 0.0
	return f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size()).x


func _update_min_size() -> void:
	var h: float = glyph_height
	var w: float = h
	match get_kind():
		"key", "shoulder", "trigger", "menu":
			w = maxf(h, _text_w(get_label()) + h * 0.6)
		"stick":
			w = h * 1.05
		"mouse":
			w = h * 0.8
		"dpad", "face":
			w = h
		_:
			w = 0.0
	custom_minimum_size = Vector2(w, h)


func _draw() -> void:
	if glyph.is_empty():
		return
	var r := Rect2(Vector2.ZERO, custom_minimum_size)
	# 親コンテナで縦方向に広げられても中央へ描く
	r.position.y = (size.y - r.size.y) * 0.5
	var fill: Color = glyph.get("color", Color.GRAY)
	var tc: Color = glyph.get("text_color", Color.WHITE)
	var h: float = r.size.y
	var edge := Color(1, 1, 1, 0.55)
	match get_kind():
		"key":
			_box(r, Color(0.08, 0.09, 0.11, 0.95), edge, h * 0.18, h * 0.18, 1.5)
			_text(r, get_label(), tc)
		"face":
			var c: Vector2 = r.get_center()
			draw_circle(c, h * 0.5, fill, true, -1.0, true)
			draw_arc(c, h * 0.5 - 0.75, 0.0, TAU, 32, Color(1, 1, 1, 0.35), 1.5, true)
			_text(r, get_label(), tc)
		"shoulder":
			_box(r, fill, edge, h * 0.22, h * 0.22, 1.0)
			_text(r, get_label(), tc)
		"trigger":
			# 上側を大きく丸めた引き金形
			_box(r, fill, edge, h * 0.45, h * 0.12, 1.0)
			_text(r, get_label(), tc)
		"menu":
			_box(r, fill, edge, h * 0.5, h * 0.5, 1.0)
			_text(r, get_label(), tc)
		"stick":
			var c2: Vector2 = r.get_center()
			draw_circle(c2, h * 0.5, Color(0.16, 0.17, 0.19), true, -1.0, true)
			draw_arc(c2, h * 0.5 - 0.75, 0.0, TAU, 32, edge, 1.5, true)
			draw_circle(c2, h * 0.34, fill, true, -1.0, true)
			_text(r, get_label(), tc)
		"dpad":
			_draw_dpad(r, str(glyph.get("dir", "")), fill)
		"mouse":
			_draw_mouse(r, get_label())


func _box(r: Rect2, fill: Color, border: Color, top_radius: float, bottom_radius: float, border_w: float) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = border
	sb.set_border_width_all(int(ceil(border_w)))
	sb.corner_radius_top_left = int(top_radius)
	sb.corner_radius_top_right = int(top_radius)
	sb.corner_radius_bottom_left = int(bottom_radius)
	sb.corner_radius_bottom_right = int(bottom_radius)
	sb.anti_aliasing = true
	draw_style_box(sb, r)


func _text(r: Rect2, t: String, col: Color) -> void:
	var f: Font = get_theme_default_font()
	if f == null or t == "":
		return
	var fs: int = _font_size()
	var ts: Vector2 = f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var asc: float = f.get_ascent(fs)
	var desc: float = f.get_descent(fs)
	var pos := Vector2(r.position.x + (r.size.x - ts.x) * 0.5, r.position.y + (r.size.y - (asc + desc)) * 0.5 + asc)
	draw_string(f, pos, t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


## 十字キー: 押す方向の腕だけ白く塗り、方向を形で示す
func _draw_dpad(r: Rect2, dir: String, fill: Color) -> void:
	var c: Vector2 = r.get_center()
	var h: float = r.size.y
	var arm: float = h * 0.34
	var half: float = h * 0.5
	var dirs: Dictionary = {
		"up": Rect2(c.x - arm * 0.5, c.y - half, arm, half - arm * 0.5),
		"down": Rect2(c.x - arm * 0.5, c.y + arm * 0.5, arm, half - arm * 0.5),
		"left": Rect2(c.x - half, c.y - arm * 0.5, half - arm * 0.5, arm),
		"right": Rect2(c.x + arm * 0.5, c.y - arm * 0.5, half - arm * 0.5, arm),
	}
	draw_rect(Rect2(c.x - arm * 0.5, c.y - arm * 0.5, arm, arm), fill)
	for k in dirs.keys():
		draw_rect(dirs[k], Color.WHITE if k == dir else fill)
	for k in dirs.keys():
		draw_rect(dirs[k], Color(0, 0, 0, 0.5), false, 1.0)


## マウス: 縦長の輪郭と左右ボタン境界。ボタン指定があればその部分を白く塗る
func _draw_mouse(r: Rect2, button: String) -> void:
	var c: Vector2 = r.get_center()
	var w: float = r.size.y * 0.62
	var h: float = r.size.y
	var body := Rect2(c.x - w * 0.5, r.position.y, w, h)
	_box(body, Color(0.08, 0.09, 0.11, 0.95), Color(1, 1, 1, 0.7), w * 0.5, w * 0.5, 1.5)
	var split_y: float = body.position.y + h * 0.42
	if button == "L":
		draw_rect(Rect2(body.position.x + 2, body.position.y + 3, w * 0.5 - 2, h * 0.42 - 3), Color.WHITE)
	elif button == "R":
		draw_rect(Rect2(c.x, body.position.y + 3, w * 0.5 - 2, h * 0.42 - 3), Color.WHITE)
	elif button == "M":
		draw_rect(Rect2(c.x - 1.5, body.position.y + h * 0.12, 3, h * 0.2), Color.WHITE)
	draw_line(Vector2(body.position.x + 1, split_y), Vector2(body.end.x - 1, split_y), Color(1, 1, 1, 0.7), 1.0)
	draw_line(Vector2(c.x, body.position.y + 1), Vector2(c.x, split_y), Color(1, 1, 1, 0.7), 1.0)
