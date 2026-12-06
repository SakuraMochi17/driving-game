class_name PowertrainDrivetrainSpecs
extends Resource
## Phase 8-D Kaze Compact 1.3 架空諸元。+Z 前進、輪順 FL/FR/RL/RR。
## 曲線の入力・回転計は rpm、運動方程式・仕事率は rad/s を使用する。

enum PowertrainType { GASOLINE, DIESEL, BEV, HEV, PHEV, SERIES_HV }
enum TransmissionType { AT, CVT, MT, FIXED_GEAR }
enum DrivetrainType { FWD, RWD, AWD }
enum RegenBrakeMode { NONE, COAST, BLENDED }

@export_group("Architecture")
@export var powertrain_type: PowertrainType = PowertrainType.GASOLINE
@export var transmission_type: TransmissionType = TransmissionType.AT
@export var drivetrain_type: DrivetrainType = DrivetrainType.FWD
@export var regen_brake_mode: RegenBrakeMode = RegenBrakeMode.NONE
## AWD のみの前軸配分。軽い後輪寄りの想定（調整 0.40–0.55）。
@export var awd_front_torque_ratio: float = 0.45

@export_group("Engine")
## 小排気量 NA の回転域推定（アイドル ±50、停止・上限 ±100 rpm）。
@export var idle_rpm: float = 750.0
@export var redline_rpm: float = 6500.0
@export var rev_limit_rpm: float = 6700.0
@export var stall_rpm: float = 350.0
## クランク・フライホイール・ポンプの合成慣性推定 0.12–0.20 kg*m²。
@export var engine_inertia_kg_m2: float = 0.16
## M13A 参考の軸端 WOT 曲線。118 N*m と 67 kW 基準、中間点推定 ±8%。
@export var wot_torque_curve := PackedVector2Array([Vector2(750,68), Vector2(1500,88), Vector2(2500,104), Vector2(3500,114), Vector2(4000,118), Vector2(5000,114), Vector2(6000,106.6), Vector2(6500,96), Vector2(6800,70)])
## 閉スロットル時の摩擦＋ポンピング損失の大きさ [N*m]。惰行調整 ±20%。
@export var engine_brake_torque_curve := PackedVector2Array([Vector2(750,12), Vector2(2000,18), Vector2(4000,30), Vector2(6000,44), Vector2(6800,52)])

@export_group("Torque Converter")
## 小型 4AT の推定値。ストール増幅 1.8–1.95、増幅終了速度比 0.80–0.90。
@export var tc_stall_torque_ratio: float = 1.92
@export var tc_coupling_ratio: float = 0.85
## C = T_WOT / ω_stall² [N*m/(rad/s)²]。2300–2500 rpm より 0.0015–0.00175。
@export var tc_capacity_factor_nm_per_rad2: float = 0.00155
## 締結・解放車速は 3/4 速の巡航用（±1 m/s）、許容開度 0.55–0.68（100 km/h D4 ロックアップ巡航両立）。
@export var tc_lockup_min_gear: int = 3
@export var tc_lockup_engage_speed_mps: float = 11.0
@export var tc_lockup_disengage_speed_mps: float = 9.5
@export var tc_lockup_max_throttle: float = 0.65
## 約 0.25 s で締結（3–5 /s）。湿式クラッチの滑り剛性推定 50–150 N*m/(rad/s)。
@export var tc_lockup_engage_rate: float = 4.0
@export var tc_lockup_stiffness_nm_per_rad_s: float = 100.0

