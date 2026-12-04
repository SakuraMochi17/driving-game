class_name FuelStation
extends Node3D
## 開発用ガソリンスタンド・給油セッション管理モジュール（v0.0.6）
## 給油可能エリア・停車/Pレンジ/エンジン停止/残高条件の検証、シミュレーション時間ベースの給油処理、
## EconomySystem との決済整合（単一 tx_id・端数統一・二重決済/無料給油防止・所持金上限制限）、
## および時間重複加算防止（enable_external_time_advance = false 既定）を提供する。

const EconomySystemScript = preload("res://scripts/systems/economy_system.gd")
const GameClockScript = preload("res://scripts/systems/game_clock.gd")

signal refuel_started(station_id: String, fuel_type_name: String, target_l: float, unit_price_yen: float)
signal refuel_progress_updated(added_l: float, target_l: float, current_cost_yen: float, elapsed_sec: float)
signal refuel_completed(station_id: String, fuel_type_name: String, added_l: float, total_cost_yen: float, elapsed_game_sec: float)
signal refuel_cancelled(station_id: String, fuel_type_name: String, added_l: float, total_cost_yen: float, elapsed_game_sec: float)

@export_group("Station Metadata & Economy")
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
## 給油中の経過時間表示用倍率（GameClock の通常進行とは独立）
@export var game_time_scale: float = 1.0
## 外部時間加算フックの有効化（給油中も GameClock が通常進行するため既定 false で二重加算を防止）
@export var enable_external_time_advance: bool = false

@export_group("Refuel Zone & Safety Thresholds")
## 給油エリアの半サイズ（Area3D 基準のローカル空間、m）
@export var zone_half_extents: Vector3 = Vector3(5.5, 2.0, 5.3)
## 給油許可の最大水平速度（m/s）
@export var max_stationary_speed_mps: float = 0.3

## 予定または現在の給油料金（円・整数相当を float 互換保持）
var estimated_cost_yen: float = 0.0
## 今回の給油経過時間（シミュレーション秒）
var elapsed_refuel_time_sec: float = 0.0

## 将来の拡張・テスト接続用オプションフック
## payment_validator(station_id: String, fuel_type_name: String, estimated_cost_yen: float) -> bool
var payment_validator: Callable = Callable()
## economy_settlement_hook(station_id: String, fuel_type_name: String, added_l: float, total_cost_yen: float, cancelled: bool) -> void
var economy_settlement_hook: Callable = Callable()
## time_advance_hook(station_id: String, elapsed_game_sec: float) -> void（enable_external_time_advance == true 時のみ発火）
var time_advance_hook: Callable = Callable()

var _economy: EconomySystemScript = null
var _clock: GameClockScript = null
var _refuel_zone: Area3D
var _overlapping_vehicles: Array[VehicleController] = []
var _is_refueling: bool = false
var _is_settling: bool = false
var _active_vehicle: VehicleController
var _target_add_l: float = 0.0
var _added_l: float = 0.0
var _active_unit_price_yen: float = 175.0
var _active_fuel_type_name: String = "Gasoline"
var _active_tx_id: String = ""
var _active_tx_settled: bool = false
var _session_counter: int = 0
var _last_paid_yen: int = 0
var _last_added_l: float = 0.0
var _last_payment_ok: bool = true
var _last_payment_reason: String = ""
var _last_session_summary: Dictionary = {}


func _ready() -> void:
	# ポーズ中は給油処理を確実に停止させる
	process_mode = Node.PROCESS_MODE_PAUSABLE
	if _refuel_zone == null:
		var found_zone := get_node_or_null("RefuelZone") as Area3D
		if found_zone != null:
			set_refuel_zone(found_zone, zone_half_extents)


## 経済システム・ゲーム内時計の接続（v0.0.6）
func bind_economy(economy: EconomySystemScript, clock: GameClockScript = null) -> void:
	_economy = economy
	_clock = clock


func get_economy() -> EconomySystemScript:
	return _economy


func get_clock() -> GameClockScript:
	return _clock


## 統一端数処理（表示見積もり・進捗・最終決済で常に同一式を使用）
static func calculate_cost_yen(liters: float, unit_price_yen: float) -> int:
	if liters <= 0.0001 or unit_price_yen <= 0.0:
		return 0
	return maxi(1, int(roundi(liters * unit_price_yen)))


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


