class_name FacilityDefinition
extends Resource
## 施設 1 件分のデータ（Phase 9-D）
## - 施設名・座標を各システムへハードコードしないため、施設はすべて本 Resource（`FacilityCatalog` 経由）で定義する。
## - 座標はワールド座標（将来のチャンク分割時はチャンク原点からの相対へ置換できるよう、取得は必ずメソッド経由で行う）。

const TYPE_HOME := "home"
const TYPE_HOSPITAL := "hospital"
const TYPE_REPAIR_SHOP := "repair_shop"
const TYPE_CONVENIENCE_STORE := "convenience_store"
const TYPE_LODGING := "lodging"
const TYPE_DELIVERY_DEPOT := "delivery_depot"
const TYPE_FUEL_STATION := "fuel_station"

const KNOWN_TYPES: Array[String] = [
	TYPE_HOME,
	TYPE_HOSPITAL,
	TYPE_REPAIR_SHOP,
	TYPE_CONVENIENCE_STORE,
	TYPE_LODGING,
	TYPE_DELIVERY_DEPOT,
	TYPE_FUEL_STATION,
]

## サービス提供状態（今回はすべて案内表示のみ。金銭・時間は消費しない）
const SERVICE_NOT_IMPLEMENTED := "not_implemented"
const SERVICE_VEHICLE_ONLY := "vehicle_only"
const SERVICE_INFO_ONLY := "info_only"

## 座標妥当性の上限（500 m × 500 m テストワールドの外周 ±250 m）。将来の広域マップでは呼出側から上書きする
const DEFAULT_WORLD_HALF_EXTENT_M := 250.0

@export var facility_id: String = ""
@export var facility_type: String = ""
@export var display_name_key: String = ""
@export var enabled: bool = true
@export var service_status: String = SERVICE_NOT_IMPLEMENTED
## 営業時間（ゲーム内時刻、時）。open_hour == close_hour は 24 時間営業
@export_range(0, 24) var open_hour: int = 0
@export_range(0, 24) var close_hour: int = 24

@export_group("Placement")
## 建物基準位置（地面上の建物中心）と向き
@export var world_position: Vector3 = Vector3.ZERO
@export var yaw_deg: float = 0.0
## 建物の大きさ（x, 高さ, z）。ZERO の場合は建物を生成しない（既存建物の利用など）
@export var building_size: Vector3 = Vector3.ZERO
## 入口前のインタラクション位置（地面高さ）
@export var interaction_position: Vector3 = Vector3.ZERO
@export var interaction_radius_m: float = 3.0
## プレイヤー出現位置・向き（HOME 復帰や将来の搬送先）
@export var player_spawn_position: Vector3 = Vector3.ZERO
@export var player_spawn_yaw_deg: float = 0.0
## 車両駐車位置・向き（将来の HOME / 整備工場への車両搬送先）
@export var vehicle_park_position: Vector3 = Vector3.ZERO
@export var vehicle_park_yaw_deg: float = 0.0
@export var has_vehicle_parking: bool = true

@export_group("Geometry")
@export var build_sign: bool = true
@export var build_parking_marking: bool = true
@export var building_color: Color = Color(0.78, 0.76, 0.72)


func get_type_key() -> String:
	return "FACILITY_TYPE_" + facility_type.to_upper()


func get_service_status_key() -> String:
	return "FACILITY_SERVICE_" + service_status.to_upper()


func has_building() -> bool:
	return building_size.x > 0.01 and building_size.y > 0.01 and building_size.z > 0.01


func is_open_at_hour(hour: int) -> bool:
	if open_hour == close_hour or (open_hour == 0 and close_hour == 24):
		return true
	var h: int = posmod(hour, 24)
	if open_hour < close_hour:
		return h >= open_hour and h < close_hour
	return h >= open_hour or h < close_hour


func get_player_spawn_transform() -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(player_spawn_yaw_deg)), player_spawn_position)


func get_vehicle_park_transform() -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(vehicle_park_yaw_deg)), vehicle_park_position)


## 必須項目と座標の妥当性を検査し、問題点を返す（空配列なら有効）
func validate(world_half_extent_m: float = DEFAULT_WORLD_HALF_EXTENT_M) -> Array[String]:
	var problems: Array[String] = []
	if facility_id.strip_edges() == "":
		problems.append("empty_id")
	if not KNOWN_TYPES.has(facility_type):
		problems.append("unknown_type")
	if display_name_key.strip_edges() == "":
		problems.append("empty_name_key")
	if not (interaction_radius_m > 0.0 and interaction_radius_m <= 10.0):
		problems.append("bad_interaction_radius")
	var points: Dictionary = {
		"world_position": world_position,
		"interaction_position": interaction_position,
		"player_spawn_position": player_spawn_position,
	}
	if has_vehicle_parking:
		points["vehicle_park_position"] = vehicle_park_position
	for key in points.keys():
		var p: Vector3 = points[key]
		if not (is_finite(p.x) and is_finite(p.y) and is_finite(p.z)):
			problems.append("non_finite_" + str(key))
		elif absf(p.x) > world_half_extent_m or absf(p.z) > world_half_extent_m or absf(p.y) > 100.0:
			problems.append("out_of_bounds_" + str(key))
	for angle in [yaw_deg, player_spawn_yaw_deg, vehicle_park_yaw_deg]:
		if not is_finite(float(angle)):
			problems.append("non_finite_yaw")
			break
	return problems


func is_valid(world_half_extent_m: float = DEFAULT_WORLD_HALF_EXTENT_M) -> bool:
	return validate(world_half_extent_m).is_empty()
