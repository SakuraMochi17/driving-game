class_name TestWorldBuilder
extends Node3D
## 500m四方の技術検証用テストマップをプロシージャルに構築する。
## 1 Godot Unit = 1m。将来のマップ分割読み込み（チャンク構造）を意識し、
## 再利用可能なパーツ生成ヘルパーで WorldChunk_0_0 配下に配置する。

const WORLD_SIZE_M: float = 500.0
const HALF_WORLD_M: float = WORLD_SIZE_M * 0.5

var _mat_grass: StandardMaterial3D
var _mat_asphalt: StandardMaterial3D
var _mat_line_white: StandardMaterial3D
var _mat_line_yellow: StandardMaterial3D
var _mat_concrete: StandardMaterial3D
var _mat_building_a: StandardMaterial3D
var _mat_building_b: StandardMaterial3D
var _mat_building_roof: StandardMaterial3D
var _mat_cone_orange: StandardMaterial3D
var _mat_metal: StandardMaterial3D
var _mat_guardrail: StandardMaterial3D
var _mat_station_red: StandardMaterial3D
var _mat_station_white: StandardMaterial3D
var _mat_station_dark: StandardMaterial3D
var _mat_station_light_panel: StandardMaterial3D
var _mat_station_sign_face: StandardMaterial3D
var _is_built: bool = false
var _fuel_station: FuelStation
var _station_night_lights: Array[Node] = []
var _road_segments: Array[Dictionary] = []
## 道路区間の空間グリッド（セル → 区間 index）。毎フレームの路面判定・R の候補検索で全区間を走査しないため
const ROAD_GRID_CELL_M := 32.0
var _road_grid: Dictionary = {}
var _road_debug_overlay_root: Node3D
var _overlay_mats: Dictionary = {}
var _road_debug_overlay_visible: bool = false


func _ready() -> void:
	build_world()


func build_world() -> void:
	if _is_built:
		return
	_is_built = true
	_road_segments.clear()
	_road_grid.clear()
	_init_materials()

	# 将来のストリーミング読み込み単位を想定したルートノード
	var chunk_root := Node3D.new()
	chunk_root.name = "WorldChunk_0_0"
	add_child(chunk_root)

	_build_ground_and_perimeter(chunk_root)
	_build_road_network(chunk_root)
	_build_parking_lot(chunk_root)
	_build_gentle_slope_course(chunk_root)
	_build_obstacles_and_markers(chunk_root)
	_build_simple_buildings(chunk_root)
	_build_fuel_station(chunk_root)
	_build_road_debug_overlay(chunk_root)


func get_fuel_station() -> FuelStation:
	return _fuel_station


func get_station_night_lights() -> Array[Node]:
	return _station_night_lights.duplicate()


## -----------------------------------------------------------------------------
## 道路判定・安全復帰クエリ・可視化デバッグ API（v0.0.7: 追加コリジョンなし・将来拡張対応構造）
## -----------------------------------------------------------------------------

func is_on_road(world_pos: Vector3) -> bool:
	return bool(query_road_surface(world_pos).get("on_road", false))


func query_road_surface(world_pos: Vector3, preferred_forward: Vector3 = Vector3.ZERO) -> Dictionary:
	var has_pref_fwd: bool = Vector2(preferred_forward.x, preferred_forward.z).length_squared() > 0.0001
	var pref_fwd: Vector3 = Vector3(preferred_forward.x, 0.0, preferred_forward.z).normalized() if has_pref_fwd else Vector3.ZERO

	var best_found: bool = false
	var best_road_y: float = -INF
	var best_score: float = INF
	var best_center: Vector3 = Vector3.ZERO
	var best_forward: Vector3 = Vector3(0.0, 0.0, 1.0)
	var best_seg: Dictionary = {}
	var best_lat_dist: float = 0.0
	var best_lat_margin: float = 0.0
	var best_long_margin: float = 0.0

	for seg_idx in _road_grid.get(_grid_cell(world_pos), []):
		var seg: Dictionary = _road_segments[seg_idx]
		var seg_center: Vector3 = seg["center"]
		var seg_forward: Vector3 = seg["forward"]
		var seg_right: Vector3 = seg["right"]
		var seg_width: float = float(seg["width"])
		var seg_length: float = float(seg["length"])
		var half_w: float = seg_width * 0.5
		var half_l: float = seg_length * 0.5

		var rel := Vector3(world_pos.x - seg_center.x, 0.0, world_pos.z - seg_center.z)
		var long_dist: float = rel.dot(seg_forward)
		if absf(long_dist) > half_l:
			continue
		var lat_dist: float = rel.dot(seg_right)
		if absf(lat_dist) > half_w:
			continue

		var t: float = clampf((long_dist + half_l) / maxf(seg_length, 0.001), 0.0, 1.0)
		var surface_y: float = lerpf(float(seg["y_start"]), float(seg["y_end"]), t)
		var lat_norm: float = absf(lat_dist) / maxf(half_w, 0.001)
		var align_bonus: float = absf(seg_forward.dot(pref_fwd)) * 1.50 if has_pref_fwd else 0.0
		var road_type: String = str(seg.get("road_type", "road"))
		var type_bonus: float = 0.15 if road_type == "arterial" else (0.05 if road_type == "loop" or road_type == "slope" else 0.0)
		var lat_weight: float = 0.25 if has_pref_fwd else 1.0
		var score: float = lat_norm * lat_weight - align_bonus - type_bonus

		var is_better: bool = false
		if not best_found:
			is_better = true
		elif surface_y > best_road_y + 0.05:
			# 坂道ランプ直下の視覚パッチ等と重なる場合は高い方の走行面を優先
			is_better = true
		elif absf(surface_y - best_road_y) <= 0.05 and score < best_score:
			is_better = true

		if is_better:
			best_found = true
			best_road_y = surface_y
			best_score = score
			var clamped_long: float = clampf(long_dist, -half_l, half_l)
			best_center = Vector3(seg_center.x, 0.0, seg_center.z) + seg_forward * clamped_long
			best_center.y = surface_y
			best_forward = seg_forward
			best_seg = seg
			best_lat_dist = lat_dist
			best_lat_margin = half_w - absf(lat_dist)
			best_long_margin = half_l - absf(long_dist)

	if not best_found:
		return {
			"on_road": false,
			"road_center": Vector3.ZERO,
			"road_forward": Vector3(0.0, 0.0, 1.0),
			"road_y": 0.0,
			"segment_name": "",
			"road_type": "",
			"surface_type": "",
			"speed_limit_kmh": 0,
			"lane_count": 0,
			"road_width": 0.0,
			"allow_recovery": false,
			"lateral_offset": 0.0,
			"lateral_margin_m": 0.0,
			"longitudinal_margin_m": 0.0,
			"edge_margin_m": 0.0,
		}

	return {
		"on_road": true,
		"road_center": best_center,
		"road_forward": best_forward,
		"road_y": best_road_y,
		"segment_name": str(best_seg.get("name", "")),
		"road_type": str(best_seg.get("road_type", "road")),
		"surface_type": str(best_seg.get("surface_type", "asphalt")),
		"speed_limit_kmh": int(best_seg.get("speed_limit_kmh", 50)),
		"lane_count": int(best_seg.get("lane_count", 2)),
		"road_width": float(best_seg.get("width", 10.0)),
		"allow_recovery": bool(best_seg.get("allow_recovery", true)),
		"lateral_offset": best_lat_dist,
		"lateral_margin_m": best_lat_margin,
		"longitudinal_margin_m": best_long_margin,
		"edge_margin_m": minf(best_lat_margin, best_long_margin),
	}


