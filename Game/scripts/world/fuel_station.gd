class_name FuelStation
extends Node3D
## 開発用ガソリンスタンド・給油セッション管理モジュール（v0.0.5）
## 給油可能エリア・停車/Pレンジ/エンジン停止条件の検証、シミュレーション時間ベースの給油処理、
## および将来の経済（所持金支払い）・ゲーム内時間経過システム接続フックを提供する。

signal refuel_started(station_id: String, fuel_type_name: String, target_l: float, unit_price_yen: float)
signal refuel_progress_updated(added_l: float, target_l: float, current_cost_yen: float, elapsed_sec: float)
signal refuel_completed(station_id: String, fuel_type_name: String, added_l: float, total_cost_yen: float, elapsed_game_sec: float)
signal refuel_cancelled(station_id: String, fuel_type_name: String, added_l: float, total_cost_yen: float, elapsed_game_sec: float)

@export_group("Station Metadata & Provisional Economy")
## 店舗識別子（将来の複数店舗・価格差対応）
@export var station_id: String = "station_central_01"
## 店舗表示名
@export var station_name: String = "Kaze Central Gas Station"
## 燃料種別ごとの仮単価（円/L または 円/kWh）
@export var fuel_prices_per_l: Dictionary = {
	"Gasoline": 175.0,
	"Regular Gasoline": 175.0,
	"High-Octane Gasoline": 186.0,
	"Diesel": 155.0,
	"Electricity": 38.0,
}
## 仮給油速度（L/s、シミュレーション時間 delta ベース）
@export var refuel_rate_l_per_sec: float = 1.8
## 将来のゲーム内時間進行倍率接続用（実給油秒数 -> ゲーム内経過秒数）
@export var game_time_scale: float = 1.0

@export_group("Refuel Zone & Safety Thresholds")
## 給油エリアの半サイズ（Area3D 基準のローカル空間、m）
@export var zone_half_extents: Vector3 = Vector3(5.5, 2.0, 5.3)
## 給油許可の最大水平速度（m/s）
@export var max_stationary_speed_mps: float = 0.3

## 予定または現在の給油料金（円・仮表示、v0.0.5 では実支払いなし）
var estimated_cost_yen: float = 0.0
## 今回の給油経過時間（シミュレーション秒）
var elapsed_refuel_time_sec: float = 0.0

## 将来の経済・時間システム接続用オプションフック
## payment_validator(station_id: String, fuel_type_name: String, estimated_cost_yen: float) -> bool
var payment_validator: Callable = Callable()
## economy_settlement_hook(station_id: String, fuel_type_name: String, added_l: float, total_cost_yen: float, cancelled: bool) -> void
var economy_settlement_hook: Callable = Callable()
## time_advance_hook(station_id: String, elapsed_game_sec: float) -> void
var time_advance_hook: Callable = Callable()

var _refuel_zone: Area3D
var _overlapping_vehicles: Array[VehicleController] = []
var _is_refueling: bool = false
var _active_vehicle: VehicleController
var _target_add_l: float = 0.0
var _added_l: float = 0.0
var _active_unit_price_yen: float = 175.0
var _active_fuel_type_name: String = "Gasoline"
var _last_session_summary: Dictionary = {}


func _ready() -> void:
	# ポーズ中は給油処理を確実に停止させる
	process_mode = Node.PROCESS_MODE_PAUSABLE
	if _refuel_zone == null:
		var found_zone := get_node_or_null("RefuelZone") as Area3D
		if found_zone != null:
			set_refuel_zone(found_zone, zone_half_extents)


func set_refuel_zone(zone: Area3D, half_extents: Vector3 = Vector3(5.5, 2.0, 5.3)) -> void:
	if _refuel_zone != null:
		if _refuel_zone.body_entered.is_connected(_on_zone_body_entered):
			_refuel_zone.body_entered.disconnect(_on_zone_body_entered)
		if _refuel_zone.body_exited.is_connected(_on_zone_body_exited):
			_refuel_zone.body_exited.disconnect(_on_zone_body_exited)

	_refuel_zone = zone
	zone_half_extents = half_extents
	_overlapping_vehicles.clear()

	if _refuel_zone != null:
		_refuel_zone.monitoring = true
		if not _refuel_zone.body_entered.is_connected(_on_zone_body_entered):
			_refuel_zone.body_entered.connect(_on_zone_body_entered)
		if not _refuel_zone.body_exited.is_connected(_on_zone_body_exited):
			_refuel_zone.body_exited.connect(_on_zone_body_exited)


