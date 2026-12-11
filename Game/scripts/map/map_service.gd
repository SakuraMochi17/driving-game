class_name MapService
extends RefCounted
## 地図データ（Phase 9-F）。既存の道路区間（TestWorldBuilder.get_road_segments）と施設（FacilityRegistry）から
## 2D 地図用の描画データと目的地を作る。将来のマップ拡張では、道路・施設の供給元を差し替えるだけで済む（描画は MapView）。
## 座標は水平面 (x, z)。北 = -Z（ワールドの前方 = -Z、ヨー 0）。本格的なルート検索・カーナビは対象外（直線距離と方向のみ）。

signal destination_changed

const FACILITY_ICON: Dictionary = {
	FacilityDefinition.TYPE_HOME: "H",
	FacilityDefinition.TYPE_CONVENIENCE_STORE: "S",
	FacilityDefinition.TYPE_HOSPITAL: "+",
	FacilityDefinition.TYPE_LODGING: "I",
	FacilityDefinition.TYPE_REPAIR_SHOP: "R",
	FacilityDefinition.TYPE_DELIVERY_DEPOT: "D",
	FacilityDefinition.TYPE_FUEL_STATION: "G",
}

var roads: Array[Dictionary] = []    # {center: Vector2, dir: Vector2, length, width, approach: bool}
var facilities: Array[Dictionary] = [] # {id, type, name_key, pos: Vector2, icon}
var bounds: Rect2 = Rect2(-250, -250, 500, 500)
var _destination: Dictionary = {}


func build(road_segments: Array, registry: FacilityRegistry, world_half_extent_m: float = 250.0) -> void:
	roads.clear()
	facilities.clear()
	bounds = Rect2(-world_half_extent_m, -world_half_extent_m, world_half_extent_m * 2.0, world_half_extent_m * 2.0)
	for seg in road_segments:
		var s: Dictionary = seg as Dictionary
		var c: Vector3 = s.get("center", Vector3.ZERO)
		var f: Vector3 = s.get("forward", Vector3(0, 0, 1))
		var dir := Vector2(f.x, f.z)
		if dir.length() < 0.001:
			continue
		roads.append({
			"center": Vector2(c.x, c.z), "dir": dir.normalized(),
			"length": float(s.get("length", 0.0)), "width": float(s.get("width", 6.0)),
			"approach": str(s.get("road_type", "")) == "approach",
		})
	if registry != null:
		for def in registry.get_all():
			var d: FacilityDefinition = def
			facilities.append({
				"id": d.facility_id, "type": d.facility_type, "name_key": d.display_name_key,
				"pos": Vector2(d.interaction_position.x, d.interaction_position.z),
				"icon": str(FACILITY_ICON.get(d.facility_type, "?")),
			})


func get_facility(facility_id: String) -> Dictionary:
	for f in facilities:
		if str(f["id"]) == facility_id:
			return f
	return {}


func find_facility_near(world_xz: Vector2, radius_m: float) -> Dictionary:
	var best: Dictionary = {}
	var best_d: float = radius_m
	for f in facilities:
		var d: float = (f["pos"] as Vector2).distance_to(world_xz)
		if d <= best_d:
			best_d = d
			best = f
	return best


# ---- 目的地 ----
func has_destination() -> bool:
	return not _destination.is_empty()


func get_destination() -> Dictionary:
	return _destination.duplicate()


func set_destination_facility(facility_id: String) -> bool:
	var f: Dictionary = get_facility(facility_id)
	if f.is_empty():
		return false
	_destination = {"kind": "facility", "id": facility_id, "pos": f["pos"], "name_key": f["name_key"]}
	destination_changed.emit()
	return true


func set_destination_point(world_xz: Vector2) -> bool:
	if not (is_finite(world_xz.x) and is_finite(world_xz.y)):
		return false
	var p := Vector2(clampf(world_xz.x, bounds.position.x, bounds.end.x), clampf(world_xz.y, bounds.position.y, bounds.end.y))
	_destination = {"kind": "point", "id": "", "pos": p, "name_key": "MAP_DEST_POINT"}
	destination_changed.emit()
	return true


func clear_destination() -> void:
	if _destination.is_empty():
		return
	_destination = {}
	destination_changed.emit()


## 目的地への案内: {found, distance_m, relative_angle_rad(右 = 正), compass_dir_key, name_key}
## forward_xz は現在向いている方向（水平）。8 方位は WorldLocatorService と同じキー
func get_guidance(from_xz: Vector2, forward_xz: Vector2) -> Dictionary:
	if _destination.is_empty():
		return {"found": false}
	var target: Vector2 = _destination["pos"]
	var to_t: Vector2 = target - from_xz
	var dist: float = to_t.length()
	var angle: float = 0.0
	if dist > 0.001 and forward_xz.length() > 0.001:
		var fwd: Vector2 = forward_xz.normalized()
		var right := Vector2(-fwd.y, fwd.x) # 前方 (x, z) の右手方向（上から見て時計回り）
		var dir: Vector2 = to_t / dist
		angle = atan2(dir.dot(right), dir.dot(fwd))
	var idx: int = posmod(int(round(angle / (PI / 4.0))), 8)
	return {
		"found": true, "distance_m": dist, "relative_angle_rad": angle,
		"compass_dir_key": WorldLocatorService.DIRECTION_KEYS[idx], "name_key": str(_destination["name_key"]),
		"kind": str(_destination["kind"]), "id": str(_destination.get("id", "")),
	}


func export_state() -> Dictionary:
	if _destination.is_empty():
		return {}
	var p: Vector2 = _destination["pos"]
	return {"kind": _destination["kind"], "id": _destination.get("id", ""), "x": p.x, "z": p.y}


## 壊れた目的地・存在しない施設は捨てる（目的地なしに戻る）
func restore_state(d: Dictionary) -> void:
	_destination = {}
	if not d.is_empty():
		var kind: String = str(d.get("kind", ""))
		if kind == "facility":
			set_destination_facility(str(d.get("id", "")))
		elif kind == "point":
			var x: Variant = d.get("x", null)
			var z: Variant = d.get("z", null)
			if (x is int or x is float) and (z is int or z is float):
				set_destination_point(Vector2(float(x), float(z)))
	destination_changed.emit()