func find_nearest_safe_road(world_pos: Vector3, preferred_forward: Vector3 = Vector3.ZERO) -> Dictionary:
	var has_pref_fwd: bool = Vector2(preferred_forward.x, preferred_forward.z).length_squared() > 0.0001
	var pref_fwd: Vector3 = Vector3(preferred_forward.x, 0.0, preferred_forward.z).normalized() if has_pref_fwd else Vector3.ZERO

	var best_found: bool = false
	var best_dist_sq: float = INF
	var best_center: Vector3 = Vector3.ZERO
	var best_forward: Vector3 = Vector3(0.0, 0.0, 1.0)
	var best_road_y: float = 0.0
	var best_seg: Dictionary = {}

	for seg in _road_segments:
		if not bool(seg.get("allow_recovery", true)):
			continue
		var seg_center: Vector3 = seg["center"]
		var seg_forward: Vector3 = seg["forward"]
		var seg_length: float = float(seg["length"])
		var half_l: float = seg_length * 0.5
		var road_type: String = str(seg.get("road_type", "road"))
		var end_margin: float = 0.0 if road_type == "curve" else minf(2.0, half_l * 0.25)
		var usable_half_l: float = maxf(half_l - end_margin, 0.0)

		var rel := Vector3(world_pos.x - seg_center.x, 0.0, world_pos.z - seg_center.z)
		var proj_long: float = clampf(rel.dot(seg_forward), -usable_half_l, usable_half_l)
		var t: float = clampf((proj_long + half_l) / maxf(seg_length, 0.001), 0.0, 1.0)
		var surface_y: float = lerpf(float(seg["y_start"]), float(seg["y_end"]), t)
		var pt := Vector3(seg_center.x, 0.0, seg_center.z) + seg_forward * proj_long
		pt.y = surface_y

		var dx: float = world_pos.x - pt.x
		var dz: float = world_pos.z - pt.z
		var dist_sq: float = dx * dx + dz * dz
		# 幹線・ループ道路をアプローチよりわずかに優先
		var priority_penalty: float = 16.0 if road_type == "approach" else 0.0
		var effective_dist_sq: float = dist_sq + priority_penalty

		if not best_found or effective_dist_sq < best_dist_sq:
			best_found = true
			best_dist_sq = effective_dist_sq
			best_center = pt
			best_forward = seg_forward
			if has_pref_fwd and best_forward.dot(pref_fwd) < 0.0:
				best_forward = -best_forward
			best_road_y = surface_y
			best_seg = seg

	if not best_found:
		return {"found": false}

	return {
		"found": true,
		"road_center": best_center,
		"road_forward": best_forward,
		"road_y": best_road_y,
		"segment_name": str(best_seg.get("name", "")),
		"road_type": str(best_seg.get("road_type", "road")),
		"lane_count": int(best_seg.get("lane_count", 2)),
		"road_width": float(best_seg.get("width", 10.0)),
		"distance_m": Vector2(world_pos.x - best_center.x, world_pos.z - best_center.z).length(),
	}


## Phase 9-D: 施設などの進入路を後から追加する（舗装の見た目＋路面判定用セグメント＋デバッグ表示）。
## from は既存道路の路肩上の点、to は進入路の終点。判定セグメントは既存道路と途切れないよう 0.6 m 道路側へ延ばす。
## 道路復帰（R）の復帰先には使わない（allow_recovery = false。進入路上は路面判定上「道路上」）。
func add_access_road(seg_name: String, from_pos: Vector3, to_pos: Vector3, width: float) -> bool:
	var dir := Vector3(to_pos.x - from_pos.x, 0.0, to_pos.z - from_pos.z)
	var length: float = dir.length()
	if length < 1.0 or width <= 0.0 or not is_finite(length):
		return false
	dir /= length
	var yaw_deg: float = rad_to_deg(atan2(dir.x, dir.z))
	var parent: Node3D = get_node_or_null("WorldChunk_0_0") as Node3D
	if parent == null:
		parent = self
	var roads: Node3D = parent.get_node_or_null("AccessRoads") as Node3D
	if roads == null:
		roads = Node3D.new()
		roads.name = "AccessRoads"
		parent.add_child(roads)
	var root := Node3D.new()
	root.name = seg_name
	root.position = Vector3((from_pos.x + to_pos.x) * 0.5, 0.0, (from_pos.z + to_pos.z) * 0.5)
	root.rotation.y = deg_to_rad(yaw_deg)
	roads.add_child(root)
	if _mat_asphalt == null:
		_init_materials()
	_add_visual_box(root, "Surface", Vector3(width, 0.02, length), Vector3(0.0, 0.01, 0.0), _mat_asphalt)
	var edge_x: float = width * 0.5 - 0.3
	_add_visual_box(root, "EdgeL", Vector3(0.15, 0.01, length - 0.6), Vector3(edge_x, 0.022, 0.3), _mat_line_white)
	_add_visual_box(root, "EdgeR", Vector3(0.15, 0.01, length - 0.6), Vector3(-edge_x, 0.022, 0.3), _mat_line_white)
	var overlap: float = 0.6
	var seg_center := Vector3(root.position.x - dir.x * overlap * 0.5, 0.0, root.position.z - dir.z * overlap * 0.5)
	_register_road_segment(seg_name, seg_center, width, length + overlap, yaw_deg, 0.0, 0.0, "approach", "asphalt", 20, 1, false)
	if _road_debug_overlay_root != null:
		_add_debug_overlay_segment(_road_debug_overlay_root, _road_segments.size() - 1)
	return true


func get_road_segment_count() -> int:
	return _road_segments.size()


func get_road_segments() -> Array[Dictionary]:
	return _road_segments.duplicate(true)


func set_road_debug_overlay_visible(visible_state: bool) -> void:
	_road_debug_overlay_visible = visible_state
	if _road_debug_overlay_root != null:
		_road_debug_overlay_root.visible = visible_state


func toggle_road_debug_overlay() -> bool:
	set_road_debug_overlay_visible(not _road_debug_overlay_visible)
	return _road_debug_overlay_visible


func is_road_debug_overlay_visible() -> bool:
	return _road_debug_overlay_visible


