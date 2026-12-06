class_name ChassisSuspensionSpecs
extends Resource
## Phase 8-B 車両シャーシ・サスペンション物理諸元（完全 SI 単位系・データ駆動）
##
## 【座標系・基準定義】
## - 車両ローカル座標: +Z = 前方、+Y = 上方、+X = 左方（Godot 標準右手系・既存車両と統一）
## - 基準原点の高さ: 1G 静止設計車高時に路面がローカル y = 0.0 m となるように定義
## - バネ上質量 m_s = total_curb_mass_kg - 2*(m_u_front + m_u_rear)
##   RigidBody3D.mass には m_s を設定し、4 輪サスペンション反力の総和 ΣF_susp = m_s * g で釣合う。
##   各輪のタイヤ接地垂直荷重は F_z,i = F_susp,i + m_u,i * g（接地時）となり、総和 ΣF_z,i = m_total * g となる。
## - スプリングプリロード δ_preload = L_free - L_max_droop (> 0):
##   1G 静止時の自由長基準総縮み δ_total = (m_s,i * g) / k_i = g / (2π f_n)^2 に対し、
##   フルリバウンド基準の静止沈み込み（ドロップ）は δ_droop = δ_total - δ_preload となる。
##   これにより乗り心地固有振動数 f_n ∈ [1.1, 1.4] Hz と静止ドロップ 45–65 mm を数式通り両立させる。
##
## 【既定値の根拠（Kaze Compact 1.3 架空諸元・2004 スズキ スイフト 1.3XG ZC11S 4AT 参考）】
## - [参考公表値基準]: 車重 ~1,020–1,050 kg、ホイールベース ~2.40 m、トレッド ~1.48 m、最低地上高 0.145 m、タイヤ 185/60R15
## - [幾何・物理計算値]: タイヤ有効転がり半径 0.293 m (0.3015 m × JATMA 0.972)、固有振動数 f_n、ダンパー係数 c = 2ζ√(k m_s,i)
## - [一般技術推定値・調整可能範囲]:
##   バネ下質量 (前 25–35 kg / 後 20–30 kg)、重心高 h_cg (0.50–0.55 m)、前後配分 (FF 58:42–62:38)、
##   固有振動数 (乗用車 1.1–1.4 Hz)、減衰比 (縮み 0.22–0.32 / 伸び 0.35–0.48)、ARB 剛性 (ロール勾配 4.0–6.5°/G)

enum DrivetrainLayout {
	FWD,
	RWD,
	AWD,
}

enum PowertrainArchitecture {
	GASOLINE,
	DIESEL,
	HEV,
	PHEV,
	BEV,
}

enum TransmissionArchitecture {
	AT,
	CVT,
	MT,
	EV_SINGLE_SPEED,
}

@export_group("Identification & Future Architecture Hooks")
@export var specs_id: String = "kaze_compact_1_3"
@export var display_name: String = "Kaze Compact 1.3 (Phase 8-B Prototype)"
## 将来 Phase 8-C/D 向け駆動方式・動力源・変速機スロット
@export var drivetrain_layout: DrivetrainLayout = DrivetrainLayout.FWD
@export var powertrain_architecture: PowertrainArchitecture = PowertrainArchitecture.GASOLINE
@export var transmission_architecture: TransmissionArchitecture = TransmissionArchitecture.AT

