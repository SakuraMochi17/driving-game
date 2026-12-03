class_name AutomaticTransmission
extends TransmissionBase
## 一般的な 4 速 AT（オートマチックトランスミッション）実装（v0.0.4）
## - シフトポジション（P / R / N / D）と実際の変速段（1〜4速 / R / 0）を分離管理
## - 安全インターロック（P 解除にはフットブレーキ必須、走行中の P / 逆方向レンジ切替を拒否）
## - 車速・回転数・アクセル開度に応じた自動変速、簡易キックダウン、クリープ特性

const MAX_SAFE_SHIFT_SPEED_MPS: float = 1.0 # 約 3.6 km/h 超では P や逆レンジ切替を拒否
const SHIFT_COOLDOWN_SEC: float = 0.45

var _shift_cooldown: float = 0.0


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

	match shift_position:
		ShiftPosition.P, ShiftPosition.N:
			current_gear = 0
		ShiftPosition.R:
			current_gear = -1
		ShiftPosition.D:
			current_gear = _pick_initial_drive_gear(forward_speed_mps)
	return true


func update_gear(delta: float, forward_speed_mps: float, throttle: float, engine_rpm: float) -> void:
	if specs == null or shift_position != ShiftPosition.D:
		return

	if _shift_cooldown > 0.0:
		_shift_cooldown -= delta
		return

	var num_gears: int = specs.at_gear_ratios.size()
	if num_gears <= 1:
		current_gear = 1
		return

	var speed_kmh: float = maxf(forward_speed_mps * 3.6, 0.0)
	var clamped_throttle: float = clampf(throttle, 0.0, 1.0)

	# アクセル開度が高いほど高回転まで引っ張るアップシフト設定
	var upshift_rpm: float = lerpf(2700.0, 5600.0, clamped_throttle)
	var downshift_rpm: float = lerpf(1350.0, 2600.0, clamped_throttle)

	# 簡易キックダウン: アクセル全開域(>= 0.80)ではダウンシフト許容回転数を引き上げる
	var is_kickdown: bool = clamped_throttle >= 0.80
	if is_kickdown:
		downshift_rpm = 3800.0

	# アップシフト判定
	if current_gear < num_gears and engine_rpm >= upshift_rpm and speed_kmh > float(current_gear) * 18.0:
		current_gear += 1
		_shift_cooldown = SHIFT_COOLDOWN_SEC
		return

	# ダウンシフト判定（キックダウン含む）
	if current_gear > 1:
		var should_downshift: bool = (engine_rpm <= downshift_rpm) or (speed_kmh < float(current_gear - 1) * 14.0)
		if should_downshift:
			# シフトダウン後にレッドゾーンを超えないか簡易確認
			var lower_ratio: float = specs.at_gear_ratios[current_gear - 2]
			var cur_ratio: float = specs.at_gear_ratios[current_gear - 1]
			var predicted_rpm: float = engine_rpm * (lower_ratio / maxf(cur_ratio, 0.01))
			if predicted_rpm < specs.redline_rpm - 250.0 or speed_kmh < 12.0:
				current_gear -= 1
				_shift_cooldown = SHIFT_COOLDOWN_SEC


func _pick_initial_drive_gear(forward_speed_mps: float) -> int:
	var speed_kmh: float = maxf(forward_speed_mps * 3.6, 0.0)
	if speed_kmh < 28.0:
		return 1
	if speed_kmh < 58.0:
		return 2
	if speed_kmh < 95.0:
		return 3
	return mini(4, specs.at_gear_ratios.size())