func _register_road_segment(
	seg_name: String,
	center: Vector3,
	width: float,
	length: float,
	yaw_deg: float,
	y_start: float = 0.0,
	y_end: float = 0.0,
	road_type: String = "arterial",
	surface_type: String = "asphalt",
	speed_limit_kmh: int = 50,
	lane_count: int = 2,
	allow_recovery: bool = true
) -> void:
	var yaw_rad: float = deg_to_rad(yaw_deg)
	var forward := Vector3(sin(yaw_rad), 0.0, cos(yaw_rad)).normalized()
	var right := Vector3(cos(yaw_rad), 0.0, -sin(yaw_rad)).normalized()
	_road_segments.append({
		"id": seg_name,
		"name": seg_name,
		"road_type": road_type,
		"surface_type": surface_type,
		"speed_limit_kmh": speed_limit_kmh,
		"lane_count": lane_count,
		"bidirectional": lane_count >= 2,
		"allow_recovery": allow_recovery,
		"center": Vector3(center.x, (y_start + y_end) * 0.5, center.z),
		"width": width,
		"length": length,
		"forward": forward,
		"right": right,
		"yaw_deg": yaw_deg,
		"y_start": y_start,
		"y_end": y_end,
	})
	_add_segment_to_grid(_road_segments.size() - 1)


func _grid_cell(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / ROAD_GRID_CELL_M), floori(p.z / ROAD_GRID_CELL_M))


func _add_segment_to_grid(idx: int) -> void:
	var seg: Dictionary = _road_segments[idx]
	var c: Vector3 = seg["center"]
	var half_f: Vector3 = (seg["forward"] as Vector3) * (float(seg["length"]) * 0.5 + 0.5)
	var half_r: Vector3 = (seg["right"] as Vector3) * (float(seg["width"]) * 0.5 + 0.5)
	var min_x: float = INF
	var max_x: float = -INF
	var min_z: float = INF
	var max_z: float = -INF
	for corner in [c + half_f + half_r, c + half_f - half_r, c - half_f + half_r, c - half_f - half_r]:
		min_x = minf(min_x, corner.x)
		max_x = maxf(max_x, corner.x)
		min_z = minf(min_z, corner.z)
		max_z = maxf(max_z, corner.z)
	for cx in range(floori(min_x / ROAD_GRID_CELL_M), floori(max_x / ROAD_GRID_CELL_M) + 1):
		for cz in range(floori(min_z / ROAD_GRID_CELL_M), floori(max_z / ROAD_GRID_CELL_M) + 1):
			var key := Vector2i(cx, cz)
			if not _road_grid.has(key):
				_road_grid[key] = []
			(_road_grid[key] as Array).append(idx)


## 半径内のセルに登録された区間 index（重複なし）
func get_road_segment_indices_near(p: Vector3, radius_m: float) -> Array[int]:
	var out: Array[int] = []
	var seen: Dictionary = {}
	var c0: Vector2i = _grid_cell(Vector3(p.x - radius_m, 0.0, p.z - radius_m))
	var c1: Vector2i = _grid_cell(Vector3(p.x + radius_m, 0.0, p.z + radius_m))
	for cx in range(c0.x, c1.x + 1):
		for cz in range(c0.y, c1.y + 1):
			for idx in _road_grid.get(Vector2i(cx, cz), []):
				if not seen.has(idx):
					seen[idx] = true
					out.append(int(idx))
	return out


## Phase 9-D 最終補修: R（道路復帰）の候補。半径内・高低差内・復帰可（進入路を除く）の各区間について、
## 車両中心に最も近い区間上の点と、その前後 offsets_m の近傍点を候補にし、車両中心からの水平距離順に返す。
func find_recovery_candidates(world_pos: Vector3, preferred_forward: Vector3, radius_m: float, max_height_diff_m: float, offsets_m: Array[float]) -> Array[Dictionary]:
	var has_pref: bool = Vector2(preferred_forward.x, preferred_forward.z).length_squared() > 0.0001
	var pref: Vector3 = Vector3(preferred_forward.x, 0.0, preferred_forward.z).normalized() if has_pref else Vector3.ZERO
	var cands: Array[Dictionary] = []
	for idx in get_road_segment_indices_near(world_pos, radius_m):
		var seg: Dictionary = _road_segments[idx]
		if not bool(seg.get("allow_recovery", true)):
			continue
		var seg_center: Vector3 = seg["center"]
		var seg_forward: Vector3 = seg["forward"]
		var seg_length: float = float(seg["length"])
		var half_l: float = seg_length * 0.5
		var road_type: String = str(seg.get("road_type", "road"))
		var end_margin: float = 0.0 if road_type == "curve" else minf(2.0, half_l * 0.25)
		var usable_half_l: float = maxf(half_l - end_margin, 0.0)
		var dy: float = float(seg["y_end"]) - float(seg["y_start"])
		var slope_deg: float = rad_to_deg(atan2(absf(dy), maxf(seg_length, 0.001)))
		var rel := Vector3(world_pos.x - seg_center.x, 0.0, world_pos.z - seg_center.z)
		var proj: float = clampf(rel.dot(seg_forward), -usable_half_l, usable_half_l)
		var fwd: Vector3 = seg_forward
		if has_pref and fwd.dot(pref) < 0.0:
			fwd = -fwd
		for off in offsets_m:
			var along: float = proj + off
			if off != 0.0 and absf(along) > usable_half_l:
				continue
			var t: float = clampf((along + half_l) / maxf(seg_length, 0.001), 0.0, 1.0)
			var y: float = lerpf(float(seg["y_start"]), float(seg["y_end"]), t)
			if absf(y - world_pos.y) > max_height_diff_m:
				continue
			var pt := Vector3(seg_center.x, 0.0, seg_center.z) + seg_forward * along
			pt.y = y
			var dist: float = Vector2(world_pos.x - pt.x, world_pos.z - pt.z).length()
			if dist > radius_m:
				continue
			# 幹線・ループを補助的な接続路（approach）よりわずかに優先（従来の最寄り探索と同じ方針）
			var score: float = dist + (4.0 if road_type == "approach" else 0.0)
			cands.append({
				"road_center": pt, "road_forward": fwd, "road_y": y, "segment_name": str(seg.get("name", "")),
				"road_type": road_type, "lane_count": int(seg.get("lane_count", 2)), "road_width": float(seg.get("width", 10.0)),
				"slope_deg": slope_deg, "distance_m": dist, "score": score,
			})
	cands.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) < float(b["score"]))
	# 1 m 以内の重複候補（区間の継ぎ目・交差点の重なり）を除く
	var out: Array[Dictionary] = []
	for c in cands:
		var dup: bool = false
		for o in out:
			if (o["road_center"] as Vector3).distance_to(c["road_center"]) < 1.0:
				dup = true
				break
		if not dup:
			out.append(c)
	return out


func _build_road_debug_overlay(parent: Node3D) -> void:
	var overlay := Node3D.new()
	overlay.name = "RoadDebugOverlay"
	overlay.visible = _road_debug_overlay_visible
	parent.add_child(overlay)
	_road_debug_overlay_root = overlay

	var mat_fill_main := StandardMaterial3D.new()
	mat_fill_main.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat_fill_main.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat_fill_main.albedo_color = Color(0.10, 0.88, 0.72, 0.28)
	mat_fill_main.cull_mode = BaseMaterial3D.CULL_DISABLED

	var mat_fill_approach := StandardMaterial3D.new()
	mat_fill_approach.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat_fill_approach.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat_fill_approach.albedo_color = Color(0.24, 0.72, 1.0, 0.28)
	mat_fill_approach.cull_mode = BaseMaterial3D.CULL_DISABLED

	var mat_border := StandardMaterial3D.new()
	mat_border.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat_border.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat_border.albedo_color = Color(0.22, 1.0, 0.86, 0.80)

	var mat_centerline := StandardMaterial3D.new()
	mat_centerline.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat_centerline.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat_centerline.albedo_color = Color(1.0, 0.90, 0.20, 0.85)

	_overlay_mats = {"fill_main": mat_fill_main, "fill_approach": mat_fill_approach, "border": mat_border, "centerline": mat_centerline}
	for i in range(_road_segments.size()):
		_add_debug_overlay_segment(overlay, i)



