class_name HomeService
extends RefCounted
## HOME（生活拠点）の管理と位置取得（Phase 9-D）
## - HOME は `FacilityRegistry` 上の type == "home" の施設を参照する（座標を直接持たない）。
## - 将来の HOME 変更・住宅購入は `set_home()` で切り替える。今回は搬送・休息・購入・瞬間移動は行わない。
## - HOME が無い／不正な場合は、呼出側が渡したフォールバック（初期スポーン等）を返す。

const SOURCE_HOME := "home"
const SOURCE_FALLBACK := "fallback"

## 駐車枠の検査寸法（小型乗用車＋余裕）
const PARK_CHECK_HALF_EXTENTS := Vector3(1.0, 0.75, 2.3)
const PARK_MAX_GROUND_DROP_M := 1.0
const PARK_MAX_GROUND_RISE_M := 0.35
const PARK_MIN_UP_DOT := 0.94 # 約 20° 以下の勾配

signal home_changed(old_home_id: String, new_home_id: String)

var _registry: FacilityRegistry
var _home_id: String = ""
var _fallback_player_xform: Transform3D = Transform3D.IDENTITY
var _fallback_vehicle_xform: Transform3D = Transform3D.IDENTITY


func bind_registry(registry: FacilityRegistry) -> void:
	_registry = registry


func set_fallback_transforms(player_xform: Transform3D, vehicle_xform: Transform3D) -> void:
	_fallback_player_xform = player_xform
	_fallback_vehicle_xform = vehicle_xform


## HOME を設定する。存在しない・HOME 種別でない・不正な施設は拒否し、現在の HOME を維持する。
func set_home(facility_id: String) -> bool:
	if _registry == null or not _registry.has_facility(facility_id):
		return false
	var def: FacilityDefinition = _registry.get_by_id(facility_id)
	if def == null or def.facility_type != FacilityDefinition.TYPE_HOME or not def.is_valid(_registry.world_half_extent_m):
		return false
	var old: String = _home_id
	_home_id = facility_id
	if old != facility_id:
		home_changed.emit(old, facility_id)
	return true


func clear_home() -> void:
	var old: String = _home_id
	_home_id = ""
	if old != "":
		home_changed.emit(old, "")


func get_home_id() -> String:
	return _home_id


## 現在の HOME 定義（未設定・登録解除済み・不正なら null）
func get_home() -> FacilityDefinition:
	if _home_id == "" or _registry == null:
		return null
	var def: FacilityDefinition = _registry.get_by_id(_home_id)
	if def == null or not def.is_valid(_registry.world_half_extent_m):
		return null
	return def


func has_valid_home() -> bool:
	return get_home() != null


## {"transform": Transform3D, "source": "home"|"fallback", "home_id": String}
func get_player_spawn() -> Dictionary:
	var def: FacilityDefinition = get_home()
	if def == null:
		return {"transform": _fallback_player_xform, "source": SOURCE_FALLBACK, "home_id": ""}
	return {"transform": def.get_player_spawn_transform(), "source": SOURCE_HOME, "home_id": def.facility_id}


func get_vehicle_park() -> Dictionary:
	var def: FacilityDefinition = get_home()
	if def == null or not def.has_vehicle_parking:
		return {"transform": _fallback_vehicle_xform, "source": SOURCE_FALLBACK, "home_id": ""}
	return {"transform": def.get_vehicle_park_transform(), "source": SOURCE_HOME, "home_id": def.facility_id}


## 駐車位置が地面上にあり、勾配が緩く、障害物と重ならないかを検査する（物理クエリのみ・状態は変更しない）。
## exclude_rids: 検査から除外する剛体（所有車両自身など）
func validate_vehicle_park(space: PhysicsDirectSpaceState3D, exclude_rids: Array[RID] = []) -> Dictionary:
	var park: Dictionary = get_vehicle_park()
	var result: Dictionary = validate_park_transform(space, park["transform"], exclude_rids)
	result["source"] = park["source"]
	return result


## 任意の駐車姿勢（施設の駐車位置・将来の搬送先）を物理クエリだけで検査する。状態は変更しない
static func validate_park_transform(space: PhysicsDirectSpaceState3D, xform: Transform3D, exclude_rids: Array[RID] = []) -> Dictionary:
	var result: Dictionary = {
		"ok": false,
		"ground_found": false,
		"ground_y": 0.0,
		"slope_ok": false,
		"blocked": false,
		"blocker": "",
	}
	if space == null:
		result["reason"] = "no_space"
		return result
	var origin: Vector3 = xform.origin
	var ray := PhysicsRayQueryParameters3D.create(origin + Vector3.UP * 3.0, origin + Vector3.DOWN * PARK_MAX_GROUND_DROP_M)
	ray.collision_mask = 1
	ray.exclude = exclude_rids
	var hit: Dictionary = space.intersect_ray(ray)
	if hit.is_empty():
		result["reason"] = "no_ground"
		return result
	var hit_pos: Vector3 = hit["position"]
	var normal: Vector3 = hit["normal"]
	result["ground_found"] = true
	result["ground_y"] = hit_pos.y
	result["slope_ok"] = normal.dot(Vector3.UP) >= PARK_MIN_UP_DOT
	# 駐車位置より明らかに高い「地面」は駐車枠上の障害物（箱・車両の屋根など）とみなす
	if hit_pos.y - origin.y > PARK_MAX_GROUND_RISE_M:
		result["blocked"] = true
		var top_col: Object = hit.get("collider")
		result["blocker"] = (top_col as Node).name if top_col is Node else "unknown"
		result["reason"] = "blocked"
		return result
	# 地面より上の車体空間に剛体・建物が無いか
	var box := BoxShape3D.new()
	box.size = PARK_CHECK_HALF_EXTENTS * 2.0
	var shape_q := PhysicsShapeQueryParameters3D.new()
	shape_q.shape = box
	shape_q.transform = Transform3D(xform.basis, Vector3(origin.x, hit_pos.y + PARK_CHECK_HALF_EXTENTS.y + 0.12, origin.z))
	shape_q.collision_mask = 3
	shape_q.exclude = exclude_rids
	var overlaps: Array[Dictionary] = space.intersect_shape(shape_q, 4)
	if not overlaps.is_empty():
		result["blocked"] = true
		var col: Object = overlaps[0].get("collider")
		result["blocker"] = (col as Node).name if col is Node else "unknown"
	result["ok"] = bool(result["ground_found"]) and bool(result["slope_ok"]) and not bool(result["blocked"])
	if not bool(result["ok"]):
		result["reason"] = "blocked" if bool(result["blocked"]) else "steep"
	return result
