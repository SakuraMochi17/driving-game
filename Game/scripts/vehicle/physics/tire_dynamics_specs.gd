class_name TireDynamicsSpecs
extends Resource
## Phase 8-C 単輪タイヤ諸元。+Z 前、+Y 上、+X 左。正の舵角は左旋回。
## Kaze Compact 1.3 の初期推定値。角度の deg 表示項目だけは API 境界で rad に換算する。

@export_group("Dry Road Friction")
## 乾燥舗装の乗用タイヤのピーク摩擦係数 [無次元]（推定 0.8–1.0；乾燥 100->0 km/h 38–45m 整合）
@export var peak_mu_long: float = 0.97
@export var peak_mu_lat: float = 0.90
## 平均静荷重 1050 kg × g / 4 ≈ 2575 N（調整目安 2400–2800 N）
@export var reference_load_n: float = 2600.0
## 基準荷重から 1 kN 増えるごとに μ が基準の 4.5% 低下（推定 2–6%/kN）
@export var load_sensitivity_coeff: float = 0.000045
## 高荷重での基準 μ に対する下限 [無次元]（推定 0.6–0.8）
@export var min_mu_ratio: float = 0.68
## ピーク位置。縦スリップ率 0.08–0.15、横滑り角 6–10° を想定
@export var peak_slip_ratio: float = 0.10
@export var peak_slip_angle_deg: float = 8.0
## 完全滑走時 / ピークの摩擦比。乾燥舗装で 0.8–0.95 を想定
@export var sliding_mu_ratio: float = 0.94
## カーカスの変形が追従する距離 [m]（乗用車 0.2–0.4 m）
@export var relaxation_length_m: float = 0.28
## 転がり抵抗係数 [無次元]（乗用車舗装路 0.009–0.016）
@export var rolling_resistance_coeff: float = 0.012
## 185/60R15 のタイヤ＋リムの等価回転慣性 [kg*m^2]（推定 0.7–1.1）
@export var wheel_inertia_kg_m2: float = 0.85
## 極低速のスリップ分母と緩和速度の下限 [m/s]（調整 0.3–0.8）
@export var low_speed_reg_mps: float = 0.5

@export_group("Independent Brakes & Contact Compliance")
## 1 輪のサービス制動容量 [N*m]。前後約 70:30、乾燥路で摩擦限界に達する設定（±15%）
@export var front_max_brake_torque_nm: float = 1550.0
@export var rear_max_brake_torque_nm: float = 650.0
## 後輪 PB / 駆動輪 P の単輪容量 [N*m]（推定各 ±20%）。
## 5.7° 坂で 2 輪保持に必要なトルクは 1050*g*sin(5.7°)*0.293/2 ≈ 150 N*m。
@export var parking_brake_max_torque_nm: float = 1400.0
@export var park_lock_max_torque_nm: float = 2200.0
## 接地面の接線剛性 [N/m]。坂の単輪 510 N を約 2 mm で支持（推定 180–350 kN/m）
@export var static_hold_stiffness_n_per_m: float = 260000.0
## 臨界減衰基準 c = 2ζ√(km)（調整 1.0–1.3）
@export var static_hold_damping_ratio: float = 1.0
## アンカー捕捉速度 [m/s]（既存低速保持に合わせ 0.2–0.4）
@export var static_hold_engage_speed_mps: float = 0.35
## 接地ゴムの最大弾性変位 [m]（摩擦飽和まで約 1 cm、調整 0.01–0.025）
@export var static_hold_max_disp_m: float = 0.02

@export_group("Speed Sensitive Ackermann Steering")
## 等価単輪の低速最大舵角 [deg]（30–38°）。外側前輪の軌跡半径はトレッドも含む。
@export var max_steer_angle_deg: float = 34.0
## 理想アッカーマンへの補間率 [無次元]（乗用車推定 0.7–1.0）
@export var ackermann_factor: float = 0.85
## 設計横加速度 [m/s^2]（乾燥路 6–8）、高速でも残す操舵余裕 [deg]（2–3）
@export var target_max_lat_accel_mps2: float = 7.8
@export var min_high_speed_steer_deg: float = 2.5
## 中立から最大舵まで約 0.23 s、復元約 0.16 s（各 ±25%）[rad/s]
@export var steer_rate_rad_s: float = 2.6
@export var steer_return_rate_rad_s: float = 3.8


func _load_ratio(normal_load_n: float) -> float:
	var delta_n := maxf(normal_load_n, 0.0) - maxf(reference_load_n, 0.0)
	return maxf(clampf(min_mu_ratio, 0.0, 1.0), 1.0 - maxf(load_sensitivity_coeff, 0.0) * delta_n)


func get_effective_mu_long(normal_load_n: float) -> float:
	return maxf(peak_mu_long, 0.0) * _load_ratio(normal_load_n)


func get_effective_mu_lat(normal_load_n: float) -> float:
	return maxf(peak_mu_lat, 0.0) * _load_ratio(normal_load_n)


func get_service_brake_torque_nm(is_front: bool, brake_input: float) -> float:
	var capacity := front_max_brake_torque_nm if is_front else rear_max_brake_torque_nm
	return maxf(capacity, 0.0) * clampf(brake_input, 0.0, 1.0)


func get_peak_slip_angle_rad() -> float:
	return deg_to_rad(maxf(peak_slip_angle_deg, 0.000001))


func get_max_steer_angle_rad() -> float:
	return deg_to_rad(clampf(max_steer_angle_deg, 0.0, 89.0))


func get_min_high_speed_steer_rad() -> float:
	var limit: float = get_max_steer_angle_rad()
	return clampf(deg_to_rad(maxf(min_high_speed_steer_deg, 0.0)), 0.0, limit)


func compute_speed_sensitive_max_steer_rad(speed_mps: float, wheelbase_m: float) -> float:
	var limit := get_max_steer_angle_rad()
	if is_zero_approx(speed_mps):
		return limit
	var angle := atan2(maxf(target_max_lat_accel_mps2, 0.0) * maxf(wheelbase_m, 0.0), speed_mps * speed_mps)
	return clampf(angle, get_min_high_speed_steer_rad(), limit)


func compute_ackermann_angles_rad(center_steer_rad: float, wheelbase_m: float, track_front_m: float) -> Vector2:
	var parallel := Vector2.ONE * center_steer_rad
	if is_zero_approx(center_steer_rad) or wheelbase_m <= 0.0:
		return parallel
	var radius := wheelbase_m / tan(absf(center_steer_rad))
	var half_track := maxf(track_front_m, 0.0) * 0.5
	var inner := atan2(wheelbase_m, radius - half_track)
	var outer := atan2(wheelbase_m, radius + half_track)
	var ideal := Vector2(inner, outer) if center_steer_rad > 0.0 else Vector2(-outer, -inner)
	return parallel.lerp(ideal, clampf(ackermann_factor, 0.0, 1.0))