## タンク空き容量と所持金上限の小さい方を算出（決済額が所持金を超えないことも厳密保証）
func get_max_affordable_liters(vehicle: VehicleController) -> float:
	if vehicle == null or not is_instance_valid(vehicle):
		return 0.0
	var fuel_sys: FuelSystem = vehicle.get_fuel_system()
	if fuel_sys == null:
		return 0.0

	var missing_l: float = fuel_sys.get_missing_fuel_l()
	if missing_l <= 0.0001:
		return 0.0

	if _economy == null:
		return missing_l

	var unit_price: float = get_unit_price_yen(fuel_sys.get_fuel_type_name())
	if unit_price <= 0.0:
		return missing_l

	return _compute_max_affordable_for_balance(missing_l, _economy.get_balance_yen(), unit_price)


func _compute_max_affordable_for_balance(max_cap_l: float, balance_yen: int, unit_price: float) -> float:
	if max_cap_l <= 0.0001 or balance_yen <= 0 or unit_price <= 0.0:
		return 0.0

	var affordable_l: float = floorf((float(balance_yen) / unit_price) * 100.0 + 0.000001) / 100.0
	var max_l: float = minf(max_cap_l, affordable_l)
	while max_l > 0.0001 and calculate_cost_yen(max_l, unit_price) > balance_yen:
		max_l = maxf(floorf((max_l - 0.01) * 100.0 + 0.000001) / 100.0, 0.0)

	if max_l <= 0.0001 or calculate_cost_yen(max_l, unit_price) > balance_yen:
		return 0.0
	return max_l


func check_refuel_conditions(vehicle: VehicleController) -> Dictionary:
	var balance_yen: int = _economy.get_balance_yen() if _economy != null else -1
	var result: Dictionary = {
		"can_refuel": false,
		"in_zone": false,
		"is_stationary": false,
		"is_park_range": false,
		"is_engine_off": false,
		"needs_fuel": false,
		"can_afford_any": _economy == null,
		"economy_bound": _economy != null,
		"balance_yen": balance_yen,
		"max_affordable_l": 0.0,
		"reason": "",
		"reason_key": "",
		"missing_l": 0.0,
		"unit_price_yen": get_unit_price_yen("Gasoline"),
		"fuel_type_name": "Gasoline",
	}

	if vehicle == null or not is_instance_valid(vehicle):
		result["reason_key"] = "REFUEL_ERR_NO_VEHICLE"
		result["reason"] = "REFUEL_ERR_NO_VEHICLE"
		return result

	var fuel_sys: FuelSystem = vehicle.get_fuel_system()
	if fuel_sys == null:
		result["reason_key"] = "REFUEL_ERR_NO_FUEL_SYSTEM"
		result["reason"] = "REFUEL_ERR_NO_FUEL_SYSTEM"
		return result

	var fuel_type_name: String = fuel_sys.get_fuel_type_name()
	var missing_l: float = fuel_sys.get_missing_fuel_l()
	var unit_price: float = get_unit_price_yen(fuel_type_name)

	var in_zone: bool = is_vehicle_in_zone(vehicle)
	var stationary: bool = vehicle.is_stationary() and vehicle.get_horizontal_speed_mps() < max_stationary_speed_mps
	var park_range: bool = vehicle.get_shift_position_name() == "P"
	var engine_off: bool = vehicle.get_engine_state_name() == "OFF"
	var needs_fuel: bool = missing_l > 0.01

	var max_affordable_l: float = get_max_affordable_liters(vehicle)
	var can_afford_any: bool = true
	if _economy != null:
		var fund_limit_l: float = _compute_max_affordable_for_balance(999999.0, balance_yen, unit_price)
		can_afford_any = fund_limit_l >= 0.01 and (not needs_fuel or max_affordable_l >= 0.01)

	result["in_zone"] = in_zone
	result["is_stationary"] = stationary
	result["is_park_range"] = park_range
	result["is_engine_off"] = engine_off
	result["needs_fuel"] = needs_fuel
	result["can_afford_any"] = can_afford_any
	result["balance_yen"] = balance_yen
	result["max_affordable_l"] = max_affordable_l
	result["missing_l"] = missing_l
	result["unit_price_yen"] = unit_price
	result["fuel_type_name"] = fuel_type_name

	if not in_zone:
		result["reason_key"] = "REFUEL_ERR_OUT_OF_ZONE"
		result["reason"] = "REFUEL_ERR_OUT_OF_ZONE"
		return result
	if not stationary:
		result["reason_key"] = "REFUEL_ERR_NOT_STATIONARY"
		result["reason"] = "REFUEL_ERR_NOT_STATIONARY"
		return result
	if not park_range:
		result["reason_key"] = "REFUEL_ERR_NOT_PARK"
		result["reason"] = "REFUEL_ERR_NOT_PARK"
		return result
	if not engine_off:
		result["reason_key"] = "REFUEL_ERR_ENGINE_ON"
		result["reason"] = "REFUEL_ERR_ENGINE_ON"
		return result
	if not needs_fuel:
		result["reason_key"] = "REFUEL_ERR_TANK_FULL"
		result["reason"] = "REFUEL_ERR_TANK_FULL"
		return result
	if not can_afford_any:
		result["reason_key"] = "REFUEL_ERR_INSUFFICIENT_FUNDS"
		result["reason"] = "REFUEL_ERR_INSUFFICIENT_FUNDS"
		return result

	result["can_refuel"] = true
	result["reason_key"] = ""
	result["reason"] = ""
	return result


