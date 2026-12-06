class_name FuelSystem
extends RefCounted
## 燃料消費＆燃費計測システム（v0.0.5: ガソリン車実装、将来のディーゼル/HEV/PHEV/BEV拡張対応）
## - シミュレーション時間 delta ベースで燃料消費を計算（FPS 非依存、ポーズ中は非消費）
## - アイドリング・通常走行・急加速・P/N空ぶかし・エンジンブレーキ燃料カットに対応
## - ゼロ除算防止・平滑化済みの瞬間燃費 / 平均燃費 / 推定航続距離を提供

signal fuel_emptied
signal low_fuel_entered

enum FuelType {
	GASOLINE,
	DIESEL,
	HYBRID_GASOLINE,
	ELECTRIC,
}

## 瞬間燃費の最大表示上限 (km/L)（ゼロ除算や燃料カット時の異常値防止）
const MAX_ECONOMY_KM_PER_L: float = 99.9
## 瞬間燃費 EMA 時定数 (s)
const INSTANT_ECON_SMOOTH_TAU_SEC: float = 0.35
## 推定航続距離用 燃費平滑化時定数 (s)（急加速・燃料カットでの急変動を防止）
const RANGE_ECON_SMOOTH_TAU_SEC: float = 18.0
## 推定航続距離自体の平滑化時定数 (s)
const RANGE_DISPLAY_SMOOTH_TAU_SEC: float = 1.8
## 新旧車両の正味出力に対する負荷係数。E2 の定常測定と算定根拠は Docs/PHASE8_E2.md。
enum LoadModel { LEGACY, SHAFT_OUTPUT }
const LEGACY_L_PER_KWH := 0.235
const SHAFT_OUTPUT_L_PER_KWH := 0.320
var _load_model: LoadModel = LoadModel.LEGACY
## 基準燃費リファレンス値 (km/L)（Kaze Compact 1.3 の 18.5 km/L を 1.0 基準とする）
const REFERENCE_ECONOMY_KM_PER_L: float = 18.5
## 燃料カットを許可する最低車速 (km/h)（極低速クリープ時の誤発動を防止）
const FUEL_CUT_MIN_SPEED_KMH: float = 8.0

var specs: VehicleSpecs
var _fuel_type: FuelType = FuelType.GASOLINE
var _tank_capacity_l: float = 40.0
var _fuel_l: float = 40.0
var _base_economy_km_per_l: float = 18.5
var _idle_consumption_base_l_per_h: float = 0.70
var _fuel_cut_min_rpm: float = 1400.0
var _low_fuel_ratio: float = 0.15
var _low_fuel_l: float = 6.0

## 消費集計（_total_consumed_l は実タンク減少量、_natural_consumed_l は倍率1x基準の燃費計算用）
var _total_consumed_l: float = 0.0
var _natural_consumed_l: float = 0.0
var _tracked_distance_km: float = 0.0

## ライブ状態・燃費計算値
var _current_consumption_l_per_h: float = 0.0
var _instant_economy_km_per_l: float = 0.0
var _smoothed_range_economy_km_per_l: float = 18.5
var _estimated_range_km: float = 740.0
var _is_fuel_cut_active: bool = false
var _was_empty: bool = false
var _was_low_fuel: bool = false
var _prev_throttle: float = 0.0

## 開発用テスト倍率（通常プレイでは 1.0 固定）
var _consumption_multiplier: float = 1.0