func _add_debug_overlay_segment(overlay: Node3D, i: int) -> void:
	var seg: Dictionary = _road_segments[i]
	var mat_fill_main: StandardMaterial3D = _overlay_mats["fill_main"]
	var mat_fill_approach: StandardMaterial3D = _overlay_mats["fill_approach"]
	var mat_border: StandardMaterial3D = _overlay_mats["border"]
	var mat_centerline: StandardMaterial3D = _overlay_mats["centerline"]
	var seg_center: Vector3 = seg["center"]
	var seg_w: float = float(seg["width"])
	var seg_l: float = float(seg["length"])
	var yaw_deg: float = float(seg.get("yaw_deg", 0.0))
	var y_start: float = float(seg["y_start"])
	var y_end: float = float(seg["y_end"])
	var dy: float = y_end - y_start
	var slope_len: float = sqrt(seg_l * seg_l + dy * dy)
	var pitch_rad: float = -atan2(dy, maxf(seg_l, 0.001))
	var road_type: String = str(seg.get("road_type", "arterial"))

	var seg_node := Node3D.new()
	seg_node.name = "DebugSeg_%d" % i
	seg_node.position = Vector3(seg_center.x, seg_center.y + 0.06, seg_center.z)
	seg_node.rotation = Vector3(pitch_rad, deg_to_rad(yaw_deg), 0.0)
	overlay.add_child(seg_node)

	var fill_mat: StandardMaterial3D = mat_fill_approach if road_type == "approach" else mat_fill_main
	var fill_mesh := _add_visual_box(seg_node, "Fill", Vector3(seg_w, 0.02, slope_len), Vector3.ZERO, fill_mat)
	fill_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var edge_x: float = seg_w * 0.5 - 0.06
	var edge_l := _add_visual_box(seg_node, "BorderL", Vector3(0.12, 0.03, slope_len), Vector3(edge_x, 0.015, 0.0), mat_border)
	var edge_r := _add_visual_box(seg_node, "BorderR", Vector3(0.12, 0.03, slope_len), Vector3(-edge_x, 0.015, 0.0), mat_border)
	var center_strip := _add_visual_box(seg_node, "CenterLine", Vector3(0.12, 0.03, slope_len), Vector3(0.0, 0.02, 0.0), mat_centerline)
	edge_l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	edge_r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	center_strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _init_materials() -> void:
	_mat_grass = _make_mat(Color(0.28, 0.44, 0.24), 0.95)
	_mat_asphalt = _make_mat(Color(0.20, 0.21, 0.23), 0.90)
	_mat_line_white = _make_mat(Color(0.92, 0.92, 0.90), 0.70)
	_mat_line_yellow = _make_mat(Color(0.92, 0.74, 0.16), 0.70)
	_mat_concrete = _make_mat(Color(0.62, 0.63, 0.61), 0.85)
	_mat_building_a = _make_mat(Color(0.80, 0.78, 0.72), 0.80)
	_mat_building_b = _make_mat(Color(0.68, 0.74, 0.78), 0.78)
	_mat_building_roof = _make_mat(Color(0.32, 0.35, 0.40), 0.75)
	_mat_cone_orange = _make_mat(Color(0.95, 0.36, 0.08), 0.55)
	_mat_metal = _make_mat(Color(0.42, 0.45, 0.48), 0.45, 0.5)
	_mat_guardrail = _make_mat(Color(0.76, 0.78, 0.80), 0.40, 0.4)
	_mat_station_red = _make_mat(Color(0.84, 0.16, 0.14), 0.48, 0.1)
	_mat_station_white = _make_mat(Color(0.94, 0.94, 0.92), 0.55)
	_mat_station_dark = _make_mat(Color(0.16, 0.18, 0.22), 0.65)
	_mat_station_light_panel = _make_emissive_mat(Color(0.96, 0.95, 0.90), Color(1.0, 0.96, 0.86), 0.35)
	_mat_station_sign_face = _make_emissive_mat(Color(0.95, 0.95, 0.92), Color(1.0, 0.96, 0.86), 0.45)


