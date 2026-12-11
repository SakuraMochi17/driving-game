class_name MapView
extends Control
## 2D 地図の描画（ミニマップ・全体地図で共用）。データは MapService、位置は呼び出し側が渡す。
## ノースアップ / ヘディングアップ、拡大縮小（px/m）、スクロール（center_world）に対応。
## 現在位置・方角・所有車両・施設・目的地（直線）・配送先（番号付き）・N 表示・縮尺バーを描く。

const COL_BG := Color(0.80, 0.86, 0.74)
const COL_ROAD := Color(0.97, 0.95, 0.88)
const COL_ROAD_EDGE := Color(0.62, 0.62, 0.55)
const COL_APPROACH := Color(0.93, 0.9, 0.82)
const FACILITY_COLORS: Dictionary = {
	"H": Color(0.62, 0.48, 0.30), "S": Color(0.35, 0.60, 0.42), "+": Color(0.75, 0.3, 0.32), "I": Color(0.55, 0.42, 0.68),
	"R": Color(0.4, 0.5, 0.6), "D": Color(0.7, 0.5, 0.25), "G": Color(0.3, 0.55, 0.75),
}

var service: MapService
var scale_px_per_m: float = 2.0
var heading_up: bool = false
var center_world: Vector2 = Vector2.ZERO
var player_pos: Vector2 = Vector2.ZERO
var player_yaw_rad: float = 0.0
var vehicle_pos: Vector2 = Vector2.ZERO
var vehicle_visible: bool = false
var show_player_arrow: bool = true
var delivery_destinations: Array[String] = []
var show_labels: bool = false
var show_scale_bar: bool = false
var show_crosshair: bool = false
var rounded: bool = true


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## 見ている向き（ヨー）。north-up では回転しない
func _view_rotation() -> float:
	if not heading_up:
		return 0.0
	var fwd := Vector2(-sin(player_yaw_rad), -cos(player_yaw_rad))
	return -PI * 0.5 - fwd.angle()


func world_to_screen(p: Vector2) -> Vector2:
	return size * 0.5 + (p - center_world).rotated(_view_rotation()) * scale_px_per_m


func screen_to_world(s: Vector2) -> Vector2:
	return center_world + ((s - size * 0.5) / maxf(scale_px_per_m, 0.0001)).rotated(-_view_rotation())


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), COL_BG)
	if service == null:
		return
	# 範囲外（ワールド外）を暗く
	var corners := PackedVector2Array([
		world_to_screen(service.bounds.position), world_to_screen(Vector2(service.bounds.end.x, service.bounds.position.y)),
		world_to_screen(service.bounds.end), world_to_screen(Vector2(service.bounds.position.x, service.bounds.end.y)),
	])
	draw_colored_polygon(corners, Color(0.74, 0.82, 0.68))
	for r in service.roads:
		_draw_road(r)
	for f in service.facilities:
		_draw_facility(f)
	_draw_delivery()
	_draw_destination()
	_draw_vehicle_and_player()
	_draw_north()
	if show_scale_bar:
		_draw_scale_bar()
	if show_crosshair:
		var c: Vector2 = size * 0.5
		draw_line(c + Vector2(-9, 0), c + Vector2(9, 0), Color(0.1, 0.1, 0.1, 0.8), 1.5)
		draw_line(c + Vector2(0, -9), c + Vector2(0, 9), Color(0.1, 0.1, 0.1, 0.8), 1.5)


func _draw_road(r: Dictionary) -> void:
	var c: Vector2 = r["center"]
	var d: Vector2 = r["dir"]
	var half_len: float = float(r["length"]) * 0.5
	var a: Vector2 = world_to_screen(c - d * half_len)
	var b: Vector2 = world_to_screen(c + d * half_len)
	var w: float = maxf(float(r["width"]) * scale_px_per_m, 2.0)
	# 画面外の道路区間は描かない（ミニマップは範囲が狭く、ほとんどの区間が範囲外）
	var pad: float = w + 4.0
	if maxf(a.x, b.x) < -pad or minf(a.x, b.x) > size.x + pad or maxf(a.y, b.y) < -pad or minf(a.y, b.y) > size.y + pad:
		return
	draw_line(a, b, COL_ROAD_EDGE, w + 2.0, false)
	draw_line(a, b, COL_APPROACH if bool(r["approach"]) else COL_ROAD, w, false)


