class_name VehicleSpecs
extends Resource
## 車両諸元データ（v0.0.2: 車種ごとの加速・操舵・ロール特性をデータ駆動で管理）
## 実装済みの物理計算に使用する項目と、将来フェーズ用のデータ項目を明示的に分離する。

enum DrivetrainType {
	FWD,
	RWD,
	AWD,
}

enum PowertrainType {
	GASOLINE,
	HEV,
	PHEV,
	BEV,
}

@export_group("Identification")
@export var vehicle_id: String = "compact_gasoline_01"
@export var display_name: String = "Kaze Compact 1.3 (Prototype)"

## -----------------------------------------------------------------------------
## 物理計算で使用する項目（v0.0.2 実装済み）
## -----------------------------------------------------------------------------
@export_group("Active Physics Parameters (Used in v0.0.2)")
## 車両重量 (kg)
@export var mass_kg: float = 1050.0
## 最大出力 (kW) — 高速域の出力上限カーブ算出に使用
@export var max_power_kw: float = 74.0
## 最大トルク (N・m) — 発進・加速時の駆動力算出に使用
@export var max_torque_nm: float = 136.0
## 駆動方式 (FWD / RWD / AWD) — 駆動輪の割り当てに使用
@export var drivetrain: DrivetrainType = DrivetrainType.FWD
## 最大操舵角 (deg) — 低速時の前輪ステアリング上限に使用
@export var max_steer_angle_deg: float = 32.0
## 前進最高速度の目安 (km/h)
@export var max_speed_kmh: float = 145.0
## 後退最高速度の目安 (km/h)
@export var max_reverse_speed_kmh: float = 35.0
## VehicleBody3D.engine_force への換算係数（将来の車種差調整用）
@export var torque_to_engine_force: float = 22.0
## 通常ブレーキ力
@export var max_brake_force: float = 48.0
## パーキングブレーキ力
@export var handbrake_force: float = 95.0
## ステアリング応答速度 (rad/s)
@export var steer_speed_rad: float = 3.2
## タイヤ半径 (m)
@export var wheel_radius_m: float = 0.31

@export_group("Stability & Anti-Roll Parameters (Used in v0.0.2)")
## 高速域の最小舵角倍率（0〜20km/h は 1.0 を維持し、中高速域で横転しにくい舵角へ滑らかに減衰）
@export var high_speed_steer_min_factor: float = 0.22
## 舵角減衰が最大に達する基準速度 (km/h)
@export var steer_attenuation_max_speed_kmh: float = 110.0
## アンチロールバー復元剛性（N・m / rad 相当、車体の自然なロールは残しつつ過度な傾きを抑える）
@export var anti_roll_stiffness: float = 2800.0
## ロール角速度ダンピング（N・m / (rad/s) 相当、左右連続操舵時の揺り返しを抑制）
@export var anti_roll_damping: float = 900.0

## -----------------------------------------------------------------------------
## 将来用データ項目（v0.0.2 の物理計算では未使用・次フェーズ以降で接続）
## -----------------------------------------------------------------------------
@export_group("Future System Parameters (Unused in v0.0.2)")
## パワートレイン種別（将来のガソリン / HEV / PHEV / BEV 拡張用）
@export var powertrain_type: PowertrainType = PowertrainType.GASOLINE
## 燃料タンク容量 (L)
@export var fuel_tank_capacity_l: float = 40.0
## 基準燃費 (km/L)
@export var base_fuel_economy_km_per_l: float = 18.5
## バッテリー容量 (kWh) — 将来 HEV / PHEV / BEV 用
@export var battery_capacity_kwh: float = 0.0
## 基準電費 (km/kWh) — 将来 PHEV / BEV 用
@export var base_electric_economy_km_per_kwh: float = 0.0


func get_max_steer_rad() -> float:
	return deg_to_rad(max_steer_angle_deg)


func get_speed_steer_factor(speed_kmh: float) -> float:
	# 低速域（0〜18 km/h）は v0.0.1 の操作感を維持し、中高速域で滑らかに舵角を絞る
	if speed_kmh <= 18.0:
		return 1.0
	var t: float = clampf((speed_kmh - 18.0) / maxf(steer_attenuation_max_speed_kmh - 18.0, 1.0), 0.0, 1.0)
	# 二次カーブで中速域から効かせ、高速域の急操舵による過度な横Gを防止する
	var eased_t: float = 1.0 - (1.0 - t) * (1.0 - t)
	return lerpf(1.0, high_speed_steer_min_factor, eased_t)


func compute_drive_force(throttle: float, current_speed_mps: float, is_reverse: bool) -> float:
	var clamped_throttle: float = clampf(throttle, 0.0, 1.0)
	if clamped_throttle <= 0.001:
		return 0.0

	var speed_limit_mps: float = (max_reverse_speed_kmh if is_reverse else max_speed_kmh) / 3.6
	var abs_speed: float = absf(current_speed_mps)
	if abs_speed >= speed_limit_mps:
		return 0.0

	# 低速域は最大トルクベース、中高速域は最大出力(P = F * v)と最高速制限で滑らかに減衰させる
	var torque_force: float = max_torque_nm * torque_to_engine_force
	var power_limit_factor: float = 1.0
	if abs_speed > 8.0:
		var power_based_force: float = (max_power_kw * 1000.0) / abs_speed
		power_limit_factor = clampf(power_based_force / maxf(torque_force, 1.0), 0.25, 1.0)

	var speed_fade: float = clampf(1.0 - (abs_speed / speed_limit_mps) * 0.65, 0.15, 1.0)
	var base_force: float = torque_force * power_limit_factor * speed_fade
	if is_reverse:
		base_force *= 0.65

	return base_force * clamped_throttle
