class_name VehicleLightProfile
extends Resource
## 車種別の灯火類配置・発光色・発光強度・点滅周期プロファイル。
## すべての灯火（ヘッドライトの SpotLight3D 2灯を除く）は発光マテリアルで表現する。

@export var profile_id: String = "kaze_compact_1_3"

@export_group("Tail & Brake Lamps")
@export var tail_light_left_position: Vector3 = Vector3(0.56, 0.64, -1.98)
@export var tail_light_right_position: Vector3 = Vector3(-0.56, 0.64, -1.98)
@export var tail_light_size: Vector3 = Vector3(0.28, 0.09, 0.08)

@export var brake_light_left_position: Vector3 = Vector3(0.56, 0.78, -1.98)
@export var brake_light_right_position: Vector3 = Vector3(-0.56, 0.78, -1.98)
@export var brake_light_size: Vector3 = Vector3(0.28, 0.10, 0.08)

@export var has_high_mount_stop_lamp: bool = true
@export var high_mount_stop_position: Vector3 = Vector3(0.0, 1.44, -1.22)
@export var high_mount_stop_size: Vector3 = Vector3(0.36, 0.05, 0.06)

@export_group("Blinkers & Reverse Lamp")
@export var rear_blinker_left_position: Vector3 = Vector3(0.64, 0.53, -1.98)
@export var rear_blinker_right_position: Vector3 = Vector3(-0.64, 0.53, -1.98)
@export var rear_blinker_size: Vector3 = Vector3(0.20, 0.08, 0.08)

@export var front_blinker_left_position: Vector3 = Vector3(0.68, 0.54, 1.98)
@export var front_blinker_right_position: Vector3 = Vector3(-0.68, 0.54, 1.98)
@export var front_blinker_size: Vector3 = Vector3(0.18, 0.08, 0.08)

## 将来拡張用ミラーウインカー座標配列（空の場合は生成しない）
@export var mirror_blinker_left_positions: PackedVector3Array = PackedVector3Array()
@export var mirror_blinker_right_positions: PackedVector3Array = PackedVector3Array()
@export var mirror_blinker_size: Vector3 = Vector3(0.04, 0.03, 0.08)

@export var reverse_light_position: Vector3 = Vector3(0.0, 0.56, -1.98)
@export var reverse_light_size: Vector3 = Vector3(0.24, 0.10, 0.08)

@export_group("Emission Colors & Energies")
@export var headlight_color: Color = Color(1.0, 0.96, 0.84)
@export var tail_color: Color = Color(0.95, 0.08, 0.06)
@export var brake_color: Color = Color(1.0, 0.12, 0.08)
@export var high_mount_color: Color = Color(1.0, 0.10, 0.06)
@export var blinker_color: Color = Color(1.0, 0.58, 0.04)
@export var reverse_color: Color = Color(1.0, 1.0, 0.95)

@export var headlight_energy: float = 3.2
@export var tail_energy: float = 1.6
@export var brake_energy: float = 2.8
@export var high_mount_energy: float = 3.0
@export var blinker_energy: float = 2.6
@export var reverse_energy: float = 2.0

@export_group("Blinker Timing")
## 実車準拠 約80回/分（0.75秒周期）、点灯デューティ 0.5
@export var blinker_cycle_sec: float = 0.75
@export var blinker_duty_ratio: float = 0.5