func get_refuel_zone() -> Area3D:
	return _refuel_zone


func get_refuel_lane_world_position(lane_index: int = 0) -> Vector3:
	var lane_x: float = -2.7 if lane_index == 0 else 2.7
	return to_global(Vector3(lane_x, 0.25, 0.0))


func _on_zone_body_entered(body: Node3D) -> void:
	var veh := body as VehicleController
	if veh != null and not _overlapping_vehicles.has(veh):
		_overlapping_vehicles.append(veh)


func _on_zone_body_exited(body: Node3D) -> void:
	var veh := body as VehicleController
	if veh != null:
		_overlapping_vehicles.erase(veh)


func get_unit_price_yen(fuel_type_name: String = "Gasoline") -> float:
	if fuel_prices_per_l.has(fuel_type_name):
		return float(fuel_prices_per_l[fuel_type_name])

	var lower_name: String = fuel_type_name.to_lower()
	for key in fuel_prices_per_l.keys():
		if str(key).to_lower() == lower_name:
			return float(fuel_prices_per_l[key])

	if lower_name.contains("diesel"):
		return float(fuel_prices_per_l.get("Diesel", 155.0))
	if lower_name.contains("electric") or lower_name.contains("bev") or lower_name.contains("ev"):
		return float(fuel_prices_per_l.get("Electricity", 38.0))
	return float(fuel_prices_per_l.get("Gasoline", 175.0))


func is_vehicle_in_zone(vehicle: VehicleController) -> bool:
	if vehicle == null or not is_instance_valid(vehicle):
		return false

	# テレポート直後でも物理ステップ遅延なく正確に判定できるよう、ゾーン基準のローカル座標で判定する
	if _refuel_zone != null and is_instance_valid(_refuel_zone):
		var local_in_zone: Vector3 = _refuel_zone.to_local(vehicle.global_position)
		return (
			absf(local_in_zone.x) <= zone_half_extents.x
			and absf(local_in_zone.z) <= zone_half_extents.z
			and local_in_zone.y >= -zone_half_extents.y - 0.5
			and local_in_zone.y <= zone_half_extents.y + 1.5
		)

	var local_pos: Vector3 = to_local(vehicle.global_position)
	return (
		absf(local_pos.x) <= zone_half_extents.x
		and absf(local_pos.z) <= zone_half_extents.z
		and local_pos.y >= -0.5
		and local_pos.y <= zone_half_extents.y * 2.0 + 0.5
	)


func check_refuel_conditions(vehicle: VehicleController) -> Dictionary:
	var result: Dictionary = {
		"can_refuel": false,
		"in_zone": false,
		"is_stationary": false,
		"is_park_range": false,
		"is_engine_off": false,
		"needs_fuel": false,
		"reason": "",
		"missing_l": 0.0,
		"unit_price_yen": get_unit_price_yen("Gasoline"),
		"fuel_type_name": "Gasoline",
	}

	if vehicle == null or not is_instance_valid(vehicle):
		result["reason"] = "No vehicle detected"
		return result

	var fuel_sys: FuelSystem = vehicle.get_fuel_system()
	if fuel_sys == null:
		result["reason"] = "Fuel system unavailable"
		return result

	var fuel_type_name: String = fuel_sys.get_fuel_type_name()
	var missing_l: float = fuel_sys.get_missing_fuel_l()
	var unit_price: float = get_unit_price_yen(fuel_type_name)

	var in_zone: bool = is_vehicle_in_zone(vehicle)
	var stationary: bool = vehicle.is_stationary() and vehicle.get_horizontal_speed_mps() < max_stationary_speed_mps
	var park_range: bool = vehicle.get_shift_position_name() == "P"
	var engine_off: bool = vehicle.get_engine_state_name() == "OFF"
	var needs_fuel: bool = missing_l > 0.01

	result["in_zone"] = in_zone
	result["is_stationary"] = stationary
	result["is_park_range"] = park_range
	result["is_engine_off"] = engine_off
	result["needs_fuel"] = needs_fuel
	result["missing_l"] = missing_l
	result["unit_price_yen"] = unit_price
	result["fuel_type_name"] = fuel_type_name

	if not in_zone:
		result["reason"] = "Drive into the gas station lane"
		return result
	if not stationary:
		result["reason"] = "Stop the vehicle completely"
		return result
	if not park_range:
		result["reason"] = "Shift to P range"
		return result
	if not engine_off:
		result["reason"] = "Turn OFF the engine (Press I)"
		return result
	if not needs_fuel:
		result["reason"] = "Fuel tank is already full"
		return result

	result["can_refuel"] = true
	result["reason"] = ""
	return result