func configure(vehicle_specs: VehicleSpecs, load_model: LoadModel = LoadModel.LEGACY) -> void:
	_load_model = load_model
	specs = vehicle_specs
	if specs == null:
		return

	_fuel_type = _resolve_fuel_type(specs.powertrain_type)
	_tank_capacity_l = maxf(specs.fuel_tank_capacity_l, 0.1)
	_base_economy_km_per_l = maxf(specs.base_fuel_economy_km_per_l, 1.0)
	_idle_consumption_base_l_per_h = maxf(specs.idle_fuel_consumption_l_per_h, 0.1)
	_fuel_cut_min_rpm = maxf(specs.fuel_cut_min_rpm, specs.idle_rpm + 200.0)
	_low_fuel_ratio = clampf(specs.low_fuel_warning_ratio, 0.01, 0.5)
	_low_fuel_l = clampf(specs.low_fuel_warning_l, 0.1, _tank_capacity_l)

	_fuel_l = _tank_capacity_l
	_total_consumed_l = 0.0
	_natural_consumed_l = 0.0
	_tracked_distance_km = 0.0
	_current_consumption_l_per_h = 0.0
	_instant_economy_km_per_l = 0.0
	_smoothed_range_economy_km_per_l = _base_economy_km_per_l
	_estimated_range_km = _fuel_l * _smoothed_range_economy_km_per_l
	_is_fuel_cut_active = false
	_was_empty = false
	_was_low_fuel = is_low_fuel()
	_prev_throttle = 0.0
	_consumption_multiplier = 1.0


func _resolve_fuel_type(powertrain_type: VehicleSpecs.PowertrainType) -> FuelType:
	match powertrain_type:
		VehicleSpecs.PowertrainType.GASOLINE:
			return FuelType.GASOLINE
		VehicleSpecs.PowertrainType.DIESEL:
			return FuelType.DIESEL
		VehicleSpecs.PowertrainType.HEV, VehicleSpecs.PowertrainType.SERIES_HEV, VehicleSpecs.PowertrainType.PHEV:
			return FuelType.HYBRID_GASOLINE
		VehicleSpecs.PowertrainType.BEV:
			return FuelType.ELECTRIC
	return FuelType.GASOLINE


func step(
	delta: float,
	ignition_state: PowertrainBase.IgnitionState,
	rpm: float,
	throttle: float,
	engine_load: float,
	output_torque_nm: float,
	drive_engaged: bool,
	speed_kmh: float,
	is_stationary: bool,
	step_distance_m: float
) -> float:
	if delta <= 0.0 or specs == null:
		return 0.0

	var clamped_throttle: float = clampf(throttle, 0.0, 1.0)
	var throttle_rate: float = maxf((clamped_throttle - _prev_throttle) / delta, 0.0)
	_prev_throttle = clamped_throttle

	# 走行距離の積算（停車判定でフィルタ済みの step_distance_m を使用）
	if not is_stationary and step_distance_m > 0.0:
		_tracked_distance_km += step_distance_m / 1000.0

	# エンジン停止中または残量 0 のときは消費 0
	if ignition_state == PowertrainBase.IgnitionState.OFF or is_empty():
		_current_consumption_l_per_h = 0.0
		_is_fuel_cut_active = false
		_instant_economy_km_per_l = 0.0
		if is_empty():
			_estimated_range_km = 0.0
		return 0.0

	# エンジンブレーキ中の燃料カット判定（稼働中・ギア接続・アクセルオフ・一定回転数以上・走行中）
	var can_fuel_cut: bool = (
		ignition_state == PowertrainBase.IgnitionState.RUNNING
		and drive_engaged
		and clamped_throttle <= 0.01
		and rpm >= _fuel_cut_min_rpm
		and not is_stationary
		and speed_kmh >= FUEL_CUT_MIN_SPEED_KMH
	)

	var natural_l_per_h: float = 0.0
	if can_fuel_cut:
		_is_fuel_cut_active = true
		natural_l_per_h = 0.0
	else:
		_is_fuel_cut_active = false
		natural_l_per_h = _compute_natural_consumption_l_per_h(
			ignition_state,
			rpm,
			clamped_throttle,
			engine_load,
			output_torque_nm,
			drive_engaged,
			is_stationary,
			throttle_rate
		)

	_current_consumption_l_per_h = natural_l_per_h

	# 消費量の計算（FPS 非依存の delta ベース）
	var natural_step_l: float = (natural_l_per_h / 3600.0) * delta
	var scaled_step_l: float = natural_step_l * _consumption_multiplier
	var actual_consumed_l: float = minf(scaled_step_l, _fuel_l)
	_fuel_l = maxf(_fuel_l - actual_consumed_l, 0.0)
	if _fuel_l <= 0.00001:
		_fuel_l = 0.0

	_total_consumed_l += actual_consumed_l
	if _consumption_multiplier > 0.0:
		_natural_consumed_l += minf(natural_step_l, actual_consumed_l / _consumption_multiplier)
	else:
		_natural_consumed_l += natural_step_l

	# 瞬間燃費・航続距離の更新
	_update_economy_metrics(delta, speed_kmh, is_stationary, natural_l_per_h)

	# 状態遷移シグナル
	var now_low: bool = is_low_fuel()
	if now_low and not _was_low_fuel:
		low_fuel_entered.emit()
	_was_low_fuel = now_low

	var now_empty: bool = is_empty()
	if now_empty and not _was_empty:
		_estimated_range_km = 0.0
		_is_fuel_cut_active = false
		_current_consumption_l_per_h = 0.0
		fuel_emptied.emit()
	_was_empty = now_empty

	return actual_consumed_l


