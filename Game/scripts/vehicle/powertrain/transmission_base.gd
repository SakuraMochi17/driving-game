class_name TransmissionBase
extends RefCounted
## 変速機基底クラス
## 将来の AT / CVT / MT / 電動車減速機構（EV_REDUCTION）へ共通インターフェースで対応する。

enum ShiftPosition {
	P,
	R,
	N,
	D,
}

var specs: VehicleSpecs
var shift_position: ShiftPosition = ShiftPosition.P
var current_gear: int = 0 # 0=P/N, -1=R, 1..N=前進段
var last_shift_feedback: String = ""


func configure(vehicle_specs: VehicleSpecs) -> void:
	specs = vehicle_specs
	shift_position = ShiftPosition.P
	current_gear = 0
	last_shift_feedback = ""


func get_shift_position() -> ShiftPosition:
	return shift_position


func get_shift_position_name() -> String:
	match shift_position:
		ShiftPosition.P:
			return "P"
		ShiftPosition.R:
			return "R"
		ShiftPosition.N:
			return "N"
		ShiftPosition.D:
			return "D"
	return "P"


func get_current_gear() -> int:
	return current_gear


func get_gear_display() -> String:
	match shift_position:
		ShiftPosition.P:
			return "P"
		ShiftPosition.R:
			return "R"
		ShiftPosition.N:
			return "N"
		ShiftPosition.D:
			return "D%d" % maxi(current_gear, 1)
	return "P"


func is_parking_locked() -> bool:
	return shift_position == ShiftPosition.P


func is_drive_engaged() -> bool:
	return shift_position == ShiftPosition.D or shift_position == ShiftPosition.R


func is_reverse() -> bool:
	return shift_position == ShiftPosition.R


func get_active_gear_ratio() -> float:
	return 0.0


func request_shift_step(_direction: int, _forward_speed_mps: float, _foot_brake_pressed: bool) -> bool:
	return false


func update_gear(_delta: float, _forward_speed_mps: float, _throttle: float, _engine_rpm: float) -> void:
	pass
