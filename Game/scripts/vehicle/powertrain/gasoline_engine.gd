class_name GasolineEngine
extends PowertrainBase
## ガソリンエンジン実装（v0.0.4）
## 始動クランキング・アイドリング・トルク曲線・最大出力制限・レブリミット・
## エンジンブレーキ・P/N レンジでの空ぶかしをシミュレートする。

var _starter_timer: float = 0.0
var _rev_cut_timer: float = 0.0


func start_engine() -> void:
	if ignition_state == IgnitionState.RUNNING or ignition_state == IgnitionState.STARTING:
		return
	ignition_state = IgnitionState.STARTING
	_starter_timer = specs.starter_duration_sec if specs != null else 0.4
	is_rev_limited = false


func stop_engine() -> void:
	super.stop_engine()
	_starter_timer = 0.0
	_rev_cut_timer = 0.0


func force_running_for_test() -> void:
	ignition_state = IgnitionState.RUNNING
	_starter_timer = 0.0
	current_rpm = specs.idle_rpm if specs != null else 750.0


func step(delta: float, throttle: float, wheel_rpm: float, drive_engaged: bool, gear_ratio: float, final_drive: float) -> void:
	if specs == null:
		return

	throttle_position = clampf(throttle, 0.0, 1.0)
	output_torque_nm = 0.0
	engine_brake_torque_nm = 0.0
	is_rev_limited = false

	# 1. 停止中（OFF）: 回転数は 0 へ減衰
	if ignition_state == IgnitionState.OFF:
		current_rpm = move_toward(current_rpm, 0.0, 2600.0 * delta)
		engine_load = 0.0
		return

	# 2. クランキング中（STARTING）: セルモーター回転からアイドル回転へ立ち上がり
	if ignition_state == IgnitionState.STARTING:
		_starter_timer -= delta
		current_rpm = move_toward(current_rpm, 320.0, 1800.0 * delta)
		engine_load = 0.25
		if _starter_timer <= 0.0:
			ignition_state = IgnitionState.RUNNING
			current_rpm = specs.idle_rpm + 350.0 # 始動直後の軽い吹き上がり
		return

	# 3. 稼働中（RUNNING）
	var idle_rpm: float = specs.idle_rpm
	var rev_limit: float = specs.rev_limit_rpm

	if _rev_cut_timer > 0.0:
		_rev_cut_timer -= delta

	var effective_throttle: float = throttle_position
	if current_rpm >= rev_limit:
		is_rev_limited = true
		_rev_cut_timer = 0.06
	if _rev_cut_timer > 0.0:
		is_rev_limited = true
		effective_throttle = 0.0

	if not drive_engaged:
		# P / N レンジでの空ぶかし（フリー回転）
		if effective_throttle > 0.01:
			var target_free_rpm: float = lerpf(idle_rpm, rev_limit + 120.0, effective_throttle)
			var rise_rate: float = lerpf(2400.0, 6200.0, effective_throttle)
			current_rpm = move_toward(current_rpm, target_free_rpm, rise_rate * delta)
		else:
			var drop_rate: float = 3400.0 if current_rpm > idle_rpm + 400.0 else 1600.0
			current_rpm = move_toward(current_rpm, idle_rpm, drop_rate * delta)
		current_rpm = clampf(current_rpm, idle_rpm * 0.85, rev_limit + 50.0)
		engine_load = clampf(effective_throttle * 0.55, 0.05, 0.65)
		output_torque_nm = 0.0
		engine_brake_torque_nm = 0.0
		return

	# D / R レンジ（駆動接続中）: トルクコンバータのスリップを考慮した目標回転数算出
	var coupled_rpm: float = absf(wheel_rpm) * absf(gear_ratio) * final_drive
	# トルクコンバータのストール回転（発進時にアイドル〜2100rpm 付近まで先行上昇）
	var converter_slip_floor: float = idle_rpm + effective_throttle * 1450.0
	var target_rpm: float = maxf(coupled_rpm, converter_slip_floor)
	target_rpm = clampf(target_rpm, idle_rpm, rev_limit)

	var rpm_follow_rate: float = 5400.0 if target_rpm > current_rpm else 4200.0
	current_rpm = move_toward(current_rpm, target_rpm, rpm_follow_rate * delta)
	current_rpm = clampf(current_rpm, idle_rpm, rev_limit + 40.0)

	# トルクカーブ算出（最大トルク・最大出力の両方を反映）
	var max_available_torque: float = _evaluate_torque_curve(current_rpm)
	if effective_throttle > 0.01:
		output_torque_nm = max_available_torque * effective_throttle
		engine_load = clampf(0.15 + effective_throttle * 0.85, 0.0, 1.0)
	else:
		output_torque_nm = 0.0
		engine_load = 0.08
		# 走行中のアクセルオフ時は回転数に応じたエンジンブレーキを発生
		if coupled_rpm > idle_rpm + 250.0:
			var rpm_ratio: float = clampf((current_rpm - idle_rpm) / maxf(specs.redline_rpm - idle_rpm, 1.0), 0.0, 1.0)
			engine_brake_torque_nm = specs.max_torque_nm * (0.12 + 0.38 * rpm_ratio)


func _evaluate_torque_curve(rpm: float) -> float:
	# 小型自然吸気ガソリンエンジンを模したトルクカーブ + 最大出力(P = T * omega)キャップ
	var clamped_rpm: float = clampf(rpm, specs.idle_rpm, specs.rev_limit_rpm)
	var peak_rpm: float = specs.peak_torque_rpm
	var shape_factor: float = 1.0

	if clamped_rpm < peak_rpm:
		var t_low: float = clampf((clamped_rpm - specs.idle_rpm) / maxf(peak_rpm - specs.idle_rpm, 1.0), 0.0, 1.0)
		shape_factor = lerpf(0.68, 1.0, sqrt(t_low))
	else:
		var t_high: float = clampf((clamped_rpm - peak_rpm) / maxf(specs.rev_limit_rpm - peak_rpm, 1.0), 0.0, 1.0)
		shape_factor = lerpf(1.0, 0.72, t_high * t_high)

	var curve_torque: float = specs.max_torque_nm * shape_factor
	# 最大出力 (kW) による物理的上限: T_max = (P_watts) / omega
	var omega: float = maxf(clamped_rpm * TAU / 60.0, 1.0)
	var power_cap_torque: float = (specs.max_power_kw * 1000.0) / omega
	return minf(curve_torque, power_cap_torque)
