class_name AutomaticTransmission
extends TransmissionBase
## 一般的な 4 速 AT（オートマチックトランスミッション）実装（v0.0.5 改善版）
## - シフトポジション（P / R / N / D）と実際の変速段（1〜4速 / R / 0）を分離管理
## - 安全インターロック（P 解除にはフットブレーキ必須、走行中の P / 逆方向レンジ切替を拒否）
## - 車速・アクセル開度（25%/50%/75%/100%連続対応）・回転数・負荷/勾配に応じた変速マップ
## - キーボード操作（W オン/オフ）の巡航でも 60〜70 km/h で自然に 4 速へ入る需要平滑化＋定速判定
## - キックダウン維持＋十分なヒステリシスと逆方向シフトロックによるハンチング防止

const MAX_SAFE_SHIFT_SPEED_MPS: float = 1.0 # 約 3.6 km/h 超では P や逆レンジ切替を拒否
const SHIFT_COOLDOWN_SEC: float = 0.50
const OPPOSITE_SHIFT_LOCK_SEC: float = 1.05
const KICKDOWN_THROTTLE_THRESHOLD: float = 0.85
const KICKDOWN_HOLD_SEC: float = 0.35

## ギア別アップシフト車速マップ (km/h): [1->2, 2->3, 3->4]
const UPSHIFT_SPEED_LIGHT_KMH: Array[float] = [18.0, 33.0, 51.0]   # d = 0.00 (巡航/極低負荷)
const UPSHIFT_SPEED_NORMAL_KMH: Array[float] = [25.5, 44.0, 61.5]  # d = 0.50 (通常走行)
const UPSHIFT_SPEED_WOT_KMH: Array[float] = [41.0, 67.0, 100.0]    # d = 1.00 (全開加速)

## ギア別ダウンシフト車速マップ (km/h): [2->1, 3->2, 4->3]
## ※全需要域で「アップシフト後の車速・回転数 > ダウンシフト閾値」を満たしハンチングを構造的に防止
const DOWNSHIFT_SPEED_LIGHT_KMH: Array[float] = [11.0, 23.0, 39.0]
const DOWNSHIFT_SPEED_NORMAL_KMH: Array[float] = [16.0, 31.0, 48.0]
const DOWNSHIFT_SPEED_KICKDOWN_KMH: Array[float] = [28.0, 52.0, 82.0]

var _shift_cooldown: float = 0.0
var _opposite_shift_lock: float = 0.0
var _last_shift_direction: int = 0 # +1=upshift, -1=downshift, 0=none

## 需要平滑化・巡航判定・走行負荷コンテキスト
var _throttle_demand: float = 0.0
var _wot_hold_time: float = 0.0
var _cruise_timer: float = 0.0
var _prev_speed_mps: float = 0.0
var _smoothed_accel_mps2: float = 0.0
var _engine_load_hint: float = 0.0
var _road_grade_sin: float = 0.0
var _is_braking_hint: bool = false


func configure(vehicle_specs: VehicleSpecs) -> void:
	super.configure(vehicle_specs)
	reset_shift_memory()


func reset_shift_memory() -> void:
	_shift_cooldown = 0.0
	_opposite_shift_lock = 0.0
	_last_shift_direction = 0
	_throttle_demand = 0.0
	_wot_hold_time = 0.0
	_cruise_timer = 0.0
	_prev_speed_mps = 0.0
	_smoothed_accel_mps2 = 0.0
	_engine_load_hint = 0.0
	_road_grade_sin = 0.0
	_is_braking_hint = false


func set_driving_context(engine_load: float, road_grade_sin: float, is_braking: bool) -> void:
	_engine_load_hint = clampf(engine_load, 0.0, 1.0)
	_road_grade_sin = clampf(road_grade_sin, -0.5, 0.5)
	_is_braking_hint = is_braking


func get_active_gear_ratio() -> float:
	if specs == null:
		return 0.0
	match shift_position:
		ShiftPosition.R:
			return specs.reverse_gear_ratio
		ShiftPosition.D:
			var idx: int = clampi(current_gear - 1, 0, specs.at_gear_ratios.size() - 1)
			return specs.at_gear_ratios[idx]
		_:
			return 0.0


func request_shift_step(direction: int, forward_speed_mps: float, foot_brake_pressed: bool) -> bool:
	# direction: +1 = D方向 (P->R->N->D), -1 = P方向 (D->N->R->P)
	var current_idx: int = int(shift_position)
	var target_idx: int = clampi(current_idx + direction, int(ShiftPosition.P), int(ShiftPosition.D))
	if target_idx == current_idx:
		return false

	var target_pos: ShiftPosition = target_idx as ShiftPosition
	return request_shift_position(target_pos, forward_speed_mps, foot_brake_pressed)