func _compute_natural_consumption_l_per_h(
	ignition_state: PowertrainBase.IgnitionState,
	rpm: float,
	throttle: float,
	engine_load: float,
	output_torque_nm: float,
	drive_engaged: bool,
	is_stationary: bool,
	throttle_rate: float
) -> float:
	if ignition_state == PowertrainBase.IgnitionState.STARTING:
		# クランキング時の始動噴射
		return _idle_consumption_base_l_per_h * 1.25

	# 将来の動力種別拡張向け（現状は GASOLINE 基準）
	var economy_scale: float = REFERENCE_ECONOMY_KM_PER_L / maxf(_base_economy_km_per_l, 1.0)
	var idle_rpm: float = specs.idle_rpm
	var rpm_span: float = maxf(specs.redline_rpm - idle_rpm, 1000.0)
	var rpm_norm: float = clampf(maxf(rpm - idle_rpm, 0.0) / rpm_span, 0.0, 1.15)

	# 1. 基本フリクション・ポンピング損失（アイドル時は _idle_consumption_base_l_per_h に一致）
	var friction_l_per_h: float = _idle_consumption_base_l_per_h * (1.0 + 2.4 * rpm_norm + 1.6 * rpm_norm * rpm_norm)

	# 2. 負荷・出力に応じた燃焼消費
	var load_l_per_h: float = 0.0
	if drive_engaged:
		var omega: float = maxf(rpm * TAU / 60.0, 0.0)
		var output_power_kw: float = maxf(output_torque_nm, 0.0) * omega / 1000.0
		# 高負荷域（スロットル 75% 超）のリッチ補正（WOT 増量）
		var wot_enrichment: float = 1.0 + 0.22 * clampf((throttle - 0.75) / 0.25, 0.0, 1.0)
		# 急加速（アクセル急踏み込み）時の過渡増量補正
		var transient_enrichment: float = 1.0 + 0.12 * clampf(throttle_rate / 4.0, 0.0, 1.0)
		var coefficient := LEGACY_L_PER_KWH if _load_model == LoadModel.LEGACY else SHAFT_OUTPUT_L_PER_KWH
		load_l_per_h = output_power_kw * coefficient * wot_enrichment * transient_enrichment * economy_scale
		# D/R レンジでアクセルオフ・低速かつ実エンジントルク未反映時のトルコン負荷フォールバック（二重計上防止）
		var needs_creep_fallback := is_stationary and output_torque_nm == 0.0
		if throttle <= 0.01 and (_load_model == LoadModel.LEGACY or needs_creep_fallback):
			load_l_per_h += 0.28 * economy_scale
	else:
		# P / N レンジでの空ぶかし消費（出力トルクは 0 だが回転数とスロットルに応じて消費）
		if throttle > 0.01:
			var clamped_load: float = clampf(engine_load, 0.0, 1.0)
			load_l_per_h = (1.6 + 4.4 * rpm_norm) * (0.35 * clamped_load + 0.65 * throttle) * economy_scale

	return maxf(friction_l_per_h + load_l_per_h, 0.0)