func _make_mat(color: Color, roughness: float = 0.8, metallic: float = 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	return mat


func _make_emissive_mat(albedo: Color, emission_color: Color, roughness: float = 0.45) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo
	mat.roughness = roughness
	mat.emission_enabled = true
	mat.emission = emission_color
	mat.emission_energy_multiplier = 0.0
	return mat


func _build_ground_and_perimeter(parent: Node3D) -> void:
	# 500m x 500m の平坦な地面（上面 y = 0.0）
	_add_static_box(
		parent,
		"Ground",
		Vector3(WORLD_SIZE_M, 2.0, WORLD_SIZE_M),
		Vector3(0.0, -1.0, 0.0),
		_mat_grass
	)

	# 外周フェンス（コースアウト防止の衝突壁）
	var wall_h: float = 1.4
	var wall_t: float = 1.0
	_add_static_box(parent, "PerimeterNorth", Vector3(WORLD_SIZE_M, wall_h, wall_t), Vector3(0.0, wall_h * 0.5, HALF_WORLD_M), _mat_concrete)
	_add_static_box(parent, "PerimeterSouth", Vector3(WORLD_SIZE_M, wall_h, wall_t), Vector3(0.0, wall_h * 0.5, -HALF_WORLD_M), _mat_concrete)
	_add_static_box(parent, "PerimeterEast", Vector3(wall_t, wall_h, WORLD_SIZE_M), Vector3(HALF_WORLD_M, wall_h * 0.5, 0.0), _mat_concrete)
	_add_static_box(parent, "PerimeterWest", Vector3(wall_t, wall_h, WORLD_SIZE_M), Vector3(-HALF_WORLD_M, wall_h * 0.5, 0.0), _mat_concrete)


func _build_road_network(parent: Node3D) -> void:
	var roads := Node3D.new()
	roads.name = "Roads"
	parent.add_child(roads)

	# 1. メイン南北直線道路（全長 400m, 幅 10m）
	_add_road_strip(roads, "MainNorthSouth", Vector3(0.0, 0.0, 0.0), 10.0, 400.0, 0.0, true)

	# 2. 東西幹線道路（z = 80m, 全長 360m, 幅 10m）→ (0, 0, 80) がメイン交差点
	_add_road_strip(roads, "MainEastWest", Vector3(0.0, 0.0, 80.0), 10.0, 360.0, 90.0, true)

	# 交差点の停止線・横断歩道風ライン
	_build_intersection_markings(roads, Vector3(0.0, 0.0, 80.0))

	# 3. 東側ループ道路（カーブ検証用）
	# 東側の南北ストレート (x = 100, z = -40..50)
	_add_road_strip(roads, "EastStraight", Vector3(100.0, 0.0, 5.0), 9.0, 90.0, 0.0, true, "loop", 50)
	# 南側の東西ストレート (z = -70, x = 30..70)
	_add_road_strip(roads, "SouthConnector", Vector3(50.0, 0.0, -70.0), 9.0, 40.0, 90.0, true, "loop", 40)

	# 滑らかな 90 度カーブ 3 箇所（セグメント分割で再利用可能なカーブ生成）
	# 北東カーブ: 中心 (70, 0, 50), 半径 30m, 0° -> 90°
	_add_curved_road(roads, "CurveNorthEast", Vector3(70.0, 0.0, 50.0), 30.0, 9.0, 0.0, 90.0, 10)
	# 南東カーブ: 中心 (70, 0, -40), 半径 30m, -90° -> 0°
	_add_curved_road(roads, "CurveSouthEast", Vector3(70.0, 0.0, -40.0), 30.0, 9.0, -90.0, 0.0, 10)
	# 南西カーブ: 中心 (30, 0, -40), 半径 30m, -180° -> -90°
	_add_curved_road(roads, "CurveSouthWest", Vector3(30.0, 0.0, -40.0), 30.0, 9.0, -180.0, -90.0, 10)


func _build_intersection_markings(parent: Node3D, center: Vector3) -> void:
	# 交差点中央パッチ（路面重なり防止のためわずかに高く）
	_add_visual_box(parent, "IntersectionPatch", Vector3(10.6, 0.025, 10.6), center + Vector3(0.0, 0.015, 0.0), _mat_asphalt)

	# 停止線 4 方向（Phase 9-E: 左側通行の進入車線側へ修正。北上車線は +X 側、東進車線は -Z 側）
	_add_visual_box(parent, "StopLineS", Vector3(4.5, 0.01, 0.45), center + Vector3(2.4, 0.032, -7.0), _mat_line_white)
	_add_visual_box(parent, "StopLineN", Vector3(4.5, 0.01, 0.45), center + Vector3(-2.4, 0.032, 7.0), _mat_line_white)
	_add_visual_box(parent, "StopLineW", Vector3(0.45, 0.01, 4.5), center + Vector3(-7.0, 0.032, -2.4), _mat_line_white)
	_add_visual_box(parent, "StopLineE", Vector3(0.45, 0.01, 4.5), center + Vector3(7.0, 0.032, 2.4), _mat_line_white)

	# 横断歩道ストライプ（南側・北側）
	for i in range(-4, 5):
		var offset_x: float = float(i) * 1.0
		_add_visual_box(parent, "CrosswalkS_%d" % i, Vector3(0.45, 0.01, 2.4), center + Vector3(offset_x, 0.032, -5.6), _mat_line_white)
		_add_visual_box(parent, "CrosswalkN_%d" % i, Vector3(0.45, 0.01, 2.4), center + Vector3(offset_x, 0.032, 5.6), _mat_line_white)


func _build_parking_lot(parent: Node3D) -> void:
	var parking := Node3D.new()
	parking.name = "ParkingLot"
	parent.add_child(parking)

	var lot_center := Vector3(-24.0, 0.0, 6.0)
	# 駐車場舗装 (28m x 36m) + 道路接続エプロン
	_add_visual_box(parking, "ParkingSurface", Vector3(28.0, 0.02, 36.0), lot_center + Vector3(0.0, 0.01, 0.0), _mat_asphalt)
	_add_visual_box(parking, "ParkingEntrance", Vector3(10.0, 0.02, 12.0), Vector3(-9.0, 0.01, 6.0), _mat_asphalt)
	_register_road_segment("ParkingEntrance", Vector3(-9.0, 0.0, 6.0), 12.0, 10.0, 90.0, 0.0, 0.0, "approach", "asphalt", 20, 1, true)

	# 駐車枠白線（6台分）と車止め（衝突あり）
	for i in range(6):
		var z_pos: float = lot_center.z - 12.0 + float(i) * 4.5
		_add_visual_box(parking, "ParkLine_%d" % i, Vector3(5.5, 0.01, 0.15), Vector3(lot_center.x - 8.0, 0.026, z_pos), _mat_line_white)
		if i < 5:
			_add_static_box(parking, "WheelStop_%d" % i, Vector3(0.25, 0.16, 2.0), Vector3(lot_center.x - 10.2, 0.08, z_pos + 2.25), _mat_concrete)


func _build_gentle_slope_course(parent: Node3D) -> void:
	# 緩やかな坂道テストコース（x = -68m ライン、勾配約 5.7°）
	var slope_root := Node3D.new()
	slope_root.name = "GentleSlopeCourse"
	parent.add_child(slope_root)

	var road_w: float = 12.0
	var ramp_len: float = 45.0
	var peak_h: float = 4.5
	var slope_angle_rad: float = atan2(peak_h, ramp_len)
	var hyp_len: float = sqrt(ramp_len * ramp_len + peak_h * peak_h)
	var base_x: float = -68.0

	# 東西幹線(z=80)から坂道へ繋ぐ接続路
	_add_road_strip(slope_root, "SlopeAccessNorth", Vector3(base_x, 0.0, 72.5), 10.0, 18.0, 0.0, false, "slope", 40)

	# 上りスロープ (z = -35 -> +10)
	var up_ramp := _add_static_box(
		slope_root,
		"RampUp",
		Vector3(road_w, 0.5, hyp_len),
		Vector3(base_x, peak_h * 0.5 - 0.25, -12.5),
		_mat_asphalt
	)
	up_ramp.rotation.x = -slope_angle_rad
	_register_road_segment("RampUp", Vector3(base_x, 0.0, -12.5), road_w, ramp_len, 0.0, 0.0, peak_h, "slope", "asphalt", 40, 2, true)

	# 高台フラット部 (z = +10 -> +36, y = 4.5m)
	_add_static_box(
		slope_root,
		"SlopePlateau",
		Vector3(road_w, 0.5, 26.0),
		Vector3(base_x, peak_h - 0.25, 23.0),
		_mat_asphalt
	)
	_register_road_segment("SlopePlateau", Vector3(base_x, peak_h, 23.0), road_w, 26.0, 0.0, peak_h, peak_h, "slope", "asphalt", 40, 2, true)

	# 下りスロープ (z = +36 -> +66, 勾配約 5.7°) ＋ 取付部 (z = +66 -> +73.8, 約 10.9°) で地面に下ろし、
	# 歩道 (z = 74.4 ± 0.55) と東西幹線 (z = 75〜85) は平坦なまま横切って合流する（通常の出入口と同じ）。
	# 旧版は同じ勾配のまま z = 81 まで延びており、歩道と東行き車線 (z = 75〜80) 上に高さ 0.05〜0.66 m の
	# 段差（側面は垂直）として張り出していた（Phase 9-E で東西方向の車両・歩行者がこの側面に衝突して判明）。
	# 坂道試験で使う z = 36〜66 の面（中心 z = 58.5 付近の高さ・勾配）は旧版と同一に保つ。
	var tan_s: float = peak_h / ramp_len
	var down_top_z: float = 36.0
	var down_cut_z: float = 66.0
	var road_edge_z: float = 73.8
	var cut_h: float = peak_h - (down_cut_z - down_top_z) * tan_s
	_add_slope_box(slope_root, "RampDown", base_x, road_w, down_top_z, peak_h, down_cut_z, cut_h)
	_add_slope_box(slope_root, "RampDownApproach", base_x, road_w, down_cut_z, cut_h, road_edge_z, 0.0)
	_register_road_segment("RampDown", Vector3(base_x, 0.0, (down_top_z + down_cut_z) * 0.5), road_w, down_cut_z - down_top_z, 0.0, peak_h, cut_h, "slope", "asphalt", 40, 2, true)
	_register_road_segment("RampDownApproach", Vector3(base_x, 0.0, (down_cut_z + road_edge_z) * 0.5), road_w, road_edge_z - down_cut_z, 0.0, cut_h, 0.0, "slope", "asphalt", 40, 2, true)

	# 高台の両脇ガードレール（転落防止・衝突判定あり）
	_add_static_box(slope_root, "PlateauGuardL", Vector3(0.3, 0.9, 26.0), Vector3(base_x - road_w * 0.5, peak_h + 0.45, 23.0), _mat_guardrail)
	_add_static_box(slope_root, "PlateauGuardR", Vector3(0.3, 0.9, 26.0), Vector3(base_x + road_w * 0.5, peak_h + 0.45, 23.0), _mat_guardrail)


## 上面が (z0, y0) から (z1, y1) を結ぶ厚さ 0.5 m の傾斜板（z 方向に下る/上る）を置く。
func _add_slope_box(parent: Node3D, node_name: String, x: float, width: float, z0: float, y0: float, z1: float, y1: float) -> StaticBody3D:
	var dz: float = z1 - z0
	var dy: float = y1 - y0
	var length: float = sqrt(dz * dz + dy * dy)
	var angle: float = atan2(-dy, dz)
	var normal := Vector3(0.0, cos(angle), sin(angle))
	var top_mid := Vector3(x, (y0 + y1) * 0.5, (z0 + z1) * 0.5)
	var box := _add_static_box(parent, node_name, Vector3(width, 0.5, length), top_mid - normal * 0.25, _mat_asphalt)
	box.rotation.x = angle
	return box


func _build_obstacles_and_markers(parent: Node3D) -> void:
	var props := Node3D.new()
	props.name = "ObstaclesAndMarkers"
	parent.add_child(props)

	# 距離感確認用の 50m 間隔マイルストーン柱（南北道路沿い）
	for z_val in range(-150, 200, 50):
		_add_lamp_post(props, "LampEast_%d" % z_val, Vector3(6.8, 0.0, float(z_val)))
		_add_lamp_post(props, "LampWest_%d" % z_val, Vector3(-6.8, 0.0, float(z_val)))

	# 衝突判定のあるテスト障害物（コンクリートブロック・カラーコーン・ガードレール）
	_add_static_box(props, "TestBarrierBlock1", Vector3(2.4, 0.9, 0.8), Vector3(12.0, 0.45, 32.0), _mat_concrete)
	_add_static_box(props, "TestBarrierBlock2", Vector3(2.4, 0.9, 0.8), Vector3(15.0, 0.45, 38.0), _mat_concrete)

	# 交差点付近のガードレール
	_add_static_box(props, "IntersectionGuardNE", Vector3(14.0, 0.8, 0.3), Vector3(18.0, 0.4, 86.2), _mat_guardrail)
	_add_static_box(props, "IntersectionGuardNW", Vector3(14.0, 0.8, 0.3), Vector3(-18.0, 0.4, 86.2), _mat_guardrail)

	# 道路脇のカラーコーン列（衝突判定あり）
	for i in range(5):
		_add_cone(props, "Cone_%d" % i, Vector3(6.2, 0.0, 18.0 + float(i) * 4.5))


func _build_simple_buildings(parent: Node3D) -> void:
	var buildings := Node3D.new()
	buildings.name = "SimpleBuildings"
	parent.add_child(buildings)

	# 距離感・スケール感を確認するための簡易建物群（すべて衝突判定あり）
	# 1. 駐車場奥のコンビニ風建物
	_add_building(buildings, "ConvenienceStore", Vector3(-42.0, 0.0, 6.0), Vector3(10.0, 4.2, 18.0), _mat_building_a)
	# 2. 東側の倉庫風建物
	_add_building(buildings, "WarehouseEast", Vector3(34.0, 0.0, 28.0), Vector3(18.0, 7.5, 26.0), _mat_building_b)
	# 3. 交差点北東の商業ビル風建物
	_add_building(buildings, "CornerBuildingNE", Vector3(26.0, 0.0, 108.0), Vector3(16.0, 12.0, 16.0), _mat_building_a)
	# 4. 交差点北西の簡易建物
	_add_building(buildings, "CornerBuildingNW", Vector3(-28.0, 0.0, 112.0), Vector3(14.0, 8.0, 20.0), _mat_building_b)
	# 5. 南側の住宅風ブロック
	_add_building(buildings, "HouseSouth1", Vector3(-24.0, 0.0, -56.0), Vector3(10.0, 5.5, 9.0), _mat_building_a)
	_add_building(buildings, "HouseSouth2", Vector3(-24.0, 0.0, -72.0), Vector3(10.0, 5.5, 9.0), _mat_building_b)


func _build_fuel_station(parent: Node3D) -> void:
	# 開発用ガソリンスタンド（メイン南北道路・東西幹線交差点手前の東側ロードサイド）
	# 中心 (22.0, 0.0, 58.0): WarehouseEast(z<=41), LampEast_50(6.8,0,50), MainEastWest(z=75..85) と非干渉
	var station := FuelStation.new()
	station.name = "FuelStation"
	station.position = Vector3(22.0, 0.0, 58.0)
	station.station_id = "station_central_01"
	station.station_name = "Kaze Central Gas Station"
	parent.add_child(station)
	_fuel_station = station

	# 1. 舗装エプロン＆南北・東西道路への接続アプローチ（視覚レイヤー、段差なし）
	_add_visual_box(station, "StationApron", Vector3(22.0, 0.02, 22.0), Vector3(0.0, 0.01, 0.0), _mat_concrete)
	# MainNorthSouth (x = +5) からの接続アプローチ (x = 5..11, z = 52..68)
	_add_visual_box(station, "ApproachWest", Vector3(6.2, 0.02, 16.0), Vector3(-14.0, 0.01, 2.0), _mat_asphalt)
	_register_road_segment("StationApproachWest", Vector3(8.0, 0.0, 60.0), 16.0, 6.2, 90.0, 0.0, 0.0, "approach", "asphalt", 20, 1, true)
	# MainEastWest (z = 75) からの接続アプローチ (x = 14..26, z = 69..75)
	_add_visual_box(station, "ApproachNorth", Vector3(12.0, 0.02, 6.2), Vector3(-2.0, 0.01, 14.0), _mat_asphalt)
	_register_road_segment("StationApproachNorth", Vector3(20.0, 0.0, 72.0), 12.0, 6.2, 0.0, 0.0, 0.0, "approach", "asphalt", 20, 1, true)

	# 2. 給油レーン路面マーカー（西レーン x=-2.7 / 東レーン x=+2.7）
	for lane_idx in range(2):
		var lx: float = -2.7 if lane_idx == 0 else 2.7
		var tag: String = "West" if lane_idx == 0 else "East"
		_add_visual_box(station, "LaneLineL_%s" % tag, Vector3(0.14, 0.01, 6.2), Vector3(lx - 1.4, 0.025, 0.0), _mat_line_yellow)
		_add_visual_box(station, "LaneLineR_%s" % tag, Vector3(0.14, 0.01, 6.2), Vector3(lx + 1.4, 0.025, 0.0), _mat_line_yellow)
		_add_visual_box(station, "LaneStopF_%s" % tag, Vector3(2.94, 0.01, 0.18), Vector3(lx, 0.025, 3.0), _mat_line_yellow)
		_add_visual_box(station, "LaneStopB_%s" % tag, Vector3(2.94, 0.01, 0.18), Vector3(lx, 0.025, -3.0), _mat_line_yellow)

	# 3. キャノピー（屋根）＋ 赤いアクセント帯（プリミティブ形状）
	_add_visual_box(station, "CanopyMain", Vector3(12.2, 0.65, 11.2), Vector3(0.0, 4.75, 0.0), _mat_station_white)
	_add_visual_box(station, "CanopyStripe", Vector3(12.4, 0.28, 11.4), Vector3(0.0, 4.92, 0.0), _mat_station_red)

	# 4. キャノピー支柱 4 本（衝突あり・車両が余裕で通過できる間隔 9.6m x 8.8m）
	var pillar_coords: Array[Vector3] = [
		Vector3(-4.8, 2.25, -4.4),
		Vector3(-4.8, 2.25, 4.4),
		Vector3(4.8, 2.25, -4.4),
		Vector3(4.8, 2.25, 4.4),
	]
	for i in range(pillar_coords.size()):
		_add_static_box(station, "CanopyPillar_%d" % i, Vector3(0.45, 4.5, 0.45), pillar_coords[i], _mat_station_white)
		_add_visual_box(station, "PillarBase_%d" % i, Vector3(0.56, 0.8, 0.56), Vector3(pillar_coords[i].x, 0.4, pillar_coords[i].z), _mat_station_red)

	# 5. 中央給油アイランド＆給油機 2 台（衝突あり）
	_add_static_box(station, "PumpIsland", Vector3(1.3, 0.22, 6.4), Vector3(0.0, 0.11, 0.0), _mat_concrete)
	for pump_idx in range(2):
		var pz: float = -1.75 if pump_idx == 0 else 1.75
		var pump_body := _add_static_box(
			station,
			"FuelPump_%d" % (pump_idx + 1),
			Vector3(0.82, 1.65, 0.72),
			Vector3(0.0, 1.045, pz),
			_mat_station_white
		)
		_add_visual_box(pump_body, "PumpTop", Vector3(0.86, 0.26, 0.76), Vector3(0.0, 0.72, 0.0), _mat_station_red)
		_add_visual_box(pump_body, "PumpScreenW", Vector3(0.04, 0.36, 0.46), Vector3(-0.42, 0.22, 0.0), _mat_station_dark)
		_add_visual_box(pump_body, "PumpScreenE", Vector3(0.04, 0.36, 0.46), Vector3(0.42, 0.22, 0.0), _mat_station_dark)

	# 6. サービスオフィス小建物（東側奥・衝突あり）
	_add_building(station, "StationOffice", Vector3(8.2, 0.0, 0.0), Vector3(4.2, 3.6, 8.4), _mat_station_white)
	_add_visual_box(station, "OfficeAccent", Vector3(4.35, 0.32, 8.55), Vector3(8.2, 3.35, 0.0), _mat_station_red)

	# 7. 価格看板サインポール（道路側から目立つ南西角・衝突あり）
	_station_night_lights.clear()
	var sign_pos := Vector3(-8.5, 0.0, -7.5)
	_add_static_box(station, "SignPole", Vector3(0.32, 5.4, 0.32), sign_pos + Vector3(0.0, 2.7, 0.0), _mat_metal)
	_add_static_box(station, "SignBoard", Vector3(2.2, 2.6, 0.36), sign_pos + Vector3(0.0, 4.4, 0.0), _mat_station_red)
	var sign_face_s := _add_visual_box(station, "SignFaceS", Vector3(1.9, 1.8, 0.04), sign_pos + Vector3(0.0, 4.2, -0.19), _mat_station_sign_face)
	var sign_face_n := _add_visual_box(station, "SignFaceN", Vector3(1.9, 1.8, 0.04), sign_pos + Vector3(0.0, 4.2, 0.19), _mat_station_sign_face)
	sign_face_s.set_meta("base_emission_energy", 1.6)
	sign_face_n.set_meta("base_emission_energy", 1.6)

	var sign_label_s := Label3D.new()
	sign_label_s.name = "SignLabelSouth"
	sign_label_s.text = "GAS STATION\nREGULAR\n¥175 / L"
	sign_label_s.pixel_size = 0.008
	sign_label_s.font_size = 44
	sign_label_s.modulate = Color(0.12, 0.14, 0.18)
	sign_label_s.position = sign_pos + Vector3(0.0, 4.2, -0.23)
	sign_label_s.rotation_degrees.y = 180.0
	station.add_child(sign_label_s)

	var sign_label_n := Label3D.new()
	sign_label_n.name = "SignLabelNorth"
	sign_label_n.text = "GAS STATION\nREGULAR\n¥175 / L"
	sign_label_n.pixel_size = 0.008
	sign_label_n.font_size = 44
	sign_label_n.modulate = Color(0.12, 0.14, 0.18)
	sign_label_n.position = sign_pos + Vector3(0.0, 4.2, 0.23)
	station.add_child(sign_label_n)

	# 8. 給油可能エリア Area3D（両レーンを覆う 11.0m x 4.0m x 10.6m）
	var zone := Area3D.new()
	zone.name = "RefuelZone"
	zone.position = Vector3(0.0, 2.0, 0.0)
	zone.monitoring = true
	zone.monitorable = false

	var zone_col := CollisionShape3D.new()
	zone_col.name = "ZoneShape"
	var zone_box := BoxShape3D.new()
	var zone_half := Vector3(5.5, 2.0, 5.3)
	zone_box.size = zone_half * 2.0
	zone_col.shape = zone_box
	zone.add_child(zone_col)

	station.add_child(zone)
	station.set_refuel_zone(zone, zone_half)

	# 9. 簡易夜間照明（キャノピー下 OmniLight3D + 発光パネル + 看板照明、DayNightController が自動制御）
	var night_lights_root := Node3D.new()
	night_lights_root.name = "StationNightLighting"
	station.add_child(night_lights_root)

	var canopy_light_w := _add_station_omni_light(
		night_lights_root,
		"CanopyLightWest",
		Vector3(-2.7, 4.30, 0.0),
		Color(1.0, 0.96, 0.88),
		2.6,
		15.0
	)
	var canopy_light_e := _add_station_omni_light(
		night_lights_root,
		"CanopyLightEast",
		Vector3(2.7, 4.30, 0.0),
		Color(1.0, 0.96, 0.88),
		2.6,
		15.0
	)
	var sign_light := _add_station_omni_light(
		night_lights_root,
		"SignLight",
		sign_pos + Vector3(0.0, 3.2, -0.9),
		Color(1.0, 0.94, 0.80),
		1.1,
		9.0
	)

	var canopy_fixture_w := _add_visual_box(
		night_lights_root,
		"CanopyFixtureWest",
		Vector3(1.4, 0.06, 4.6),
		Vector3(-2.7, 4.41, 0.0),
		_mat_station_light_panel
	)
	var canopy_fixture_e := _add_visual_box(
		night_lights_root,
		"CanopyFixtureEast",
		Vector3(1.4, 0.06, 4.6),
		Vector3(2.7, 4.41, 0.0),
		_mat_station_light_panel
	)
	canopy_fixture_w.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	canopy_fixture_e.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	canopy_fixture_w.set_meta("base_emission_energy", 2.2)
	canopy_fixture_e.set_meta("base_emission_energy", 2.2)

	_station_night_lights.append(canopy_light_w)
	_station_night_lights.append(canopy_light_e)
	_station_night_lights.append(sign_light)
	_station_night_lights.append(canopy_fixture_w)
	_station_night_lights.append(canopy_fixture_e)
	_station_night_lights.append(sign_face_s)
	_station_night_lights.append(sign_face_n)


func _add_station_omni_light(parent: Node3D, node_name: String, pos: Vector3, color: Color, base_energy: float, light_range: float) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.name = node_name
	light.position = pos
	light.light_color = color
	light.light_energy = 0.0
	light.omni_range = light_range
	light.omni_attenuation = 1.25
	light.shadow_enabled = false
	light.visible = false
	light.set_meta("base_energy", base_energy)
	parent.add_child(light)
	return light


## -----------------------------------------------------------------------------
## 再利用可能なプリミティブ生成ヘルパー
## -----------------------------------------------------------------------------

func _add_road_strip(
	parent: Node3D,
	node_name: String,
	center: Vector3,
	width: float,
	length: float,
	yaw_deg: float,
	with_center_dashes: bool,
	road_type: String = "arterial",
	speed_limit_kmh: int = 50,
	segment_label: String = ""
) -> Node3D:
	var road := Node3D.new()
	road.name = node_name
	road.position = center
	road.rotation_degrees.y = yaw_deg
	parent.add_child(road)
	var reg_name: String = segment_label if segment_label != "" else node_name
	_register_road_segment(reg_name, center, width, length, yaw_deg, center.y, center.y, road_type, "asphalt", speed_limit_kmh, 2, true)

	# 路面（視覚レイヤー：地面との Z-fighting を避けるため y = 0.01）
	_add_visual_box(road, "Surface", Vector3(width, 0.02, length), Vector3(0.0, 0.01, 0.0), _mat_asphalt)

	# 外側白線
	var edge_x: float = width * 0.5 - 0.35
	_add_visual_box(road, "EdgeL", Vector3(0.18, 0.01, length), Vector3(edge_x, 0.022, 0.0), _mat_line_white)
	_add_visual_box(road, "EdgeR", Vector3(0.18, 0.01, length), Vector3(-edge_x, 0.022, 0.0), _mat_line_white)

	# 中央破線
	if with_center_dashes:
		var dash_len: float = 4.0
		var gap_len: float = 5.0
		var step: float = dash_len + gap_len
		var z_cursor: float = -length * 0.5 + step * 0.5
		var idx: int = 0
		while z_cursor < length * 0.5 - dash_len * 0.5:
			_add_visual_box(road, "Dash_%d" % idx, Vector3(0.18, 0.01, dash_len), Vector3(0.0, 0.023, z_cursor), _mat_line_yellow)
			z_cursor += step
			idx += 1

	return road


func _add_curved_road(parent: Node3D, node_name: String, pivot: Vector3, radius: float, width: float, start_deg: float, end_deg: float, segments: int) -> void:
	var curve_root := Node3D.new()
	curve_root.name = node_name
	parent.add_child(curve_root)

	var total_rad: float = deg_to_rad(end_deg - start_deg)
	var step_rad: float = total_rad / float(segments)
	var seg_len: float = absf(radius * step_rad) * 1.12

	for i in range(segments):
		var a0: float = deg_to_rad(start_deg) + step_rad * float(i)
		var a_mid: float = a0 + step_rad * 0.5
		var seg_pos := Vector3(
			pivot.x + cos(a_mid) * radius,
			0.0,
			pivot.z + sin(a_mid) * radius
		)
		# 接線方向に向ける
		var tangent := Vector3(-sin(a_mid), 0.0, cos(a_mid))
		var yaw_deg: float = rad_to_deg(atan2(tangent.x, tangent.z))
		_add_road_strip(curve_root, "Seg_%d" % i, seg_pos, width, seg_len, yaw_deg, false, "curve", 40, "%s/Seg_%d" % [node_name, i])


func _add_lamp_post(parent: Node3D, node_name: String, pos: Vector3) -> void:
	var pole := _add_static_box(parent, node_name, Vector3(0.24, 5.5, 0.24), pos + Vector3(0.0, 2.75, 0.0), _mat_metal)
	_add_visual_box(pole, "MarkerBand", Vector3(0.30, 0.4, 0.30), Vector3(0.0, -1.5, 0.0), _mat_cone_orange)


func _add_cone(parent: Node3D, node_name: String, pos: Vector3) -> void:
	_add_static_box(parent, node_name, Vector3(0.45, 0.72, 0.45), pos + Vector3(0.0, 0.36, 0.0), _mat_cone_orange)


func _add_building(parent: Node3D, node_name: String, base_pos: Vector3, size: Vector3, wall_mat: Material) -> void:
	var body := _add_static_box(parent, node_name, size, base_pos + Vector3(0.0, size.y * 0.5, 0.0), wall_mat)
	_add_visual_box(body, "Roof", Vector3(size.x + 0.4, 0.35, size.z + 0.4), Vector3(0.0, size.y * 0.5 + 0.175, 0.0), _mat_building_roof)


func _add_static_box(parent: Node3D, node_name: String, box_size: Vector3, pos: Vector3, mat: Material) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = node_name
	body.position = pos

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = box_size
	col.shape = shape
	body.add_child(col)

	var mesh_inst := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = box_size
	mesh_inst.mesh = box
	mesh_inst.material_override = mat
	body.add_child(mesh_inst)

	parent.add_child(body)
	return body


func _add_visual_box(parent: Node3D, node_name: String, box_size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.name = node_name
	var box := BoxMesh.new()
	box.size = box_size
	mesh_inst.mesh = box
	mesh_inst.position = pos
	mesh_inst.material_override = mat
	parent.add_child(mesh_inst)
	return mesh_inst