@export_group("Four Speed AT")
@export var forward_gear_ratios := PackedFloat32Array([2.875, 1.568, 1.000, 0.697])
@export var reverse_gear_ratio: float = 2.300
@export var final_drive_ratio: float = 4.144
## 歯車・終減速機の伝達効率推定 0.88–0.95。
@export var drivetrain_efficiency: float = 0.90
## 湿式 AT の掛替え時間 0.25–0.40 s、連続変速の開始間隔 0.5–0.8 s。
@export var shift_duration_s: float = 0.30
@export var shift_min_interval_s: float = 0.55
@export var park_shift_max_horiz_speed_mps: float = 0.35
## 各隣接段境界（1↔2、2↔3、3↔4）の車速 [m/s]。軽負荷巡航と
## WOT 高出力域を基準に推定。調整 ±10%、同一開度では down < up を維持。
@export var upshift_low_mps := Vector3(4.0, 8.0, 12.0)
@export var upshift_high_mps := Vector3(16.0, 29.0, 43.0)
@export var downshift_low_mps := Vector3(2.5, 6.0, 9.0)
@export var downshift_high_mps := Vector3(13.0, 25.0, 37.0)
## 強い加速要求と判定する開度（推定 0.68–0.80）。
@export var kickdown_threshold: float = 0.72
## 変速マップの低負荷端上限開度（巡航開度 0.40–0.58 で D4 を維持し、踏み込み時のみ高負荷側へ補間）。
@export var upshift_load_start_throttle: float = 0.42
@export var downshift_load_start_throttle: float = 0.60

@export_group("Aerodynamic Drag")
## 標準大気密度、ハッチバックの推定 Cd 0.30–0.36、投影面積 1.95–2.15 m²。
@export var air_density_kg_per_m3: float = 1.225
@export var drag_coeff_cd: float = 0.33
@export var frontal_area_m2: float = 2.08


func _sample_curve(points: PackedVector2Array, rpm: float) -> float:
	if points.is_empty():
		return 0.0
	for i in range(1, points.size()):
		if rpm <= points[i].x:
			var lower := points[i - 1]
			return lerpf(lower.y, points[i].y, clampf(inverse_lerp(lower.x, points[i].x, rpm), 0.0, 1.0))
	return points[-1].y


func sample_wot_torque_nm(rpm: float) -> float:
	return _sample_curve(wot_torque_curve, rpm)


func sample_engine_brake_torque_nm(rpm: float) -> float:
	return _sample_curve(engine_brake_torque_curve, rpm)


func evaluate_tc_torque_ratio(speed_ratio: float) -> float:
	var fraction := clampf(speed_ratio / maxf(tc_coupling_ratio, 0.001), 0.0, 1.0)
	return lerpf(clampf(tc_stall_torque_ratio, 1.0, 1.95), 1.0, fraction)


func evaluate_tc_capacity_factor(speed_ratio: float) -> float:
	# T_p = C(e) ω_p²。同期点で流体反力は消え、逆伝達はタービン側を基準に評価。
	return maxf(tc_capacity_factor_nm_per_rad2, 0.0) * (1.0 - clampf(speed_ratio, 0.0, 1.0))


func compute_aero_drag_force_n(speed_mps: float) -> float:
	return maxf(0.5 * air_density_kg_per_m3 * drag_coeff_cd * frontal_area_m2, 0.0) * speed_mps * speed_mps


## 符号付き総減速比。前進段は 1 始まり、前進段外は中立。
func compute_total_gear_ratio(gear: int, is_reverse: bool) -> float:
	if is_reverse:
		return -reverse_gear_ratio * final_drive_ratio
	if gear < 1 or gear > forward_gear_ratios.size():
		return 0.0
	return forward_gear_ratios[gear - 1] * final_drive_ratio


func distribute_wheel_torques_nm(total_axle_torque_nm: float, layout_override: int = -1) -> PackedFloat32Array:
	var layout := int(drivetrain_type) if layout_override < 0 else layout_override
	var front := total_axle_torque_nm
	match layout:
		DrivetrainType.RWD:
			front = 0.0
		DrivetrainType.AWD:
			front *= clampf(awd_front_torque_ratio, 0.0, 1.0)
	var rear := total_axle_torque_nm - front
	return PackedFloat32Array([front * 0.5, front * 0.5, rear * 0.5, rear * 0.5])


func can_shift_to_park(horizontal_speed_mps: float) -> bool:
	return absf(horizontal_speed_mps) <= park_shift_max_horiz_speed_mps