func _update_economy_metrics(delta: float, speed_kmh: float, is_stationary: bool, natural_l_per_h: float) -> void:
	# 1. 瞬間燃費の更新（停車中・極低速は 0.0 を返し、HUD では L/h を表示する）
	if is_stationary or speed_kmh < 1.0:
		_instant_economy_km_per_l = 0.0
	elif _is_fuel_cut_active or natural_l_per_h <= 0.0001:
		_instant_economy_km_per_l = MAX_ECONOMY_KM_PER_L
	else:
		var raw_instant: float = clampf(speed_kmh / maxf(natural_l_per_h, 0.001), 0.0, MAX_ECONOMY_KM_PER_L)
		var inst_alpha: float = 1.0 - exp(-delta / INSTANT_ECON_SMOOTH_TAU_SEC)
		if _instant_economy_km_per_l <= 0.01 or _instant_economy_km_per_l >= MAX_ECONOMY_KM_PER_L - 0.1:
			_instant_economy_km_per_l = raw_instant
		else:
			_instant_economy_km_per_l = lerpf(_instant_economy_km_per_l, raw_instant, inst_alpha)

	# 2. 推定航続距離の平滑化（急加速・燃料カットによる急変動を抑制）
	if not is_stationary and speed_kmh >= 2.0:
		var sample_econ: float = _base_economy_km_per_l
		if _is_fuel_cut_active or natural_l_per_h <= 0.0001:
			sample_econ = minf(_base_economy_km_per_l * 1.55, 35.0)
		else:
			sample_econ = clampf(speed_kmh / maxf(natural_l_per_h, 0.001), 3.5, 35.0)
		var econ_alpha: float = 1.0 - exp(-delta / RANGE_ECON_SMOOTH_TAU_SEC)
		_smoothed_range_economy_km_per_l = lerpf(_smoothed_range_economy_km_per_l, sample_econ, econ_alpha)
	elif is_stationary and natural_l_per_h > 0.0:
		# 長時間アイドリング時は緩やかにのみ低下させ、航続距離が急落しないようにする
		var idle_alpha: float = 1.0 - exp(-delta / 120.0)
		var idle_floor: float = maxf(_smoothed_range_economy_km_per_l * 0.85, 6.0)
		_smoothed_range_economy_km_per_l = lerpf(_smoothed_range_economy_km_per_l, idle_floor, idle_alpha)

	var target_range_km: float = _fuel_l * _smoothed_range_economy_km_per_l
	var range_alpha: float = 1.0 - exp(-delta / RANGE_DISPLAY_SMOOTH_TAU_SEC)
	_estimated_range_km = lerpf(_estimated_range_km, target_range_km, range_alpha)
	if _fuel_l <= 0.0:
		_estimated_range_km = 0.0


## -----------------------------------------------------------------------------
## 残量・燃費・状態取得 API
## -----------------------------------------------------------------------------

func get_fuel_l() -> float:
	return _fuel_l


func get_tank_capacity_l() -> float:
	return _tank_capacity_l


func get_fuel_ratio() -> float:
	if _tank_capacity_l <= 0.0:
		return 0.0
	return clampf(_fuel_l / _tank_capacity_l, 0.0, 1.0)


func get_fuel_percent() -> float:
	return get_fuel_ratio() * 100.0


func get_total_consumed_l() -> float:
	return _total_consumed_l


func get_instant_economy_km_per_l() -> float:
	return _instant_economy_km_per_l


func get_idle_consumption_l_per_h() -> float:
	return _current_consumption_l_per_h


func get_current_consumption_l_per_h() -> float:
	return _current_consumption_l_per_h


func get_average_economy_km_per_l() -> float:
	if _tracked_distance_km < 0.005 or _natural_consumed_l <= 0.00001:
		return 0.0
	return clampf(_tracked_distance_km / _natural_consumed_l, 0.0, MAX_ECONOMY_KM_PER_L)


func get_estimated_range_km() -> float:
	if is_empty():
		return 0.0
	return maxf(_estimated_range_km, 0.0)


func is_fuel_cut_active() -> bool:
	return _is_fuel_cut_active


func is_low_fuel() -> bool:
	return _fuel_l <= _low_fuel_l or get_fuel_ratio() <= _low_fuel_ratio


func is_empty() -> bool:
	return _fuel_l <= 0.0001


func get_fuel_type() -> FuelType:
	return _fuel_type