func request_shift_position(target_pos: ShiftPosition, forward_speed_mps: float, foot_brake_pressed: bool) -> bool:
	if target_pos == shift_position:
		return false

	var abs_speed: float = absf(forward_speed_mps)

	# 1. P レンジからの解除にはフットブレーキ操作と低速/停止を必須とする
	if shift_position == ShiftPosition.P and target_pos != ShiftPosition.P:
		if not foot_brake_pressed:
			last_shift_feedback = "Press Brake (S) to shift out of P"
			return false
		if abs_speed >= MAX_SAFE_SHIFT_SPEED_MPS:
			last_shift_feedback = "Stop vehicle before shifting out of P"
			return false

	# 2. 走行中の P レンジ切り替えを拒否
	if target_pos == ShiftPosition.P and abs_speed >= MAX_SAFE_SHIFT_SPEED_MPS:
		last_shift_feedback = "Stop vehicle to shift into P"
		return false

	# 3. 前進走行中の R レンジ切り替えを拒否
	if target_pos == ShiftPosition.R and forward_speed_mps > MAX_SAFE_SHIFT_SPEED_MPS:
		last_shift_feedback = "Cannot shift to R while moving forward"
		return false

	# 4. 後退走行中の D レンジ切り替えを拒否
	if target_pos == ShiftPosition.D and forward_speed_mps < -MAX_SAFE_SHIFT_SPEED_MPS:
		last_shift_feedback = "Cannot shift to D while reversing"
		return false

	shift_position = target_pos
	last_shift_feedback = ""
	_shift_cooldown = 0.20
	_opposite_shift_lock = 0.0
	_last_shift_direction = 0
	_wot_hold_time = 0.0
	_cruise_timer = 0.0
	_prev_speed_mps = forward_speed_mps
	_smoothed_accel_mps2 = 0.0

	match shift_position:
		ShiftPosition.P, ShiftPosition.N:
			current_gear = 0
		ShiftPosition.R:
			current_gear = -1
		ShiftPosition.D:
			current_gear = _pick_initial_drive_gear(forward_speed_mps)
	return true


func update_gear(delta: float, forward_speed_mps: float, throttle: float, engine_rpm: float) -> void:
	if specs == null or shift_position != ShiftPosition.D or delta <= 0.0:
		return

	var num_gears: int = specs.at_gear_ratios.size()
	if num_gears <= 1:
		current_gear = 1
		return

	var speed_mps: float = maxf(forward_speed_mps, 0.0)
	var speed_kmh: float = speed_mps * 3.6
	var clamped_throttle: float = clampf(throttle, 0.0, 1.0)

	# 1. 加速度・スロットル需要・全開保持時間・定速巡航タイマーの更新
	var raw_accel: float = (speed_mps - _prev_speed_mps) / delta
	_prev_speed_mps = speed_mps
	var accel_alpha: float = 1.0 - exp(-delta / 0.35)
	_smoothed_accel_mps2 = lerpf(_smoothed_accel_mps2, clampf(raw_accel, -10.0, 10.0), accel_alpha)

	# キーボード W の瞬間オン/オフによる過敏な高回転引っ張りを抑えつつ、
	# 連続踏み込み（25%/50%/75%/100%）には素直に追従する非対称平滑化
	var demand_rate: float = 1.25 if clamped_throttle > _throttle_demand else 1.65
	_throttle_demand = move_toward(_throttle_demand, clamped_throttle, demand_rate * delta)

	if clamped_throttle >= KICKDOWN_THROTTLE_THRESHOLD:
		_wot_hold_time = minf(_wot_hold_time + delta, 1.0)
	else:
		_wot_hold_time = 0.0

	var is_kickdown: bool = clamped_throttle >= KICKDOWN_THROTTLE_THRESHOLD and _wot_hold_time >= KICKDOWN_HOLD_SEC

	# 平坦路での定速巡航判定（60〜70 km/h 付近の巡航で積極的に 4 速を使う）
	var is_flat_steady: bool = (
		speed_kmh >= 48.0
		and absf(_smoothed_accel_mps2) < 0.75
		and _road_grade_sin < 0.04
		and not _is_braking_hint
		and not is_kickdown
	)
	if is_flat_steady:
		_cruise_timer = minf(_cruise_timer + delta, 2.5)
	else:
		_cruise_timer = maxf(_cruise_timer - delta * 2.0, 0.0)

	# 停止〜極低速時はクールダウンを待たずに即座に 1 速へ復帰（急停車後の D2/D3 発進を防止）
	if speed_kmh < 6.0 and current_gear > 1:
		current_gear = 1
		_shift_cooldown = 0.0
		_opposite_shift_lock = 0.0
		_last_shift_direction = 0
		return

	# タイマー減算
	if _opposite_shift_lock > 0.0:
		_opposite_shift_lock = maxf(_opposite_shift_lock - delta, 0.0)
	if _shift_cooldown > 0.0:
		_shift_cooldown = maxf(_shift_cooldown - delta, 0.0)
		var emergency_low_rpm: bool = current_gear > 1 and (speed_kmh < 12.0 or engine_rpm <= specs.idle_rpm + 260.0)
		if not emergency_low_rpm:
			return

	# 実効変速需要（定速巡航時は高めギア寄りへ、登坂時は低めギア寄りへ補正）
	var cruise_bias: float = clampf((_cruise_timer - 0.6) / 1.2, 0.0, 1.0) * 0.14
	var uphill_bias: float = clampf((_road_grade_sin - 0.03) / 0.12, 0.0, 1.0) * 0.22
	var load_bias: float = clampf((_engine_load_hint - 0.85) / 0.15, 0.0, 1.0) * 0.06
	var effective_demand: float = clampf(_throttle_demand - cruise_bias + uphill_bias + load_bias, 0.0, 1.0)

	# 2. アップシフト判定（ブレーキング中・急下り坂エンブレ中は不要なアップシフトを抑止）
	var is_steep_downhill_coast: bool = _road_grade_sin < -0.05 and clamped_throttle < 0.05
	var upshift_blocked_by_lock: bool = (_last_shift_direction == -1 and _opposite_shift_lock > 0.0)
	var redline_emergency: bool = engine_rpm >= specs.redline_rpm - 200.0 and speed_kmh > 15.0

	if current_gear < num_gears and (redline_emergency or (not _is_braking_hint and not is_steep_downhill_coast and not upshift_blocked_by_lock)):
		var upshift_speed_kmh: float = _evaluate_upshift_speed_kmh(current_gear, effective_demand)
		var upshift_min_rpm: float = _evaluate_upshift_min_rpm(effective_demand)
		if redline_emergency or (speed_kmh >= upshift_speed_kmh and engine_rpm >= upshift_min_rpm):
			current_gear += 1
			_shift_cooldown = SHIFT_COOLDOWN_SEC
			_opposite_shift_lock = OPPOSITE_SHIFT_LOCK_SEC
			_last_shift_direction = 1
			return

	# 3. ダウンシフト判定（キックダウン＋通常減速・低回転保護）
	if current_gear > 1:
		var downshift_speed_kmh: float = _evaluate_downshift_speed_kmh(current_gear, effective_demand, is_kickdown)
		var downshift_min_rpm: float = lerpf(1050.0, 1550.0, effective_demand)
		var low_speed_protection: bool = speed_kmh < 12.0 or engine_rpm <= specs.idle_rpm + 260.0
		var downshift_blocked_by_lock: bool = (_last_shift_direction == 1 and _opposite_shift_lock > 0.0 and not is_kickdown and not low_speed_protection)

		if not downshift_blocked_by_lock:
			var speed_trigger: bool = speed_kmh <= downshift_speed_kmh
			var rpm_trigger: bool = engine_rpm <= downshift_min_rpm
			if speed_trigger or rpm_trigger:
				var lower_ratio: float = specs.at_gear_ratios[current_gear - 2]
				var cur_ratio: float = specs.at_gear_ratios[current_gear - 1]
				var predicted_rpm: float = engine_rpm * (lower_ratio / maxf(cur_ratio, 0.01))
				if predicted_rpm < specs.redline_rpm - 250.0 or low_speed_protection:
					current_gear -= 1
					_shift_cooldown = 0.22 if (_is_braking_hint or low_speed_protection) else SHIFT_COOLDOWN_SEC
					_opposite_shift_lock = 0.45 if (_is_braking_hint or low_speed_protection) else OPPOSITE_SHIFT_LOCK_SEC
					_last_shift_direction = -1