func estimate_refuel(vehicle: VehicleController, requested_l: float) -> Dictionary:
	var balance_yen: int = _economy.get_balance_yen() if _economy != null else -1
	if vehicle == null or not is_instance_valid(vehicle) or vehicle.get_fuel_system() == null:
		return {
			"requested_l": 0.0,
			"actual_l": 0.0,
			"max_affordable_l": 0.0,
			"cost_yen": 0,
			"balance_yen": balance_yen,
			"balance_after_yen": balance_yen,
			"capped_by_funds": false,
			"duration_sec": 0.0,
			"unit_price_yen": get_unit_price_yen("Gasoline"),
		}

	var fuel_sys: FuelSystem = vehicle.get_fuel_system()
	var missing_l: float = fuel_sys.get_missing_fuel_l()
	var desired_l: float = missing_l if requested_l < 0.0 else clampf(requested_l, 0.0, missing_l)
	var max_affordable_l: float = get_max_affordable_liters(vehicle)
	var actual_l: float = minf(desired_l, max_affordable_l) if _economy != null else desired_l
	var unit_price: float = get_unit_price_yen(fuel_sys.get_fuel_type_name())
	var cost_yen: int = calculate_cost_yen(actual_l, unit_price)
	var balance_after_yen: int = maxi(balance_yen - cost_yen, 0) if _economy != null else -1
	var capped_by_funds: bool = _economy != null and desired_l > max_affordable_l + 0.0001
	var duration_sec: float = actual_l / maxf(refuel_rate_l_per_sec, 0.01)

	return {
		"requested_l": desired_l,
		"actual_l": actual_l,
		"max_affordable_l": max_affordable_l,
		"cost_yen": cost_yen,
		"balance_yen": balance_yen,
		"balance_after_yen": balance_after_yen,
		"capped_by_funds": capped_by_funds,
		"duration_sec": duration_sec,
		"unit_price_yen": unit_price,
	}


func start_refuel_amount(vehicle: VehicleController, liters: float) -> bool:
	if _is_refueling or _is_settling or liters <= 0.0:
		return false

	var check: Dictionary = check_refuel_conditions(vehicle)
	if not bool(check["can_refuel"]):
		return false

	var fuel_sys: FuelSystem = vehicle.get_fuel_system()
	var max_affordable_l: float = get_max_affordable_liters(vehicle)
	var target_l: float = minf(liters, max_affordable_l)
	if target_l <= 0.001:
		return false

	var fuel_type_name: String = fuel_sys.get_fuel_type_name()
	var unit_price: float = get_unit_price_yen(fuel_type_name)
	var planned_cost_yen: int = calculate_cost_yen(target_l, unit_price)

	# 経済システム接続時は決済額が所持金を超えないことを事前保証
	if _economy != null and not _economy.can_afford(planned_cost_yen):
		target_l = _compute_max_affordable_for_balance(target_l, _economy.get_balance_yen(), unit_price)
		if target_l <= 0.001:
			return false
		planned_cost_yen = calculate_cost_yen(target_l, unit_price)
		if not _economy.can_afford(planned_cost_yen):
			return false

	# オプションの外部支払いバリデータ（未接続時は許可）
	if payment_validator.is_valid():
		var allowed: Variant = payment_validator.call(station_id, fuel_type_name, float(planned_cost_yen))
		if allowed is bool and not allowed:
			return false

	_session_counter += 1
	_active_tx_id = "refuel_%s_%d_%d" % [station_id, Time.get_ticks_usec(), _session_counter]
	_active_tx_settled = false

	_is_refueling = true
	_active_vehicle = vehicle
	_target_add_l = target_l
	_added_l = 0.0
	_active_fuel_type_name = fuel_type_name
	_active_unit_price_yen = unit_price
	estimated_cost_yen = float(planned_cost_yen)
	elapsed_refuel_time_sec = 0.0
	_last_session_summary = {}

	_active_vehicle.set_refueling_locked(true)
	refuel_started.emit(station_id, _active_fuel_type_name, _target_add_l, _active_unit_price_yen)
	return true