func get_fuel_type_name() -> String:
	match _fuel_type:
		FuelType.GASOLINE:
			return "Gasoline"
		FuelType.DIESEL:
			return "Diesel"
		FuelType.HYBRID_GASOLINE:
			return "Hybrid"
		FuelType.ELECTRIC:
			return "Electric"
	return "Gasoline"


## -----------------------------------------------------------------------------
## 給油用 API
## -----------------------------------------------------------------------------

func add_fuel_l(amount_l: float) -> float:
	if amount_l <= 0.0:
		return 0.0
	var before: float = _fuel_l
	_fuel_l = clampf(_fuel_l + amount_l, 0.0, _tank_capacity_l)
	var added: float = _fuel_l - before
	_sync_flags_and_range_immediately()
	return added


func get_missing_fuel_l() -> float:
	return maxf(_tank_capacity_l - _fuel_l, 0.0)


## -----------------------------------------------------------------------------
## 開発用テスト機能 API（通常プレイでは倍率 1.0 固定）
## -----------------------------------------------------------------------------

func set_fuel_l(amount_l: float) -> void:
	_fuel_l = clampf(amount_l, 0.0, _tank_capacity_l)
	if is_empty():
		_fuel_l = 0.0
		_is_fuel_cut_active = false
		_current_consumption_l_per_h = 0.0
	_sync_flags_and_range_immediately()


func set_consumption_multiplier(mult: float) -> void:
	_consumption_multiplier = maxf(mult, 0.0)


func get_consumption_multiplier() -> float:
	return _consumption_multiplier


func debug_set_empty() -> void:
	set_fuel_l(0.0)


func debug_refill_emergency(amount_l: float = 10.0) -> float:
	return add_fuel_l(amount_l)


func _sync_flags_and_range_immediately() -> void:
	_estimated_range_km = _fuel_l * _smoothed_range_economy_km_per_l
	_was_empty = is_empty()
	_was_low_fuel = is_low_fuel()


## -----------------------------------------------------------------------------
## セーブ・ロード連携 API（v0.0.6）
## -----------------------------------------------------------------------------

func export_save_state() -> Dictionary:
	return {
		"fuel_l": _fuel_l,
		"tank_capacity_l": _tank_capacity_l,
		"total_consumed_l": _total_consumed_l,
		"natural_consumed_l": _natural_consumed_l,
		"tracked_distance_km": _tracked_distance_km,
		"smoothed_range_economy_km_per_l": _smoothed_range_economy_km_per_l,
		"estimated_range_km": get_estimated_range_km(),
	}


func apply_save_state(data: Dictionary) -> void:
	if data.is_empty():
		return
	var saved_fuel: float = float(data.get("fuel_l", _tank_capacity_l))
	if is_nan(saved_fuel) or is_inf(saved_fuel):
		saved_fuel = _tank_capacity_l
	_fuel_l = clampf(saved_fuel, 0.0, _tank_capacity_l)
	if is_empty():
		_fuel_l = 0.0

	var saved_total: float = float(data.get("total_consumed_l", 0.0))
	_total_consumed_l = maxf(saved_total, 0.0) if not (is_nan(saved_total) or is_inf(saved_total)) else 0.0

	var saved_natural: float = float(data.get("natural_consumed_l", _total_consumed_l))
	_natural_consumed_l = maxf(saved_natural, 0.0) if not (is_nan(saved_natural) or is_inf(saved_natural)) else _total_consumed_l

	var saved_dist: float = float(data.get("tracked_distance_km", 0.0))
	_tracked_distance_km = maxf(saved_dist, 0.0) if not (is_nan(saved_dist) or is_inf(saved_dist)) else 0.0

	var saved_range_econ: float = float(data.get("smoothed_range_economy_km_per_l", _base_economy_km_per_l))
	if is_nan(saved_range_econ) or is_inf(saved_range_econ):
		saved_range_econ = _base_economy_km_per_l
	_smoothed_range_economy_km_per_l = clampf(saved_range_econ, 3.0, 40.0)

	_current_consumption_l_per_h = 0.0
	_instant_economy_km_per_l = 0.0
	_is_fuel_cut_active = false
	_prev_throttle = 0.0
	_sync_flags_and_range_immediately()
