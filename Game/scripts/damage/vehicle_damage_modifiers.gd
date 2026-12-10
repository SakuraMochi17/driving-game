class_name VehicleDamageModifiers
extends RefCounted
## VehicleDamageState から 1 回だけ算出する物理係数（DAMAGE_SYSTEM.md §3.2）。
## 健全度 100% ではすべて厳密に 1.0 / 0.0 になり、v0.0.8 と同じ物理になる。
## 下限値（例: engine_torque_scale >= 0.25）は数値安定のためのもので、
## 走行不能（engine_operable / drive_operable = false）とは別に判定する。

var engine_torque_scale: float = 1.0
var drivetrain_efficiency_scale: float = 1.0
var engine_operable: bool = true
var drive_operable: bool = true
var steer_rate_scale: float = 1.0
var max_steer_scale: float = 1.0
var steer_pull_rad: float = 0.0
var spring_scale: float = 1.0
var damper_scale: float = 1.0
var brake_torque_scale: float = 1.0
var aero_drag_scale: float = 1.0
var tire_mu_scale: PackedFloat32Array = PackedFloat32Array([1.0, 1.0, 1.0, 1.0])
var tire_rr_scale: PackedFloat32Array = PackedFloat32Array([1.0, 1.0, 1.0, 1.0])
var tire_radius_offset_m: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var tire_punctured: Array[bool] = [false, false, false, false]
var broken_lamps: Dictionary = {}


## 駆動輪トルクへ掛ける倍率（動力伝達不能なら 0）。
func get_drive_torque_scale() -> float:
	if not drive_operable:
		return 0.0
	return engine_torque_scale * drivetrain_efficiency_scale


func is_identity() -> bool:
	if engine_torque_scale != 1.0 or drivetrain_efficiency_scale != 1.0 or not engine_operable or not drive_operable:
		return false
	if steer_rate_scale != 1.0 or max_steer_scale != 1.0 or steer_pull_rad != 0.0:
		return false
	if spring_scale != 1.0 or damper_scale != 1.0 or brake_torque_scale != 1.0 or aero_drag_scale != 1.0:
		return false
	for i in range(4):
		if tire_mu_scale[i] != 1.0 or tire_rr_scale[i] != 1.0 or tire_radius_offset_m[i] != 0.0:
			return false
	return broken_lamps.is_empty()


## すべての係数が有限で安全範囲にあるか（テスト・ガード用）。
func is_finite_and_bounded() -> bool:
	var vals: Array[float] = [engine_torque_scale, drivetrain_efficiency_scale, steer_rate_scale, max_steer_scale, steer_pull_rad, spring_scale, damper_scale, brake_torque_scale, aero_drag_scale]
	for v in vals:
		if not is_finite(v):
			return false
	if engine_torque_scale < 0.25 or drivetrain_efficiency_scale < 0.30 or steer_rate_scale < 0.35 or max_steer_scale < 0.55:
		return false
	if spring_scale < 0.55 or damper_scale < 0.35 or brake_torque_scale < 0.25 or aero_drag_scale > 1.35 + 0.0001:
		return false
	for i in range(4):
		if not is_finite(tire_mu_scale[i]) or tire_mu_scale[i] < 0.30 or not is_finite(tire_rr_scale[i]) or tire_rr_scale[i] > 4.5 + 0.0001:
			return false
		if not is_finite(tire_radius_offset_m[i]) or tire_radius_offset_m[i] < -0.05:
			return false
	return true


func to_dictionary() -> Dictionary:
	return {
		"engine_torque_scale": engine_torque_scale,
		"drivetrain_efficiency_scale": drivetrain_efficiency_scale,
		"engine_operable": engine_operable,
		"drive_operable": drive_operable,
		"steer_rate_scale": steer_rate_scale,
		"max_steer_scale": max_steer_scale,
		"steer_pull_rad": steer_pull_rad,
		"spring_scale": spring_scale,
		"damper_scale": damper_scale,
		"brake_torque_scale": brake_torque_scale,
		"aero_drag_scale": aero_drag_scale,
		"tire_mu_scale": Array(tire_mu_scale),
		"tire_rr_scale": Array(tire_rr_scale),
		"tire_radius_offset_m": Array(tire_radius_offset_m),
		"broken_lamps": broken_lamps.keys(),
	}
