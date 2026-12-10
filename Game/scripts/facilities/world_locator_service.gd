class_name WorldLocatorService
extends RefCounted
## 共通位置取得基盤（Phase 9-D）
## - HUD（徒歩中の所有車両案内）と将来のミニマップ・全体マップが共通に使う POI 登録・照会。
## - ノード参照は weakref で保持し、破棄されたノードは自動的に「見つからない」扱いになる（例外を出さない）。
## - 車両の搬送・ロード・新旧物理切替後も、登録ノードの現在位置を毎回読むため表示がずれない。

enum PoiCategory {
	PLAYER,
	OWNED_VEHICLE,
	HOME,
	FUEL_STATION,
	EV_CHARGER,
	HOSPITAL,
	REPAIR_SHOP,
	STORE,
	INN,
	JOB_DESK,
	DELIVERY_TARGET,
}

const FACILITY_TYPE_TO_CATEGORY: Dictionary = {
	FacilityDefinition.TYPE_HOME: PoiCategory.HOME,
	FacilityDefinition.TYPE_HOSPITAL: PoiCategory.HOSPITAL,
	FacilityDefinition.TYPE_REPAIR_SHOP: PoiCategory.REPAIR_SHOP,
	FacilityDefinition.TYPE_CONVENIENCE_STORE: PoiCategory.STORE,
	FacilityDefinition.TYPE_LODGING: PoiCategory.INN,
	FacilityDefinition.TYPE_DELIVERY_DEPOT: PoiCategory.JOB_DESK,
	FacilityDefinition.TYPE_FUEL_STATION: PoiCategory.FUEL_STATION,
}

## 相対方位 8 区分（0 = 正面、時計回り）
const DIRECTION_KEYS: Array[String] = [
	"LOC_DIR_AHEAD",
	"LOC_DIR_AHEAD_RIGHT",
	"LOC_DIR_RIGHT",
	"LOC_DIR_BEHIND_RIGHT",
	"LOC_DIR_BEHIND",
	"LOC_DIR_BEHIND_LEFT",
	"LOC_DIR_LEFT",
	"LOC_DIR_AHEAD_LEFT",
]

var _pois: Dictionary = {}
var _order: Array[String] = []


func register_node_poi(poi_id: String, category: PoiCategory, label_key: String, node: Node3D, visible_on_map: bool = true) -> bool:
	if poi_id == "" or node == null:
		return false
	_store(poi_id, {
		"id": poi_id,
		"category": category,
		"label_key": label_key,
		"node_ref": weakref(node),
		"static_pos": Vector3.ZERO,
		"static_yaw": 0.0,
		"visible_on_map": visible_on_map,
	})
	return true


func register_static_poi(poi_id: String, category: PoiCategory, label_key: String, world_pos: Vector3, yaw_rad: float = 0.0, visible_on_map: bool = true) -> bool:
	if poi_id == "" or not (is_finite(world_pos.x) and is_finite(world_pos.y) and is_finite(world_pos.z)):
		return false
	_store(poi_id, {
		"id": poi_id,
		"category": category,
		"label_key": label_key,
		"node_ref": null,
		"static_pos": world_pos,
		"static_yaw": yaw_rad,
		"visible_on_map": visible_on_map,
	})
	return true


func register_facility(def: FacilityDefinition) -> bool:
	if def == null or not FACILITY_TYPE_TO_CATEGORY.has(def.facility_type):
		return false
	return register_static_poi(
		def.facility_id,
		FACILITY_TYPE_TO_CATEGORY[def.facility_type],
		def.display_name_key,
		def.interaction_position,
		deg_to_rad(def.yaw_deg)
	)


func unregister_poi(poi_id: String) -> bool:
	if not _pois.has(poi_id):
		return false
	_pois.erase(poi_id)
	_order.erase(poi_id)
	return true


func has_poi(poi_id: String) -> bool:
	return _resolve(poi_id).get("found", false)


## {"found", "id", "category", "label_key", "world_position", "yaw_rad", "visible_on_map"}
func get_poi(poi_id: String) -> Dictionary:
	return _resolve(poi_id)


func get_all_pois() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in _order:
		var info: Dictionary = _resolve(id)
		if bool(info.get("found", false)):
			out.append(info)
	return out


func get_pois_by_category(category: PoiCategory) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for info in get_all_pois():
		if int(info["category"]) == category:
			out.append(info)
	return out


## 主たる所有車両（将来の複数台所有では選択中の車両 ID を渡す）
func get_primary_owned_vehicle_id() -> String:
	var vehicles: Array[Dictionary] = get_pois_by_category(PoiCategory.OWNED_VEHICLE)
	return str(vehicles[0]["id"]) if not vehicles.is_empty() else ""


## from_forward は視点（カメラ）の前方。水平面へ投影して相対角を求める（右 = 正、左 = 負）。
func get_bearing_and_distance_to(from_pos: Vector3, from_forward: Vector3, poi_id: String) -> Dictionary:
	var info: Dictionary = _resolve(poi_id)
	if not bool(info.get("found", false)):
		return {"found": false, "distance_m": 0.0, "relative_angle_rad": 0.0, "direction_index": 0, "compass_dir_key": ""}
	var target: Vector3 = info["world_position"]
	var to_target := Vector3(target.x - from_pos.x, 0.0, target.z - from_pos.z)
	var dist: float = to_target.length()
	var fwd := Vector3(from_forward.x, 0.0, from_forward.z)
	var angle: float = 0.0
	if dist > 0.001 and fwd.length() > 0.001:
		fwd = fwd.normalized()
		var right: Vector3 = fwd.cross(Vector3.UP)
		var dir: Vector3 = to_target / dist
		angle = atan2(dir.dot(right), dir.dot(fwd))
	var idx: int = posmod(int(round(angle / (PI / 4.0))), 8)
	return {
		"found": true,
		"id": poi_id,
		"distance_m": dist,
		"world_pos": target,
		"relative_angle_rad": angle,
		"direction_index": idx,
		"compass_dir_key": DIRECTION_KEYS[idx],
	}


func _store(poi_id: String, entry: Dictionary) -> void:
	if not _pois.has(poi_id):
		_order.append(poi_id)
	_pois[poi_id] = entry


func _resolve(poi_id: String) -> Dictionary:
	if not _pois.has(poi_id):
		return {"found": false}
	var entry: Dictionary = _pois[poi_id]
	var pos: Vector3 = entry["static_pos"]
	var yaw: float = entry["static_yaw"]
	var ref: Variant = entry["node_ref"]
	if ref != null:
		var node := (ref as WeakRef).get_ref() as Node3D
		if node == null or not is_instance_valid(node) or not node.is_inside_tree():
			return {"found": false, "id": poi_id}
		pos = node.global_position
		yaw = node.global_rotation.y
	return {
		"found": true,
		"id": poi_id,
		"category": entry["category"],
		"label_key": entry["label_key"],
		"world_position": pos,
		"yaw_rad": yaw,
		"visible_on_map": entry["visible_on_map"],
	}