@export_group("Mass & Inertia (SI: kg, m, kg*m^2)")
## 車両総重量（装備重量・バネ上＋バネ下合計）[kg]
@export var total_curb_mass_kg: float = 1050.0
## 前輪 1 輪あたりのバネ下質量（タイヤ・ホイール・ハブ・ブレーキ・ナックル等）[kg] (推定範囲: 25–35 kg)
@export var unsprung_mass_front_wheel_kg: float = 30.0
## 後輪 1 輪あたりのバネ下質量 [kg] (推定範囲: 20–30 kg)
@export var unsprung_mass_rear_wheel_kg: float = 25.0
## バネ上重心位置（車両ローカル座標 m; 1G 基準車高で y=0 が路面、z=+0.24m でバネ上前後 60:40 配分）
@export var sprung_com_local_m: Vector3 = Vector3(0.0, 0.52, 0.24)
## バネ上主慣性モーメント [kg*m^2] (X=ピッチ, Y=ヨー, Z=ロール; 各軸 <= 0 時は寸法から自動算出)
@export var sprung_inertia_kg_m2: Vector3 = Vector3(1240.0, 1350.0, 290.0)
## 車体外形寸法（コリジョン・ビジュアル・慣性フォールバック算出用）[m]
@export var body_length_m: float = 3.70
@export var body_width_m: float = 1.69
@export var body_height_m: float = 1.36
@export var ground_clearance_m: float = 0.145

@export_group("Wheel & Axle Geometry (SI: m)")
## 前軸・後軸の Z 座標（+Z が前方）[m] (ホイールベース = 2.40 m)
@export var wheel_front_z_m: float = 1.20
@export var wheel_rear_z_m: float = -1.20
## 前後トレッド幅（左右ホイール中心間距離）[m]
@export var track_front_m: float = 1.48
@export var track_rear_m: float = 1.48
## タイヤ有効転がり半径 [m] (185/60R15 無負荷半径 0.3015m × JATMA 0.972 ≈ 0.293m)
@export var wheel_radius_m: float = 0.293
## タイヤ幅（ビジュアル表示用）[m]
@export var wheel_width_m: float = 0.185

@export_group("Suspension Geometry & Springs (SI: m, N/m)")
## ストラット上部マウント高さ（車両ローカル Y）[m]
## 1G 静止時に路面 y=0 となる基準関係: mount_height = wheel_radius + (max_droop_length - static_droop)
@export var mount_height_front_m: float = 0.587
@export var mount_height_rear_m: float = 0.587
## フルリバウンド（最大伸び）時のマウント〜ハブ間ストラット長 L_max_droop [m]
@export var max_droop_length_front_m: float = 0.350
@export var max_droop_length_rear_m: float = 0.350
## フルリバウンドからハードバンプまでの全サスペンションストローク [m] (推定範囲: 0.13–0.17 m)
@export var max_travel_front_m: float = 0.140
@export var max_travel_rear_m: float = 0.140
## 輪位置換算スプリングばね定数 k_i [N/m] (前 1.28 Hz / 後 1.35 Hz のフラットライド設定)
@export var spring_stiffness_front_n_per_m: float = 18240.0
@export var spring_stiffness_rear_n_per_m: float = 13530.0
## スプリング組付プリロード δ_preload = L_free - L_max_droop [m]
## 前: 151.5 mm - 95.0 mm = 56.5 mm ドロップ / 後: 136.2 mm - 80.0 mm = 56.2 mm ドロップ
@export var spring_preload_front_m: float = 0.095
@export var spring_preload_rear_m: float = 0.080

@export_group("Progressive Bump Stops (SI: m, N/m, N/m^2)")
## バンプストップ作動開始ストローク（フルリバウンド基準）[m] (110 mm 開始 → 残り 30 mm で漸進吸収)
@export var bump_stop_start_travel_front_m: float = 0.110
@export var bump_stop_start_travel_rear_m: float = 0.110
## バンプストップ線形剛性 k_bs [N/m] および二次漸進剛性 k_bs_quad [N/m^2]
@export var bump_stop_linear_stiffness_n_per_m: float = 45000.0
@export var bump_stop_quadratic_stiffness_n_per_m2: float = 2200000.0

@export_group("Asymmetric Damping (Dimensionless zeta, or SI N*s/m override)")
## 減衰比 ζ（縮み側弱め 0.25–0.30 / 伸び側強め 0.38–0.45）: c = 2 * ζ * sqrt(k_i * m_s,i)
@export var damping_ratio_compression_front: float = 0.27
@export var damping_ratio_rebound_front: float = 0.42
@export var damping_ratio_compression_rear: float = 0.27
@export var damping_ratio_rebound_rear: float = 0.42
## 任意: 明示ダンパー係数上書き [N*s/m]（0.0 以下なら上記 ζ から自動算出）
@export var damper_override_compression_front_ns_per_m: float = 0.0
@export var damper_override_rebound_front_ns_per_m: float = 0.0
@export var damper_override_compression_rear_ns_per_m: float = 0.0
@export var damper_override_rebound_rear_ns_per_m: float = 0.0

