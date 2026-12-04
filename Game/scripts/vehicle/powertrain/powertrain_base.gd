class_name PowertrainBase
extends RefCounted
## パワートレイン基底クラス
## 将来のガソリン / ディーゼル / HEV / シリーズ式ハイブリッド / PHEV / BEV へ
## 共通インターフェースで差し替えられるよう最小限の責務を定義する。

enum IgnitionState {
	OFF,
	STARTING,
	RUNNING,
}

var specs: VehicleSpecs
var ignition_state: IgnitionState = IgnitionState.OFF
var current_rpm: float = 0.0
var throttle_position: float = 0.0
var engine_load: float = 0.0
var output_torque_nm: float = 0.0
var engine_brake_torque_nm: float = 0.0
var is_rev_limited: bool = false


func configure(vehicle_specs: VehicleSpecs) -> void:
	specs = vehicle_specs


func request_ignition_toggle() -> void:
	if ignition_state == IgnitionState.OFF:
		start_engine()
	else:
		stop_engine()


func start_engine() -> void:
	ignition_state = IgnitionState.RUNNING


func stop_engine() -> void:
	ignition_state = IgnitionState.OFF
	output_torque_nm = 0.0
	engine_brake_torque_nm = 0.0
	engine_load = 0.0
	is_rev_limited = false


func is_running() -> bool:
	return ignition_state == IgnitionState.RUNNING


func is_starting() -> bool:
	return ignition_state == IgnitionState.STARTING


func get_ignition_state_name() -> String:
	match ignition_state:
		IgnitionState.OFF:
			return "OFF"
		IgnitionState.STARTING:
			return "STARTING"
		IgnitionState.RUNNING:
			return "ON"
	return "OFF"


func step(_delta: float, _throttle: float, _wheel_rpm: float, _drive_engaged: bool, _gear_ratio: float, _final_drive: float) -> void:
	pass


func get_rpm() -> float:
	return current_rpm


func get_load() -> float:
	return engine_load


func get_output_torque_nm() -> float:
	return output_torque_nm


func get_engine_brake_torque_nm() -> float:
	return engine_brake_torque_nm


func is_engine_braking() -> bool:
	return ignition_state == IgnitionState.RUNNING and engine_brake_torque_nm > 0.01
