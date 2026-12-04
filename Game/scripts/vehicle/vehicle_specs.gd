class_name VehicleSpecs
extends Resource
## 車両諸元データ（v0.0.6: パワートレイン・AT制御・燃料系・穏やかなエンブレ調整対応）
## 実装済みの物理計算に使用する項目と、将来フェーズ用のデータ項目を明示的に分離する。

enum DrivetrainType {
	FWD,
	RWD,
	AWD,
}

## 将来対応予定の動力源種別（v0.0.4 では GASOLINE を実装）
enum PowertrainType {
	GASOLINE,
	DIESEL,
	HEV,
	SERIES_HEV,
	PHEV,
	BEV,
}

## 将来対応予定の変速機種別（v0.0.4 では AT を実装）
enum TransmissionType {
	AT,
	CVT,
	MT,
	EV_REDUCTION,
}

@export_group("Identification")
@export var vehicle_id: String = "compact_gasoline_01"
@export var display_name: String = "Kaze Compact 1.3 (Prototype)"

## -----------------------------------------------------------------------------
## 物理計算で使用する項目（v0.0.4 実装済み）
## -----------------------------------------------------------------------------
@export_group("Active Chassis & Handling Parameters")
## 車両重量 (kg)
@export var mass_kg: float = 1050.0
## 最大出力 (kW)
@export var max_power_kw: float = 74.0
## 最大トルク (N・m)
@export var max_torque_nm: float = 136.0
## 駆動方式 (FWD / RWD / AWD)
@export var drivetrain: DrivetrainType = DrivetrainType.FWD
## 最大操舵角 (deg)
@export var max_steer_angle_deg: float = 32.0
## 前進最高速度の目安 (km/h)
@export var max_speed_kmh: float = 145.0
## 後退最高速度の目安 (km/h)
@export var max_reverse_speed_kmh: float = 35.0
## 通常フットブレーキ力
@export var max_brake_force: float = 48.0
## パーキングブレーキ力（Space、独立系統）
@export var handbrake_force: float = 95.0
## パーキングロック力（Pレンジ固定、パーキングブレーキとは独立）
@export var parking_lock_force: float = 115.0
## ステアリング応答速度 (rad/s)
@export var steer_speed_rad: float = 3.2
## タイヤ半径 (m)
@export var wheel_radius_m: float = 0.31

@export_group("Stability & Anti-Roll Parameters")
## 高速域の最小舵角倍率
@export var high_speed_steer_min_factor: float = 0.22
## 舵角減衰が最大に達する基準速度 (km/h)
@export var steer_attenuation_max_speed_kmh: float = 110.0
## アンチロールバー復元剛性
@export var anti_roll_stiffness: float = 2800.0
## ロール角速度ダンピング
@export var anti_roll_damping: float = 900.0

@export_group("Active Powertrain & Gasoline Engine Parameters (v0.0.4)")
## パワートレイン種別（v0.0.4 では GASOLINE を実装）
@export var powertrain_type: PowertrainType = PowertrainType.GASOLINE
## アイドリング回転数 (rpm)
@export var idle_rpm: float = 750.0
## レッドゾーン開始回転数 (rpm)
@export var redline_rpm: float = 6500.0
## レブリミット回転数 (rpm)
@export var rev_limit_rpm: float = 6800.0
## 最大トルク発生回転数 (rpm)
@export var peak_torque_rpm: float = 4200.0
## 始動クランキング所要時間 (s)
@export var starter_duration_sec: float = 0.40
## 駆動トルクから VehicleBody3D.engine_force への換算係数（v0.0.3〜v0.0.4 の 2.0s 約35km/h 加速感と整合）
@export var drivetrain_force_scale: float = 0.50
## エンジンブレーキ制動係数（v0.0.6: 60km/h→5秒間で 48〜50 km/h 付近の穏やかな減速へ調整）
@export var engine_brake_force_scale: float = 0.17
## 車体の転がり抵抗相当ダンピング（Godot 既定 linear_damp=0.1 の過剰減衰を置き換え、4速巡航を可能にする）
@export var rolling_linear_damp: float = 0.018
## 簡易空気抵抗係数 (0.5 * rho * Cd * A 相当, N / (m/s)^2)
@export var aero_drag_coeff: float = 0.35

@export_group("Active Automatic Transmission Parameters (v0.0.4)")
## 変速機種別（v0.0.4 では AT を実装）
@export var transmission_type: TransmissionType = TransmissionType.AT
## 前進ギア比（1速〜4速）
@export var at_gear_ratios: PackedFloat32Array = PackedFloat32Array([3.45, 2.02, 1.36, 0.94])
## 後退ギア比
@export var reverse_gear_ratio: float = 3.15
## ファイナルギア比
@export var final_drive_ratio: float = 4.10
## クリープ目標速度 (km/h)
@export var creep_target_speed_kmh: float = 7.0
## クリープ駆動力 (VehicleBody3D.engine_force 相当)
@export var creep_force: float = 460.0

@export_group("Audio Profile Parameters (v0.0.4)")
## 将来的に車種・動力源ごとにサウンドを差し替えるためのプロファイル識別子
@export var sound_profile_id: String = "compact_gasoline_i4"
## 気筒数相当の燃焼パルス係数（直列4気筒 4ストローク = 2.0 爆発/回転）
@export var engine_firing_order_multiplier: float = 2.0
## エンジン音の音量倍率
@export var engine_volume_scale: float = 1.0

@export_group("Active Fuel System Parameters (v0.0.5)")
## 燃料タンク容量 (L)
@export var fuel_tank_capacity_l: float = 40.0
## 基準燃費 (km/L)
@export var base_fuel_economy_km_per_l: float = 18.5
## アイドリング時基準燃料消費 (L/h)
@export var idle_fuel_consumption_l_per_h: float = 0.70
## エンジンブレーキ燃料カット有効下限回転数 (rpm)
@export var fuel_cut_min_rpm: float = 1400.0
## 燃料残量低下警告しきい値（割合 0..1）
@export var low_fuel_warning_ratio: float = 0.15
## 燃料残量低下警告しきい値（残量 L）
@export var low_fuel_warning_l: float = 6.0

## -----------------------------------------------------------------------------
## 将来用データ項目（v0.0.5 の物理計算では未使用・次フェーズ以降で接続）
## -----------------------------------------------------------------------------
@export_group("Future Electrification Parameters (Unused in v0.0.5)")
## バッテリー容量 (kWh) — 将来 HEV / SERIES_HEV / PHEV / BEV 用
@export var battery_capacity_kwh: float = 0.0
## 基準電費 (km/kWh) — 将来 PHEV / BEV 用
@export var base_electric_economy_km_per_kwh: float = 0.0


func get_max_steer_rad() -> float:
	return deg_to_rad(max_steer_angle_deg)


func get_speed_steer_factor(speed_kmh: float) -> float:
	if speed_kmh <= 18.0:
		return 1.0
	var t: float = clampf((speed_kmh - 18.0) / maxf(steer_attenuation_max_speed_kmh - 18.0, 1.0), 0.0, 1.0)
	var eased_t: float = 1.0 - (1.0 - t) * (1.0 - t)
	return lerpf(1.0, high_speed_steer_min_factor, eased_t)