func _evaluate_upshift_speed_kmh(gear: int, demand: float) -> float:
	var idx: int = clampi(gear - 1, 0, UPSHIFT_SPEED_NORMAL_KMH.size() - 1)
	if demand <= 0.5:
		return lerpf(UPSHIFT_SPEED_LIGHT_KMH[idx], UPSHIFT_SPEED_NORMAL_KMH[idx], demand * 2.0)
	return lerpf(UPSHIFT_SPEED_NORMAL_KMH[idx], UPSHIFT_SPEED_WOT_KMH[idx], (demand - 0.5) * 2.0)


func _evaluate_upshift_min_rpm(demand: float) -> float:
	if demand <= 0.5:
		return lerpf(1900.0, 2650.0, demand * 2.0)
	return lerpf(2650.0, 4350.0, (demand - 0.5) * 2.0)


func _evaluate_downshift_speed_kmh(gear: int, demand: float, is_kickdown: bool) -> float:
	var idx: int = clampi(gear - 2, 0, DOWNSHIFT_SPEED_NORMAL_KMH.size() - 1)
	if is_kickdown:
		return DOWNSHIFT_SPEED_KICKDOWN_KMH[idx]
	if demand <= 0.5:
		return lerpf(DOWNSHIFT_SPEED_LIGHT_KMH[idx], DOWNSHIFT_SPEED_NORMAL_KMH[idx], demand * 2.0)
	return lerpf(DOWNSHIFT_SPEED_NORMAL_KMH[idx], DOWNSHIFT_SPEED_KICKDOWN_KMH[idx] * 0.85, (demand - 0.5) * 2.0)


func _pick_initial_drive_gear(forward_speed_mps: float) -> int:
	var speed_kmh: float = maxf(forward_speed_mps * 3.6, 0.0)
	if speed_kmh < 22.0:
		return 1
	if speed_kmh < 42.0:
		return 2
	if speed_kmh < 60.0:
		return 3
	return mini(4, specs.at_gear_ratios.size())