@export_group("Anti-Roll Bars (SI: N/m wheel-rate transfer)")
## アンチロールバー有効化フラグ（A/B 比較テストで OFF 切替可能）
@export var arb_enabled: bool = true
## 前軸スタビライザー輪位置換算剛性 k_arb,f [N/m] (F_arb = k_arb * (x_L - x_R))
@export var arb_stiffness_front_n_per_m: float = 8000.0
## 後軸トーションビーム相当ロール剛性 k_arb,r [N/m]
@export var arb_stiffness_rear_n_per_m: float = 3200.0

@export_group("Safety Clamps & Validation")
## 前軸バネ上荷重配分の安全クランプ下限 [無次元]
@export var front_weight_fraction_min: float = 0.15
## 前軸バネ上荷重配分の安全クランプ上限 [無次元]
@export var front_weight_fraction_max: float = 0.85
## 車体コライダー底面の最低地上高からの追加安全余白 [m]
@export var collider_bottom_margin_m: float = 0.04
## 極端な落下衝撃時のバンプストップ超過ストローク許容上限 [m]
@export var max_bottoming_overshoot_m: float = 0.08


## -----------------------------------------------------------------------------
## 物理理論値・導出パラメータ計算 API（すべて SI 単位・厳密数式）
## -----------------------------------------------------------------------------

func get_total_unsprung_mass_kg() -> float:
	return 2.0 * maxf(unsprung_mass_front_wheel_kg, 0.0) + 2.0 * maxf(unsprung_mass_rear_wheel_kg, 0.0)


func get_sprung_mass_kg() -> float:
	return maxf(total_curb_mass_kg - get_total_unsprung_mass_kg(), 100.0)


func get_wheelbase_m() -> float:
	return maxf(wheel_front_z_m - wheel_rear_z_m, 0.5)


func get_raw_front_weight_fraction() -> float:
	# モーメント釣合い（未クランプ理論値）: F_front * L = m_s * g * (z_com - z_rear)
	return (sprung_com_local_m.z - wheel_rear_z_m) / get_wheelbase_m()


func get_front_weight_fraction() -> float:
	var lo: float = clampf(minf(front_weight_fraction_min, front_weight_fraction_max), 0.01, 0.99)
	var hi: float = clampf(maxf(front_weight_fraction_min, front_weight_fraction_max), lo, 0.99)
	return clampf(get_raw_front_weight_fraction(), lo, hi)


func validate_specs(emit_warnings: bool = false) -> PackedStringArray:
	var warnings := PackedStringArray()
	if front_weight_fraction_min > front_weight_fraction_max:
		warnings.append("front_weight_fraction_min (%.3f) > front_weight_fraction_max (%.3f)" % [
			front_weight_fraction_min, front_weight_fraction_max
		])
	var raw_fw: float = get_raw_front_weight_fraction()
	var lo_fw: float = minf(front_weight_fraction_min, front_weight_fraction_max)
	var hi_fw: float = maxf(front_weight_fraction_min, front_weight_fraction_max)
	if raw_fw < lo_fw or raw_fw > hi_fw:
		warnings.append("Raw front weight fraction (%.3f) is outside safety clamp range [%.3f, %.3f]" % [
			raw_fw, lo_fw, hi_fw
		])
	if collider_bottom_margin_m < 0.0:
		warnings.append("collider_bottom_margin_m (%.4f m) must be >= 0.0" % collider_bottom_margin_m)
	if max_bottoming_overshoot_m < 0.0:
		warnings.append("max_bottoming_overshoot_m (%.4f m) must be >= 0.0" % max_bottoming_overshoot_m)
	var raw_sprung_kg: float = total_curb_mass_kg - get_total_unsprung_mass_kg()
	if raw_sprung_kg < 100.0:
		warnings.append("Sprung mass (%.1f kg) is below minimum 100.0 kg" % raw_sprung_kg)
	if wheel_front_z_m - wheel_rear_z_m < 0.5:
		warnings.append("Wheelbase (%.3f m) is below minimum 0.5 m" % (wheel_front_z_m - wheel_rear_z_m))
	if bump_stop_start_travel_front_m > max_travel_front_m:
		warnings.append("Front bump_stop_start_travel (%.3f m) exceeds max_travel_front_m (%.3f m)" % [
			bump_stop_start_travel_front_m, max_travel_front_m
		])
	if bump_stop_start_travel_rear_m > max_travel_rear_m:
		warnings.append("Rear bump_stop_start_travel (%.3f m) exceeds max_travel_rear_m (%.3f m)" % [
			bump_stop_start_travel_rear_m, max_travel_rear_m
		])
	if emit_warnings:
		for msg in warnings:
			push_warning("ChassisSuspensionSpecs[%s]: %s" % [specs_id, msg])
	return warnings