func start_refuel_full(vehicle: VehicleController) -> bool:
	if vehicle == null or not is_instance_valid(vehicle) or vehicle.get_fuel_system() == null:
		return false
	var max_l: float = get_max_affordable_liters(vehicle)
	if max_l <= 0.001:
		return false
	return start_refuel_amount(vehicle, max_l)


func cancel_refuel() -> void:
	if not _is_refueling:
		return
	_finish_session(true)


func is_refueling() -> bool:
	return _is_refueling


func is_settling() -> bool:
	return _is_settling


func get_active_tx_id() -> String:
	return _active_tx_id


func get_last_paid_yen() -> int:
	return _last_paid_yen


func get_last_added_l() -> float:
	return _last_added_l


func get_refuel_progress() -> float:
	if _target_add_l <= 0.0001:
		return 0.0
	return clampf(_added_l / _target_add_l, 0.0, 1.0)


func get_refuel_state_summary(vehicle: VehicleController = null) -> Dictionary:
	var target_vehicle: VehicleController = _active_vehicle if _is_refueling else vehicle
	var balance_yen: int = _economy.get_balance_yen() if _economy != null else -1
	var unit_price: float = _active_unit_price_yen
	if not _is_refueling and target_vehicle != null and is_instance_valid(target_vehicle) and target_vehicle.get_fuel_system() != null:
		unit_price = get_unit_price_yen(target_vehicle.get_fuel_system().get_fuel_type_name())

	var max_affordable_l: float = 0.0
	if target_vehicle != null and is_instance_valid(target_vehicle):
		max_affordable_l = get_max_affordable_liters(target_vehicle)
	elif _economy != null:
		max_affordable_l = _compute_max_affordable_for_balance(999999.0, balance_yen, unit_price)

	var current_cost_yen: int = calculate_cost_yen(_added_l, _active_unit_price_yen)
	var estimated_total_cost_yen: int = calculate_cost_yen(_target_add_l, _active_unit_price_yen)
	var est_cost_yen: int = estimated_total_cost_yen if _is_refueling else calculate_cost_yen(max_affordable_l, unit_price)
	var estimated_balance_after_yen: int = maxi(balance_yen - est_cost_yen, 0) if _economy != null else -1

	return {
		"station_id": station_id,
		"station_name": station_name,
		"is_refueling": _is_refueling,
		"is_settling": _is_settling,
		"economy_bound": _economy != null,
		"active_tx_id": _active_tx_id,
		"fuel_type_name": _active_fuel_type_name,
		"unit_price_yen": unit_price,
		"target_add_l": _target_add_l,
		"added_l": _added_l,
		"progress": get_refuel_progress(),
		"current_cost_yen": current_cost_yen,
		"estimated_cost_yen": est_cost_yen,
		"estimated_total_cost_yen": estimated_total_cost_yen,
		"balance_yen": balance_yen,
		"max_affordable_l": max_affordable_l,
		"estimated_balance_after_yen": estimated_balance_after_yen,
		"last_paid_yen": _last_paid_yen,
		"last_added_l": _last_added_l,
		"last_payment_ok": _last_payment_ok,
		"last_payment_reason": _last_payment_reason,
		"elapsed_sec": elapsed_refuel_time_sec,
		"elapsed_game_sec": elapsed_refuel_time_sec * game_time_scale,
		"refuel_rate_l_per_sec": refuel_rate_l_per_sec,
		"last_session": _last_session_summary.duplicate(true),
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

	# 給油中に外部操作で残高が減った場合でも負残高・未払いを絶対防止
	if _economy != null:
		var live_balance: int = _economy.get_balance_yen()
		if calculate_cost_yen(_added_l + step_request, _active_unit_price_yen) > live_balance:
			var max_total_affordable: float = _compute_max_affordable_for_balance(_target_add_l, live_balance, _active_unit_price_yen)
			step_request = maxf(max_total_affordable - _added_l, 0.0)
			if step_request <= 0.0001:
				_finish_session(false)
				return

	var actually_added: float = fuel_sys.add_fuel_l(step_request)
	_added_l += actually_added
	elapsed_refuel_time_sec += delta

	var current_cost_yen: int = calculate_cost_yen(_added_l, _active_unit_price_yen)
	estimated_cost_yen = float(current_cost_yen)
	refuel_progress_updated.emit(_added_l, _target_add_l, float(current_cost_yen), elapsed_refuel_time_sec)

	if (
		_added_l >= _target_add_l - 0.0005
		or fuel_sys.get_missing_fuel_l() <= 0.0005
		or actually_added <= 0.00001
	):
		_finish_session(false)


func _finish_session(cancelled: bool) -> void:
	if not _is_refueling or _is_settling:
		return

	_is_settling = true

	var final_added_l: float = _added_l
	var final_cost_yen: int = calculate_cost_yen(final_added_l, _active_unit_price_yen)
	var elapsed_game_sec: float = elapsed_refuel_time_sec * game_time_scale
	var vehicle_ref: VehicleController = _active_vehicle
	var tx_id: String = _active_tx_id

	_is_refueling = false
	_active_vehicle = null
	estimated_cost_yen = float(final_cost_yen)

	var paid_yen: int = 0
	var payment_ok: bool = true
	var payment_reason: String = ""
	var tx_record: Dictionary = {}

	# 実給油量に対する決済を 1 セッション 1 回だけ実行（二重決済・無料給油防止）
	if _economy != null and not _active_tx_settled:
		_active_tx_settled = true
		if final_cost_yen > 0:
			var note: String = "%.2f L @ ¥%d/L%s" % [
				final_added_l,
				int(roundi(_active_unit_price_yen)),
				" (cancelled)" if cancelled else "",
			]
			var settlement: Dictionary = _economy.record_expense(
				final_cost_yen,
				"refuel",
				station_id,
				note,
				tx_id,
				_get_current_game_datetime()
			)
			payment_ok = bool(settlement.get("ok", false))
			payment_reason = str(settlement.get("reason", ""))
			var raw_tx: Variant = settlement.get("transaction", {})
			if raw_tx is Dictionary:
				tx_record = (raw_tx as Dictionary).duplicate(true)

			if payment_ok:
				paid_yen = final_cost_yen
			else:
				# 万が一決済失敗時は無料給油を防ぐため、今回のセッションで追加した燃料を安全にロールバック
				if vehicle_ref != null and is_instance_valid(vehicle_ref) and vehicle_ref.get_fuel_system() != null and final_added_l > 0.0:
					var fs: FuelSystem = vehicle_ref.get_fuel_system()
					fs.set_fuel_l(maxf(fs.get_fuel_l() - final_added_l, 0.0))
					final_added_l = 0.0
					final_cost_yen = 0
					_added_l = 0.0
					estimated_cost_yen = 0.0
		else:
			paid_yen = 0
			payment_ok = true
	elif _economy == null:
		paid_yen = final_cost_yen
		payment_ok = true

	_last_paid_yen = paid_yen
	_last_added_l = final_added_l
	_last_payment_ok = payment_ok
	_last_payment_reason = payment_reason
	_active_tx_id = ""

	_last_session_summary = {
		"cancelled": cancelled,
		"station_id": station_id,
		"tx_id": tx_id,
		"fuel_type_name": _active_fuel_type_name,
		"added_l": final_added_l,
		"target_add_l": _target_add_l,
		"total_cost_yen": final_cost_yen,
		"paid_yen": paid_yen,
		"payment_ok": payment_ok,
		"payment_reason": payment_reason,
		"transaction": tx_record,
		"elapsed_sec": elapsed_refuel_time_sec,
		"elapsed_game_sec": elapsed_game_sec,
		"unit_price_yen": _active_unit_price_yen,
	}

	if vehicle_ref != null and is_instance_valid(vehicle_ref):
		vehicle_ref.set_refueling_locked(false)

	# シグナル配下のオートセーブ等で非決済中と判定できるよう、シグナル発火前に決済完了とする
	_is_settling = false

	# 拡張フック（time_advance_hook は GameClock 二重進行防止のため enable_external_time_advance == true 時のみ実行）
	if economy_settlement_hook.is_valid():
		economy_settlement_hook.call(station_id, _active_fuel_type_name, final_added_l, float(final_cost_yen), cancelled)
	if enable_external_time_advance and time_advance_hook.is_valid():
		time_advance_hook.call(station_id, elapsed_game_sec)

	if cancelled:
		refuel_cancelled.emit(station_id, _active_fuel_type_name, final_added_l, float(final_cost_yen), elapsed_game_sec)
	else:
		refuel_completed.emit(station_id, _active_fuel_type_name, final_added_l, float(final_cost_yen), elapsed_game_sec)


func _get_current_game_datetime() -> Dictionary:
	if _clock == null or not is_instance_valid(_clock):
		return {}
	return {
		"year": _clock.get_year(),
		"month": _clock.get_month(),
		"day": _clock.get_day(),
		"hour": _clock.get_hour(),
		"minute": _clock.get_minute(),
		"second": _clock.get_second(),
	}