func estimate_refuel(vehicle: VehicleController, requested_l: float) -> Dictionary:
	if vehicle == null or vehicle.get_fuel_system() == null:
		return {
			"actual_l": 0.0,
			"cost_yen": 0.0,
			"duration_sec": 0.0,
			"unit_price_yen": get_unit_price_yen("Gasoline"),
		}
	var fuel_sys: FuelSystem = vehicle.get_fuel_system()
	var missing_l: float = fuel_sys.get_missing_fuel_l()
	var actual_l: float = missing_l if requested_l < 0.0 else clampf(requested_l, 0.0, missing_l)
	var unit_price: float = get_unit_price_yen(fuel_sys.get_fuel_type_name())
	var cost_yen: float = actual_l * unit_price
	var duration_sec: float = actual_l / maxf(refuel_rate_l_per_sec, 0.01)
	return {
		"actual_l": actual_l,
		"cost_yen": cost_yen,
		"duration_sec": duration_sec,
		"unit_price_yen": unit_price,
	}


func start_refuel_amount(vehicle: VehicleController, liters: float) -> bool:
	if _is_refueling or liters <= 0.0:
		return false

	var check: Dictionary = check_refuel_conditions(vehicle)
	if not bool(check["can_refuel"]):
		return false

	var fuel_sys: FuelSystem = vehicle.get_fuel_system()
	var missing_l: float = fuel_sys.get_missing_fuel_l()
	var target_l: float = minf(liters, missing_l)
	if target_l <= 0.001:
		return false

	var fuel_type_name: String = fuel_sys.get_fuel_type_name()
	var unit_price: float = get_unit_price_yen(fuel_type_name)
	var planned_cost: float = target_l * unit_price

	# 将来の所持金チェックフック（未接続時は許可）
	if payment_validator.is_valid():
		var allowed: Variant = payment_validator.call(station_id, fuel_type_name, planned_cost)
		if allowed is bool and not allowed:
			return false

	_is_refueling = true
	_active_vehicle = vehicle
	_target_add_l = target_l
	_added_l = 0.0
	_active_fuel_type_name = fuel_type_name
	_active_unit_price_yen = unit_price
	estimated_cost_yen = planned_cost
	elapsed_refuel_time_sec = 0.0
	_last_session_summary = {}

	_active_vehicle.set_refueling_locked(true)
	refuel_started.emit(station_id, _active_fuel_type_name, _target_add_l, _active_unit_price_yen)
	return true


func start_refuel_full(vehicle: VehicleController) -> bool:
	if vehicle == null or vehicle.get_fuel_system() == null:
		return false
	var missing_l: float = vehicle.get_fuel_system().get_missing_fuel_l()
	return start_refuel_amount(vehicle, missing_l)


func cancel_refuel() -> void:
	if not _is_refueling:
		return
	_finish_session(true)


func is_refueling() -> bool:
	return _is_refueling