func get_rear_weight_fraction() -> float:
	return 1.0 - get_front_weight_fraction()


func get_front_corner_sprung_mass_kg() -> float:
	return get_sprung_mass_kg() * get_front_weight_fraction() * 0.5


func get_rear_corner_sprung_mass_kg() -> float:
	return get_sprung_mass_kg() * get_rear_weight_fraction() * 0.5


func get_front_spring_free_length_m() -> float:
	return max_droop_length_front_m + maxf(spring_preload_front_m, 0.0)


func get_rear_spring_free_length_m() -> float:
	return max_droop_length_rear_m + maxf(spring_preload_rear_m, 0.0)


func get_front_natural_frequency_hz() -> float:
	var m_sf: float = maxf(get_front_corner_sprung_mass_kg(), 1.0)
	return sqrt(maxf(spring_stiffness_front_n_per_m, 1.0) / m_sf) / TAU


func get_rear_natural_frequency_hz() -> float:
	var m_sr: float = maxf(get_rear_corner_sprung_mass_kg(), 1.0)
	return sqrt(maxf(spring_stiffness_rear_n_per_m, 1.0) / m_sr) / TAU


func get_theoretical_free_compression_front_m(gravity_mps2: float = 9.8) -> float:
	return (get_front_corner_sprung_mass_kg() * gravity_mps2) / maxf(spring_stiffness_front_n_per_m, 1.0)


func get_theoretical_free_compression_rear_m(gravity_mps2: float = 9.8) -> float:
	return (get_rear_corner_sprung_mass_kg() * gravity_mps2) / maxf(spring_stiffness_rear_n_per_m, 1.0)


func get_theoretical_static_droop_front_m(gravity_mps2: float = 9.8) -> float:
	return get_theoretical_free_compression_front_m(gravity_mps2) - maxf(spring_preload_front_m, 0.0)


func get_theoretical_static_droop_rear_m(gravity_mps2: float = 9.8) -> float:
	return get_theoretical_free_compression_rear_m(gravity_mps2) - maxf(spring_preload_rear_m, 0.0)


func get_damper_compression_ns_per_m(is_front: bool) -> float:
	if is_front:
		if damper_override_compression_front_ns_per_m > 0.0:
			return damper_override_compression_front_ns_per_m
		return 2.0 * maxf(damping_ratio_compression_front, 0.0) * sqrt(maxf(spring_stiffness_front_n_per_m, 1.0) * maxf(get_front_corner_sprung_mass_kg(), 1.0))
	if damper_override_compression_rear_ns_per_m > 0.0:
		return damper_override_compression_rear_ns_per_m
	return 2.0 * maxf(damping_ratio_compression_rear, 0.0) * sqrt(maxf(spring_stiffness_rear_n_per_m, 1.0) * maxf(get_rear_corner_sprung_mass_kg(), 1.0))