func _draw_facility(f: Dictionary) -> void:
	var p: Vector2 = world_to_screen(f["pos"])
	if p.x < -20.0 or p.y < -20.0 or p.x > size.x + 20.0 or p.y > size.y + 20.0:
		return
	var s: float = clampf(7.0 + scale_px_per_m * 1.2, 9.0, 15.0)
	var col: Color = FACILITY_COLORS.get(str(f["icon"]), Color(0.4, 0.4, 0.4))
	draw_rect(Rect2(p - Vector2(s, s), Vector2(s, s) * 2.0), col)
	var font: Font = get_theme_default_font()
	if font != null:
		var fs: int = int(s * 1.3)
		var txt: String = str(f["icon"])
		var w: float = font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, p + Vector2(-w * 0.5, fs * 0.36), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
		if show_labels:
			var name_txt: String = TranslationServer.translate(str(f["name_key"]))
			draw_string(font, p + Vector2(s + 3.0, 4.0), name_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.1, 0.12, 0.1))


func _draw_delivery() -> void:
	var font: Font = get_theme_default_font()
	var n: int = 0
	for fid in delivery_destinations:
		n += 1
		var f: Dictionary = service.get_facility(fid)
		if f.is_empty():
			continue
		var p: Vector2 = world_to_screen(f["pos"]) + Vector2(10, -12)
		draw_circle(p, 8.0, Color(0.95, 0.6, 0.12))
		draw_arc(p, 8.0, 0.0, TAU, 16, Color(0.4, 0.25, 0.0), 1.5)
		if font != null:
			draw_string(font, p + Vector2(-3.5, 4.5), str(n), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.WHITE)


func _draw_destination() -> void:
	if service == null or not service.has_destination():
		return
	var dest: Dictionary = service.get_destination()
	var dp: Vector2 = world_to_screen(dest["pos"])
	var from: Vector2 = world_to_screen(player_pos)
	_draw_dashed(from, dp, Color(0.2, 0.4, 0.85), 2.0)
	draw_arc(dp, 12.0, 0.0, TAU, 24, Color(0.2, 0.4, 0.85), 2.5)
	draw_circle(dp, 3.0, Color(0.85, 0.2, 0.2))


func _draw_dashed(a: Vector2, b: Vector2, col: Color, width: float) -> void:
	var total: float = a.distance_to(b)
	if total < 1.0:
		return
	var dir: Vector2 = (b - a) / total
	var t: float = 0.0
	while t < total:
		draw_line(a + dir * t, a + dir * minf(t + 6.0, total), col, width, true)
		t += 11.0


func _draw_vehicle_and_player() -> void:
	var rot: float = _view_rotation()
	if vehicle_visible:
		var vp: Vector2 = world_to_screen(vehicle_pos)
		draw_rect(Rect2(vp - Vector2(5, 7), Vector2(10, 14)), Color(0.25, 0.35, 0.55))
		draw_rect(Rect2(vp - Vector2(5, 7), Vector2(10, 14)), Color.WHITE, false, 1.5)
	if show_player_arrow:
		var pp: Vector2 = world_to_screen(player_pos)
		var fwd := Vector2(-sin(player_yaw_rad), -cos(player_yaw_rad)).rotated(rot)
		var side := Vector2(-fwd.y, fwd.x)
		var tri := PackedVector2Array([pp + fwd * 11.0, pp - fwd * 7.0 + side * 7.0, pp - fwd * 3.0, pp - fwd * 7.0 - side * 7.0])
		draw_circle(pp, 12.0, Color(0.2, 0.45, 0.9, 0.22))
		draw_colored_polygon(tri, Color(0.16, 0.42, 0.88))
		draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[3], tri[0]]), Color.WHITE, 1.5, true)


func _draw_north() -> void:
	var font: Font = get_theme_default_font()
	if font == null:
		return
	var north_dir := Vector2(0, -1).rotated(_view_rotation())
	var c: Vector2 = Vector2(size.x - 18.0, 18.0)
	var p: Vector2 = c + north_dir * 8.0
	draw_circle(c, 14.0, Color(1, 1, 1, 0.7))
	draw_line(c, p, Color(0.8, 0.2, 0.2), 2.0, true)
	draw_string(font, c + Vector2(-4.5, 5.0) - north_dir * 0.0, "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.1, 0.1, 0.1))


func _draw_scale_bar() -> void:
	var font: Font = get_theme_default_font()
	var meters: float = 100.0
	var px: float = meters * scale_px_per_m
	if px < 30.0:
		meters = 500.0
		px = meters * scale_px_per_m
	elif px > 220.0:
		meters = 50.0
		px = meters * scale_px_per_m
	var y: float = size.y - 14.0
	var x1: float = size.x - 16.0
	draw_line(Vector2(x1 - px, y), Vector2(x1, y), Color(0.15, 0.2, 0.15), 2.0)
	draw_line(Vector2(x1 - px, y - 4), Vector2(x1 - px, y + 4), Color(0.15, 0.2, 0.15), 2.0)
	draw_line(Vector2(x1, y - 4), Vector2(x1, y + 4), Color(0.15, 0.2, 0.15), 2.0)
	if font != null:
		draw_string(font, Vector2(x1 - px, y - 6), "%d m" % int(meters), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.15, 0.2, 0.15))
