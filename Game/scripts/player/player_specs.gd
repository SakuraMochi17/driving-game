class_name PlayerSpecs
extends Resource
## 徒歩プレイヤーの基準パラメータ（Phase 9-B）
## - reference_mass_kg (65kg) は将来の事故・衝突計算用基準値であり、
##   CharacterBody3D の物理剛体質量としては使用しない。

@export_group("Physical Dimensions & Reference")
## 身長 (m)
@export var height_m: float = 1.70
## カプセル衝突半径 (m)
@export var collision_radius_m: float = 0.28
## 一人称視点の目線高さ (m)
@export var eye_height_m: float = 1.56
## 将来の事故・衝突計算用基準体重 (kg)。CharacterBody3D の剛体質量ではない。
@export var reference_mass_kg: float = 65.0
## 最大 HP（Phase 9-E 以降の基準値）
@export var max_hp: int = 100

@export_group("Locomotion & Terrain")
## 歩行速度 (m/s; 4.5 km/h = 1.25 m/s)
@export var walk_speed_mps: float = 1.25
## 走行速度 (m/s; 12.0 km/h = 3.333... m/s)
@export var run_speed_mps: float = 3.333
## 地上加速度 (m/s^2)
@export var ground_accel_mps2: float = 16.0
## 地上減速度 (m/s^2)
@export var ground_decel_mps2: float = 22.0
## 空中操作倍率 (0..1)
@export var air_control_ratio: float = 0.25
## ジャンプ目標高さ (m)
@export var jump_height_m: float = 0.40
## 重力加速度 (m/s^2)
@export var gravity_mps2: float = 9.8
## 最大歩行可能斜度 (deg)
@export var max_floor_angle_deg: float = 46.0
## 坂道接地スナップ長 (m)
@export var floor_snap_length_m: float = 0.20
## 小段差の自動乗り越え上限高さ (m)
@export var step_assist_height_m: float = 0.22

@export_group("Camera & Look Input")
## 三人称追従カメラの標準距離 (m)
@export var third_person_distance_m: float = 2.8
## 三人称カメラ注視点高さ (m)
@export var third_person_height_m: float = 1.52
## SpringArm3D 衝突余白 (m)
@export var third_person_spring_margin_m: float = 0.20
## 一人称カメラ FOV (deg)
@export var first_person_fov: float = 74.0
## 三人称カメラ FOV (deg)
@export var third_person_fov: float = 70.0
## マウス視点感度 (rad/px)
@export var mouse_sensitivity: float = 0.0022
## ゲームパッド右スティック視点回転速度 (rad/s)
@export var gamepad_look_speed_rad_s: float = 2.4
## 移動スティックデッドゾーン
@export var move_stick_deadzone: float = 0.15
## 視点スティックデッドゾーン
@export var look_stick_deadzone: float = 0.15
## 上下見回しピッチ制限 (deg)
@export var pitch_min_deg: float = -80.0
@export var pitch_max_deg: float = 80.0


func get_jump_velocity_mps(physics_dt: float = 1.0 / 60.0) -> float:
	var base_v: float = sqrt(2.0 * maxf(gravity_mps2, 0.1) * maxf(jump_height_m, 0.01))
	# 発進フレームは重力減算前に全速で積分するため、離散オイラー積分の +0.5*g*dt 超過分を補正し厳密に jump_height_m へ一致させる
	return maxf(base_v - 0.5 * maxf(gravity_mps2, 0.1) * maxf(physics_dt, 0.0), 0.1)


func get_pitch_min_rad() -> float:
	return deg_to_rad(clampf(pitch_min_deg, -89.0, 0.0))


func get_pitch_max_rad() -> float:
	return deg_to_rad(clampf(pitch_max_deg, 0.0, 89.0))
