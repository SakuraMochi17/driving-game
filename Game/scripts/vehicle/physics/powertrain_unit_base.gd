@abstract
class_name PowertrainUnitBase
extends RefCounted
## Phase 8-D 動力源共通契約。正の輪軸トルクは前進方向、回生電力は回収を正とする。

enum ShiftRange { P, R, N, D }

var _specs: PowertrainDrivetrainSpecs
var _wheel_radius_m: float


func configure(specs: PowertrainDrivetrainSpecs, wheel_radius_m: float) -> void:
	_specs = specs
	_wheel_radius_m = maxf(wheel_radius_m, 0.001)
	reset()


@abstract func reset() -> void
@abstract func step_powertrain(input: Dictionary) -> Dictionary
@abstract func get_telemetry() -> Dictionary


func sync_initial_state(_p_shift_range: int, _p_engine_running: bool, _drivetrain_layout_override: int = -1) -> void:
	pass


func can_shift_to_park(horizontal_speed_mps: float) -> bool:
	return _specs.can_shift_to_park(horizontal_speed_mps)