func get_damper_rebound_ns_per_m(is_front: bool) -> float:
	if is_front:
		if damper_override_rebound_front_ns_per_m > 0.0:
			return damper_override_rebound_front_ns_per_m
		return 2.0 * maxf(damping_ratio_rebound_front, 0.0) * sqrt(maxf(spring_stiffness_front_n_per_m, 1.0) * maxf(get_front_corner_sprung_mass_kg(), 1.0))
	if damper_override_rebound_rear_ns_per_m > 0.0:
		return damper_override_rebound_rear_ns_per_m
	return 2.0 * maxf(damping_ratio_rebound_rear, 0.0) * sqrt(maxf(spring_stiffness_rear_n_per_m, 1.0) * maxf(get_rear_corner_sprung_mass_kg(), 1.0))


func get_theoretical_roll_stiffness_nm_per_rad(include_arb: bool = true) -> float:
	var k_springs: float = 0.5 * spring_stiffness_front_n_per_m * track_front_m * track_front_m + 0.5 * spring_stiffness_rear_n_per_m * track_rear_m * track_rear_m
	if not include_arb:
		return k_springs
	var k_arb: float = arb_stiffness_front_n_per_m * track_front_m * track_front_m + arb_stiffness_rear_n_per_m * track_rear_m * track_rear_m
	return k_springs + k_arb


func get_theoretical_roll_gradient_rad_per_g(include_arb: bool = true, gravity_mps2: float = 9.8) -> float:
	var m_s: float = get_sprung_mass_kg()
	var h_cg: float = maxf(sprung_com_local_m.y, 0.01)
	var m_1g: float = m_s * gravity_mps2 * h_cg
	var k_phi: float = get_theoretical_roll_stiffness_nm_per_rad(include_arb)
	var denom: float = maxf(k_phi - m_1g, 1.0)
	return m_1g / denom


func get_theoretical_roll_gradient_deg_per_g(include_arb: bool = true, gravity_mps2: float = 9.8) -> float:
	return rad_to_deg(get_theoretical_roll_gradient_rad_per_g(include_arb, gravity_mps2))


func get_theoretical_pitch_stiffness_nm_per_rad() -> float:
	var a_f: float = wheel_front_z_m - sprung_com_local_m.z
	var a_r: float = sprung_com_local_m.z - wheel_rear_z_m
	return 2.0 * spring_stiffness_front_n_per_m * a_f * a_f + 2.0 * spring_stiffness_rear_n_per_m * a_r * a_r


func get_theoretical_pitch_gradient_rad_per_g(gravity_mps2: float = 9.8) -> float:
	var m_s: float = get_sprung_mass_kg()
	var h_cg: float = maxf(sprung_com_local_m.y, 0.01)
	var m_1g: float = m_s * gravity_mps2 * h_cg
	var k_theta: float = get_theoretical_pitch_stiffness_nm_per_rad()
	var denom: float = maxf(k_theta - m_1g, 1.0)
	return m_1g / denom


func get_theoretical_pitch_gradient_deg_per_g(gravity_mps2: float = 9.8) -> float:
	return rad_to_deg(get_theoretical_pitch_gradient_rad_per_g(gravity_mps2))


func get_effective_inertia_kg_m2() -> Vector3:
	var m_s: float = get_sprung_mass_kg()
	var box_ix: float = (m_s / 12.0) * (body_height_m * body_height_m + body_length_m * body_length_m)
	var box_iy: float = (m_s / 12.0) * (body_width_m * body_width_m + body_length_m * body_length_m)
	var box_iz: float = (m_s / 12.0) * (body_width_m * body_width_m + body_height_m * body_height_m)
	return Vector3(
		sprung_inertia_kg_m2.x if sprung_inertia_kg_m2.x > 0.0 else box_ix,
		sprung_inertia_kg_m2.y if sprung_inertia_kg_m2.y > 0.0 else box_iy,
		sprung_inertia_kg_m2.z if sprung_inertia_kg_m2.z > 0.0 else box_iz
	)