func get_refuel_progress() -> float:
	if _target_add_l <= 0.0001:
		return 0.0
	return clampf(_added_l / _target_add_l, 0.0, 1.0)


func get_refuel_state_summary() -> Dictionary:
	return {
		"station_id": station_id,
		"station_name": station_name,
		"is_refueling": _is_refueling,
		"fuel_type_name": _active_fuel_type_name,
		"unit_price_yen": _active_unit_price_yen,
		"target_add_l": _target_add_l,
		"added_l": _added_l,
		"progress": get_refuel_progress(),
		"current_cost_yen": _added_l * _active_unit_price_yen,
		"estimated_cost_yen": estimated_cost_yen,
		"estimated_total_cost_yen": _target_add_l * _active_unit_price_yen,
		"elapsed_sec": elapsed_refuel_time_sec,
		"elapsed_game_sec": elapsed_refuel_time_sec * game_time_scale,
		"refuel_rate_l_per_sec": refuel_rate_l_per_sec,
		"last_session": _last_session_summary.duplicate(),
	}


func _physics_process(delta: float) -> void:
	if not _is_refueling:
		return

	if _active_vehicle == null or not is_instance_valid(_active_vehicle):
		_finish_session(true)
		return

	# 給油中にエリア外へ移動・エンジン稼働・P解除が起きた場合は安全に中断
	if (
		not is_vehicle_in_zone(_active_vehicle)
		or _active_vehicle.get_engine_state_name() != "OFF"
		or _active_vehicle.get_shift_position_name() != "P"
	):
		_finish_session(true)
		return

	var fuel_sys: FuelSystem = _active_vehicle.get_fuel_system()
	if fuel_sys == null:
		_finish_session(true)
		return

	var remaining_target: float = maxf(_target_add_l - _added_l, 0.0)
	if remaining_target <= 0.0005 or fuel_sys.get_missing_fuel_l() <= 0.0005:
		_finish_session(false)
		return

	var step_request: float = minf(refuel_rate_l_per_sec * delta, remaining_target)
	var actually_added: float = fuel_sys.add_fuel_l(step_request)
	_added_l += actually_added
	elapsed_refuel_time_sec += delta

	var current_cost: float = _added_l * _active_unit_price_yen
	estimated_cost_yen = current_cost
	refuel_progress_updated.emit(_added_l, _target_add_l, current_cost, elapsed_refuel_time_sec)

	if (
		_added_l >= _target_add_l - 0.0005
		or fuel_sys.get_missing_fuel_l() <= 0.0005
		or actually_added <= 0.00001
	):
		_finish_session(false)


func _finish_session(cancelled: bool) -> void:
	var total_cost: float = _added_l * _active_unit_price_yen
	var elapsed_game_sec: float = elapsed_refuel_time_sec * game_time_scale
	var vehicle_ref: VehicleController = _active_vehicle

	_is_refueling = false
	_active_vehicle = null
	estimated_cost_yen = total_cost

	_last_session_summary = {
		"cancelled": cancelled,
		"station_id": station_id,
		"fuel_type_name": _active_fuel_type_name,
		"added_l": _added_l,
		"target_add_l": _target_add_l,
		"total_cost_yen": total_cost,
		"elapsed_sec": elapsed_refuel_time_sec,
		"elapsed_game_sec": elapsed_game_sec,
		"unit_price_yen": _active_unit_price_yen,
	}

	if vehicle_ref != null and is_instance_valid(vehicle_ref):
		vehicle_ref.set_refueling_locked(false)

	# 将来の経済・ゲーム内時間システムへの接続フック
	if economy_settlement_hook.is_valid():
		economy_settlement_hook.call(station_id, _active_fuel_type_name, _added_l, total_cost, cancelled)
	if time_advance_hook.is_valid():
		time_advance_hook.call(station_id, elapsed_game_sec)

	if cancelled:
		refuel_cancelled.emit(station_id, _active_fuel_type_name, _added_l, total_cost, elapsed_game_sec)
	else:
		refuel_completed.emit(station_id, _active_fuel_type_name, _added_l, total_cost, elapsed_game_sec)
