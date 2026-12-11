class_name VehicleController
extends RigidBody3D
## 車両制御・ゲーム進行統合コントローラ（Phase 8-E: 新物理システム統合版）
##
## - 物理ステップ計算（4輪独立レイキャストサス・ARB・速度感応アッカーマン・TireForceModel 摩擦楕円/転がり抵抗/独立 FB/PB/P 保持・
##   GasolineAtPowertrain トルコン/4AT 双方向結合・空気抵抗・微速距離積算）は `IntegratedVehiclePhysics` へ完全分離。
## - 本クラスは公開 API 契約とゲーム進行（入力・始動/停止インターロック・クランキング遷移・シフトゲート/フィードバック・
##   実パワートレイン連動燃料消費・給油ロック・灯火・車輪/サス視覚同期・エンジン音同期・道路復帰・セーブ/ロード互換）を担う。
## - 旧 `GasolineEngine.step` および `AutomaticTransmission.update_gear` による二重駆動力・二重回転数計算は一切行わない。

signal vehicle_reset_completed
signal shift_feedback_changed(message: String)
signal headlights_changed(on: bool)
signal parking_brake_changed(engaged: bool)

## 停車判定用ヒステリシスしきい値（水平速度 m/s）
const STATIONARY_ENTER_SPEED_MPS: float = 0.18
const STATIONARY_EXIT_SPEED_MPS: float = 0.32
## エンジン始動・停止インターロックしきい値
const ENGINE_INTERLOCK_MAX_SPEED_MPS: float = 0.3
const ENGINE_START_MIN_BRAKE_INPUT: float = 0.05
## 道路復帰チェックポイント判定・1G 車高基準安全クリアランス定数（路面 y=0 で 1G 原点 y≈0.00m）
const ROAD_CHECKPOINT_MAX_TILT_DEG: float = 18.0
const ROAD_CHECKPOINT_MIN_LATERAL_MARGIN_M: float = 1.1
const ROAD_CHECKPOINT_MIN_LONGITUDINAL_MARGIN_M: float = 1.5
const ROAD_RECOVERY_CLEARANCE_Y: float = 0.015
## セーブ復元時の安全位置クランプ範囲（テストワールド 440x440m 基準・旧 v0.0.7 セーブ互換接地）
const SAFE_WORLD_HALF_EXTENT_M: float = 210.0
const SAFE_MIN_Y_M: float = 0.0
const SAFE_RESTORE_CLEARANCE_Y: float = 0.015
const SAFE_MAX_Y_M: float = 12.0

@export var specs: VehicleSpecs
@export var chassis_specs: ChassisSuspensionSpecs
@export var tire_specs: TireDynamicsSpecs
@export var powertrain_specs: PowertrainDrivetrainSpecs
@export var light_profile: VehicleLightProfile
@export var owned_vehicle_id: String = "owned_compact_01"
@export_range(1, 8) var suspension_substeps: int = 1
@export var input_handler_path: NodePath = NodePath("InputHandler")
@export var visuals_path: NodePath = NodePath("Visuals")
@export var audio_controller_path: NodePath = NodePath("AudioController")

@onready var _input_handler: VehicleInputHandler = get_node_or_null(input_handler_path) as VehicleInputHandler
@onready var _visuals: VehicleVisuals = get_node_or_null(visuals_path) as VehicleVisuals
@onready var _audio_controller: VehicleAudioController = get_node_or_null(audio_controller_path) as VehicleAudioController
@onready var _driver_seat_marker: Marker3D = get_node_or_null("DriverSeatMarker") as Marker3D
@onready var _driver_camera_rig: Node3D = get_node_or_null("DriverSeatMarker/DriverCameraRig") as Node3D
@onready var _driver_camera: Camera3D = get_node_or_null("DriverSeatMarker/DriverCameraRig/DriverCamera") as Camera3D
@onready var _follow_anchor_marker: Marker3D = get_node_or_null("FollowAnchorMarker") as Marker3D

## 旧 VehicleBody3D 互換プロパティ（外部テストのリセット・テレメトリ参照用、物理二重適用なし）
var engine_force: float = 0.0
var brake: float = 0.0
var steering: float = 0.0:
	set(value):
		steering = value
		if not _updating_compat_fields and is_zero_approx(value) and _physics != null:
			_physics.reset_steering()

## 状態参照互換アダプタ（step / update_gear は呼ばず、新物理の実状態を一方向ミラーリングする）
var powertrain: PowertrainBase
var transmission: TransmissionBase
var fuel_system: FuelSystem

var _physics: IntegratedVehiclePhysics
var _damage_mods: VehicleDamageModifiers
var _driver_restriction: int = 0
var _light_controller: VehicleLightController
var _world_builder: TestWorldBuilder
var _updating_compat_fields: bool = false
var _last_synced_at_gear: int = 0

# 始動クランキング管理（STARTING ~0.4s -> RUNNING）
var _ignition_state: PowertrainBase.IgnitionState = PowertrainBase.IgnitionState.OFF
var _starter_timer: float = 0.0
var _cranking_rpm: float = 0.0

# 道路復帰・スポーン管理
var _spawn_transform: Transform3D
var _has_safe_road_checkpoint: bool = false
var _last_safe_road_transform: Transform3D = Transform3D.IDENTITY
var _last_safe_road_segment_name: String = ""
var _last_safe_road_forward: Vector3 = Vector3(0.0, 0.0, 1.0)
var _last_reset_pos: Vector3 = Vector3.ZERO
var _last_reset_reason_key: String = ""
var _last_reset_verified_on_road: bool = false
var _last_reset_plan: Dictionary = {}
var _last_reset_from_pos: Vector3 = Vector3.ZERO

var _current_steer_rad: float = 0.0
var _last_input_state: VehicleInputState = VehicleInputState.new()

# 制動・灯火類の状態（入力 / 物理制動力 / 灯火制御を分離）
var _is_foot_braking: bool = false
var _is_assist_brake_light_requested: bool = false
var _is_reversing: bool = false
var _is_handbrake_active: bool = false
var _brake_light_on: bool = false
var _high_mount_stop_on: bool = false
var _reverse_light_on: bool = false
var _headlights_on: bool = false

# 停車判定・シフト/燃料/給油通知・メニュー入力遮断
var _is_stationary: bool = true
var _shift_feedback_message: String = ""
var _shift_feedback_key: String = ""
var _shift_feedback_timer: float = 0.0
var _is_refueling_locked: bool = false
var _is_input_blocked: bool = false


func _ready() -> void:
	if specs == null:
		specs = load("res://resources/vehicles/compact_gasoline_car.tres") as VehicleSpecs
	if specs == null:
		specs = VehicleSpecs.new()
	if chassis_specs == null:
		chassis_specs = load("res://resources/vehicles/kaze_compact_chassis_specs.tres") as ChassisSuspensionSpecs
	if chassis_specs == null:
		chassis_specs = ChassisSuspensionSpecs.new()
	if tire_specs == null:
		tire_specs = load("res://resources/vehicles/kaze_compact_tire_specs.tres") as TireDynamicsSpecs
	if tire_specs == null:
		tire_specs = TireDynamicsSpecs.new()
	if powertrain_specs == null:
		powertrain_specs = load("res://resources/vehicles/kaze_compact_powertrain_specs.tres") as PowertrainDrivetrainSpecs
	if powertrain_specs == null:
		powertrain_specs = PowertrainDrivetrainSpecs.new()

	if light_profile == null and _visuals != null and _visuals.get("light_profile") is VehicleLightProfile:
		light_profile = _visuals.get("light_profile") as VehicleLightProfile
	if light_profile == null:
		light_profile = VehicleLightProfile.new()

	_light_controller = VehicleLightController.new()
	_light_controller.configure(light_profile)

	_spawn_transform = global_transform
	_init_adapters_and_fuel()

	_physics = IntegratedVehiclePhysics.new()
	_physics.suspension_substeps = suspension_substeps
	_physics.configure(self, chassis_specs, tire_specs, powertrain_specs)
	_sync_adapters_from_physics(0.0)

	if _visuals != null:
		_visuals.setup_visuals(
			self,
			_physics.get_wheels(),
			chassis_specs.wheel_radius_m,
			light_profile
		)
		# プレイヤーの車: 自車のガラスだけを運転席カメラから隠す（他車のガラスは常に描画）
		_visuals.set_owner_view_hidden(true)
	if _audio_controller != null:
		_audio_controller.setup_audio(specs)

	_update_lights(0.0)
	_sync_visuals()


func _init_adapters_and_fuel() -> void:
	# 互換状態保持用インスタンス（step / update_gear は絶対に呼ばない）
	powertrain = GasolineEngine.new()
	powertrain.configure(specs)

	transmission = AutomaticTransmission.new()
	transmission.configure(specs)

	fuel_system = FuelSystem.new()
	fuel_system.configure(specs, FuelSystem.LoadModel.SHAFT_OUTPUT)
	_ignition_state = PowertrainBase.IgnitionState.OFF
	_starter_timer = 0.0
	_cranking_rpm = 0.0


func _unhandled_input(event: InputEvent) -> void:
	if get_tree().paused or _is_input_blocked:
		return
	if InputMap.has_action("drive_handbrake") and event.is_action_pressed("drive_handbrake", false):
		if _input_handler != null and _input_handler.consume_handbrake_mount_guard():
			return
		toggle_parking_brake()
	elif InputMap.has_action("engine_toggle") and event.is_action_pressed("engine_toggle", false):
		toggle_engine()
	elif InputMap.has_action("shift_towards_p") and event.is_action_pressed("shift_towards_p"):
		request_shift_towards_p()
	elif InputMap.has_action("shift_towards_d") and event.is_action_pressed("shift_towards_d"):
		request_shift_towards_d()
	elif InputMap.has_action("headlight_toggle") and event.is_action_pressed("headlight_toggle", false):
		toggle_headlights()
	elif InputMap.has_action("blinker_left") and event.is_action_pressed("blinker_left", false):
		toggle_left_blinker()
	elif InputMap.has_action("blinker_right") and event.is_action_pressed("blinker_right", false):
		toggle_right_blinker()
	elif InputMap.has_action("hazard_toggle") and event.is_action_pressed("hazard_toggle", false):
		toggle_hazard()


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _physics == null:
		return
	_physics.suspension_substeps = suspension_substeps
	_physics.integrate_forces(self, state)


func _physics_process(delta: float) -> void:
	if delta <= 0.0 or _physics == null:
		return

	# テストが transmission.current_gear = 1 を直接書き換えた場合（_place_vehicle 等）を検知して同期
	if transmission != null and transmission.current_gear != _last_synced_at_gear:
		if transmission.shift_position == TransmissionBase.ShiftPosition.D and transmission.current_gear >= 1:
			_physics.force_drive_gear_for_test(transmission.current_gear)

	var input_state: VehicleInputState = _sample_input(delta)
	DriverRestriction.apply_to_input(input_state, _driver_restriction, get_speed_kmh())
	_copy_last_input_state(input_state)

	_is_foot_braking = input_state.foot_brake > 0.01
	var effective_throttle: float = 0.0 if _is_refueling_locked else input_state.throttle
	if _is_refueling_locked and input_state.throttle > 0.05 and _shift_feedback_timer <= 0.0:
		_set_feedback_message("Refueling in progress: cannot drive", 1.8, "FEEDBACK_CANNOT_DRIVE_REFUELING")

	# 燃料切れチェック（始動中・稼働中なら即時停止）
	if fuel_system != null and fuel_system.is_empty() and (_ignition_state == PowertrainBase.IgnitionState.RUNNING or _ignition_state == PowertrainBase.IgnitionState.STARTING):
		_force_stop_engine_internal()
		_set_feedback_message("Fuel empty! Engine stopped", 3.5, "FEEDBACK_FUEL_EMPTY_STOPPED")

	# 始動クランキング（STARTING -> RUNNING）および物理モジュールへの制御入力供給
	_step_ignition_state(delta)
	_physics.set_refueling_park_lock_override(_is_refueling_locked)
	_physics.set_parking_brake_engaged(_is_handbrake_active)
	_physics.set_drive_controls(effective_throttle, input_state.foot_brake, input_state.steer)

	# 実物理結果からアダプタ・停車状態・チェックポイント・燃料・灯火・視覚・音声を更新
	_sync_adapters_from_physics(effective_throttle)
	_update_stationary_state(input_state)
	_update_safe_road_checkpoint()

	var step_distance_m: float = 0.0
	if _physics.is_teleport_pending():
		_physics.consume_step_distance_m()
	else:
		step_distance_m = _physics.consume_step_distance_m()

	_update_fuel_system(effective_throttle, delta, step_distance_m)
	_update_lights(delta)

	if _shift_feedback_timer > 0.0:
		_shift_feedback_timer = maxf(_shift_feedback_timer - delta, 0.0)
		if _shift_feedback_timer <= 0.0:
			_shift_feedback_message = ""
			_shift_feedback_key = ""

	_sync_visuals()

	if _audio_controller != null and powertrain != null:
		_audio_controller.update_audio(
			delta,
			powertrain.ignition_state,
			powertrain.get_rpm(),
			powertrain.get_load(),
			get_speed_kmh(),
			get_grounded_wheel_count()
		)


func _step_ignition_state(delta: float) -> void:
	match _ignition_state:
		PowertrainBase.IgnitionState.OFF:
			_cranking_rpm = move_toward(_cranking_rpm, 0.0, 2600.0 * delta)
			_physics.set_engine_running(false)
		PowertrainBase.IgnitionState.STARTING:
			_starter_timer -= delta
			_cranking_rpm = move_toward(_cranking_rpm, 320.0, 1800.0 * delta)
			_physics.set_engine_running(false)
			if _starter_timer <= 0.0:
				_ignition_state = PowertrainBase.IgnitionState.RUNNING
				_starter_timer = 0.0
				_physics.set_engine_running(true)
		PowertrainBase.IgnitionState.RUNNING:
			_physics.set_engine_running(true)
			_cranking_rpm = 0.0


func _force_stop_engine_internal() -> void:
	_ignition_state = PowertrainBase.IgnitionState.OFF
	_starter_timer = 0.0
	_cranking_rpm = 0.0
	if _physics != null:
		_physics.set_engine_running(false)
	_sync_adapters_from_physics(0.0)


func _sync_adapters_from_physics(effective_throttle: float) -> void:
	if _physics == null:
		return
	var pt_out: Dictionary = _physics.get_powertrain_telemetry()
	var shift_r: PowertrainUnitBase.ShiftRange = _physics.get_shift_range()
	var pt_gear: int = int(pt_out.get("current_gear", 0))
	_is_reversing = (shift_r == PowertrainUnitBase.ShiftRange.R)
	_current_steer_rad = _physics.get_current_center_steer_rad()

	# Transmission アダプタへの一方向ミラーリング
	if transmission != null:
		transmission.shift_position = int(shift_r) as TransmissionBase.ShiftPosition
		match shift_r:
			PowertrainUnitBase.ShiftRange.P, PowertrainUnitBase.ShiftRange.N:
				transmission.current_gear = 0
			PowertrainUnitBase.ShiftRange.R:
				transmission.current_gear = -1
			PowertrainUnitBase.ShiftRange.D:
				transmission.current_gear = maxi(pt_gear, 1)
		_last_synced_at_gear = transmission.current_gear

	# Powertrain アダプタへの一方向ミラーリング（実 GasAtPowertrain の回転数・トルク・負荷）
	if powertrain != null:
		powertrain.ignition_state = _ignition_state
		powertrain.throttle_position = clampf(effective_throttle, 0.0, 1.0)
		if _ignition_state == PowertrainBase.IgnitionState.RUNNING:
			var real_rpm: float = float(pt_out.get("engine_rpm", powertrain_specs.idle_rpm))
			var real_eng_torque: float = float(pt_out.get("engine_torque_nm", 0.0))
			var wot_nm: float = maxf(powertrain_specs.sample_wot_torque_nm(real_rpm), 1.0)
			var drive_connected: bool = (shift_r == PowertrainUnitBase.ShiftRange.D or shift_r == PowertrainUnitBase.ShiftRange.R) and not _is_refueling_locked
			powertrain.current_rpm = real_rpm
			powertrain.output_torque_nm = maxf(real_eng_torque, 0.0)
			powertrain.engine_brake_torque_nm = maxf(-real_eng_torque, 0.0)
			var torque_ratio_load: float = clampf(maxf(real_eng_torque, 0.0) / wot_nm, 0.0, 1.0)
			if not drive_connected:
				powertrain.engine_load = clampf(maxf(torque_ratio_load, effective_throttle * 0.55), 0.05, 0.75)
			else:
				powertrain.engine_load = clampf(maxf(torque_ratio_load, 0.08 + effective_throttle * 0.85 if effective_throttle > 0.01 else 0.08), 0.0, 1.0)
			powertrain.is_rev_limited = real_rpm >= powertrain_specs.rev_limit_rpm - 25.0
		elif _ignition_state == PowertrainBase.IgnitionState.STARTING:
			powertrain.current_rpm = _cranking_rpm
			powertrain.output_torque_nm = 0.0
			powertrain.engine_brake_torque_nm = 0.0
			powertrain.engine_load = 0.25
			powertrain.is_rev_limited = false
		else:
			powertrain.current_rpm = _cranking_rpm
			powertrain.output_torque_nm = 0.0
			powertrain.engine_brake_torque_nm = 0.0
			powertrain.engine_load = 0.0
			powertrain.is_rev_limited = false

	# 旧 VehicleBody3D 互換テレメトリフィールド更新
	_updating_compat_fields = true
	steering = _current_steer_rad
	var total_wheel_t: float = float(pt_out.get("total_wheel_torque_nm", 0.0))
	var wheel_r: float = maxf(chassis_specs.wheel_radius_m, 0.1)
	engine_force = (total_wheel_t / wheel_r) if (_ignition_state == PowertrainBase.IgnitionState.RUNNING and not _is_refueling_locked) else 0.0
	var compat_brake: float = 0.0
	if _is_foot_braking and specs != null:
		compat_brake = maxf(compat_brake, specs.max_brake_force * _last_input_state.foot_brake)
	if _is_handbrake_active and specs != null:
		compat_brake = maxf(compat_brake, specs.handbrake_force)
	if (is_parking_locked() or _is_refueling_locked) and specs != null:
		compat_brake = maxf(compat_brake, specs.parking_lock_force)
	brake = compat_brake
	_updating_compat_fields = false


func _sample_input(delta: float = 0.0) -> VehicleInputState:
	if _is_input_blocked:
		var blocked_state := VehicleInputState.new()
		blocked_state.handbrake = _is_handbrake_active
		blocked_state.input_device = _input_handler.get_active_input_device() if _input_handler != null else _last_input_state.input_device
		return blocked_state
	if _input_handler != null:
		var pending_hb: Variant = _input_handler.consume_pending_handbrake_override()
		if pending_hb != null:
			set_parking_brake_engaged(bool(pending_hb))
		var sampled: VehicleInputState = _input_handler.sample_input(
			delta,
			get_speed_kmh(),
			get_engine_rpm(),
			get_current_gear()
		)
		sampled.handbrake = _is_handbrake_active
		return sampled
	var fallback := VehicleInputState.new()
	fallback.handbrake = _is_handbrake_active
	return fallback


func _copy_last_input_state(src: VehicleInputState) -> void:
	_last_input_state.throttle = src.throttle
	_last_input_state.foot_brake = src.foot_brake
	_last_input_state.steer = src.steer
	_last_input_state.handbrake = _is_handbrake_active
	_last_input_state.input_device = src.input_device
	_last_input_state.keyboard_throttle_active = src.keyboard_throttle_active


func _update_fuel_system(effective_throttle: float, delta: float, step_distance_m: float) -> void:
	if fuel_system == null or powertrain == null or transmission == null:
		return

	var drive_engaged: bool = (
		transmission.is_drive_engaged()
		and _ignition_state == PowertrainBase.IgnitionState.RUNNING
		and not _is_refueling_locked
	)
	var throttle_for_fuel: float = effective_throttle
	if _physics != null and _physics.is_cruise_control_enabled() and _physics.powertrain_unit is GasolineAtPowertrain:
		throttle_for_fuel = (_physics.powertrain_unit as GasolineAtPowertrain).throttle_effective

	fuel_system.step(
		delta,
		_ignition_state,
		powertrain.get_rpm(),
		throttle_for_fuel,
		powertrain.get_load(),
		powertrain.get_output_torque_nm(),
		drive_engaged,
		get_display_speed_kmh(),
		_is_stationary,
		step_distance_m
	)

	if fuel_system.is_empty() and (_ignition_state == PowertrainBase.IgnitionState.RUNNING or _ignition_state == PowertrainBase.IgnitionState.STARTING):
		_force_stop_engine_internal()
		_set_feedback_message("Fuel empty! Engine stopped", 3.5, "FEEDBACK_FUEL_EMPTY_STOPPED")


func _update_stationary_state(input_state: VehicleInputState) -> void:
	if _physics != null and _physics.is_vehicle_holding_stationary(self):
		_is_stationary = true
		return

	var horiz_speed_mps: float = get_horizontal_speed_mps()
	var is_actively_driving: bool = (
		_ignition_state == PowertrainBase.IgnitionState.RUNNING
		and transmission != null and transmission.is_drive_engaged()
		and not _is_refueling_locked
		and not _is_handbrake_active
		and not _is_foot_braking
		and (input_state.throttle > 0.01 or horiz_speed_mps >= STATIONARY_ENTER_SPEED_MPS)
	)

	if _is_stationary:
		if horiz_speed_mps >= STATIONARY_EXIT_SPEED_MPS or (is_actively_driving and horiz_speed_mps >= STATIONARY_ENTER_SPEED_MPS):
			_is_stationary = false
	else:
		if horiz_speed_mps <= STATIONARY_ENTER_SPEED_MPS and not is_actively_driving:
			_is_stationary = true


func _update_lights(delta: float = 0.0) -> void:
	# 物理制動力と灯火制御を分離（パーキングブレーキ単独・Pレンジロックでは点灯しない）
	if _light_controller != null:
		_light_controller.step(
			delta,
			_headlights_on,
			_is_foot_braking,
			_is_assist_brake_light_requested,
			_is_reversing
		)
		var state: Dictionary = _light_controller.get_light_state()
		_brake_light_on = bool(state.get("brake_lights_on", false))
		_high_mount_stop_on = bool(state.get("high_mount_stop_on", false))
		_reverse_light_on = bool(state.get("reverse_lights_on", false))
	else:
		_brake_light_on = _is_foot_braking or _is_assist_brake_light_requested
		_high_mount_stop_on = _brake_light_on
		_reverse_light_on = _is_reversing


func _sync_visuals() -> void:
	if _visuals == null:
		return
	if _visuals.has_method("apply_light_state"):
		_visuals.call("apply_light_state", get_light_state(), _current_steer_rad)
	else:
		_visuals.update_visuals(_brake_light_on, _reverse_light_on, _current_steer_rad, _headlights_on, is_tail_lights_on())


func _update_safe_road_checkpoint() -> void:
	if _world_builder == null or (_physics != null and _physics.is_teleport_pending()):
		return
	if _is_stationary:
		return
	if get_grounded_wheel_count() < 4:
		return
	if is_rolled_over():
		return
	var tilt_deg: float = rad_to_deg(acos(clampf(get_up_alignment(), -1.0, 1.0)))
	if tilt_deg >= ROAD_CHECKPOINT_MAX_TILT_DEG:
		return

	var veh_fwd: Vector3 = get_forward_direction()
	var surface: Dictionary = _world_builder.query_road_surface(global_position, veh_fwd)
	if not bool(surface.get("on_road", false)):
		return
	if not bool(surface.get("allow_recovery", true)):
		return

	var lat_margin: float = float(surface.get("lateral_margin_m", 0.0))
	var long_margin: float = float(surface.get("longitudinal_margin_m", 0.0))
	var road_type: String = str(surface.get("road_type", ""))
	if lat_margin < ROAD_CHECKPOINT_MIN_LATERAL_MARGIN_M:
		return
	if road_type != "curve" and long_margin < ROAD_CHECKPOINT_MIN_LONGITUDINAL_MARGIN_M:
		return

	var road_center: Vector3 = surface.get("road_center", global_position)
	var road_forward: Vector3 = surface.get("road_forward", Vector3(0.0, 0.0, 1.0))
	var road_y: float = float(surface.get("road_y", 0.0))
	var lane_count: int = int(surface.get("lane_count", 1))
	var road_width: float = float(surface.get("road_width", 0.0))

	var candidate_xform: Transform3D = _build_lane_aligned_transform(
		road_center,
		road_forward,
		road_y,
		veh_fwd,
		lane_count,
		road_width
	)
	if not _world_builder.is_on_road(candidate_xform.origin):
		return

	_last_safe_road_transform = candidate_xform
	_last_safe_road_segment_name = str(surface.get("segment_name", ""))
	_last_safe_road_forward = candidate_xform.basis.z.normalized()
	_has_safe_road_checkpoint = true


func _build_lane_aligned_transform(
	road_center: Vector3,
	road_forward: Vector3,
	road_y: float,
	preferred_forward: Vector3,
	lane_count: int,
	road_width: float
) -> Transform3D:
	var horiz_road_fwd := Vector3(road_forward.x, 0.0, road_forward.z)
	if horiz_road_fwd.length_squared() < 0.0001:
		horiz_road_fwd = Vector3(0.0, 0.0, 1.0)
	else:
		horiz_road_fwd = horiz_road_fwd.normalized()

	var horiz_pref_fwd := Vector3(preferred_forward.x, 0.0, preferred_forward.z)
	if horiz_pref_fwd.length_squared() > 0.0001 and horiz_pref_fwd.normalized().dot(horiz_road_fwd) < 0.0:
		horiz_road_fwd = -horiz_road_fwd

	var target_yaw: float = atan2(horiz_road_fwd.x, horiz_road_fwd.z)
	var level_basis: Basis = Basis.from_euler(Vector3(0.0, target_yaw, 0.0)).orthonormalized()

	var target_pos := Vector3(road_center.x, road_y + ROAD_RECOVERY_CLEARANCE_Y, road_center.z)
	if lane_count >= 2 and road_width >= 8.0:
		var left_vec: Vector3 = Vector3.UP.cross(horiz_road_fwd).normalized()
		var lane_offset: float = clampf(road_width * 0.22, 1.4, 2.2)
		var lane_pos: Vector3 = target_pos + left_vec * lane_offset
		if _world_builder == null or _world_builder.is_on_road(lane_pos):
			target_pos = lane_pos

	return Transform3D(level_basis, target_pos)


## -----------------------------------------------------------------------------
## エンジン・パーキングブレーキ・シフト・灯火類・入力遮断・給油ロック操作インターフェース
## -----------------------------------------------------------------------------

func toggle_parking_brake() -> bool:
	if _is_input_blocked:
		return _is_handbrake_active
	set_parking_brake_engaged(not _is_handbrake_active)
	return _is_handbrake_active


func set_parking_brake_engaged(engaged: bool) -> void:
	var changed: bool = _is_handbrake_active != engaged
	_is_handbrake_active = engaged
	if _physics != null:
		_physics.set_parking_brake_engaged(engaged)
	_last_input_state.handbrake = engaged
	if _input_handler != null:
		_input_handler.sync_handbrake_state(engaged)
	if changed:
		parking_brake_changed.emit(_is_handbrake_active)


func is_parking_brake_engaged() -> bool:
	return _is_handbrake_active


func is_parking_brake_static_hold_active() -> bool:
	return _is_handbrake_active and _physics != null and _physics.is_rear_wheel_static_holding()


func _is_engine_interlock_stopped() -> bool:
	return _is_stationary and get_horizontal_speed_mps() < ENGINE_INTERLOCK_MAX_SPEED_MPS


func toggle_engine() -> void:
	if powertrain == null or _is_input_blocked:
		return
	if _ignition_state == PowertrainBase.IgnitionState.OFF:
		try_start_engine()
	else:
		try_stop_engine()


func try_start_engine() -> Dictionary:
	if powertrain == null or _is_input_blocked:
		return {"ok": false, "reason_key": ""}
	if _ignition_state == PowertrainBase.IgnitionState.RUNNING or _ignition_state == PowertrainBase.IgnitionState.STARTING:
		return {"ok": true, "reason_key": ""}
	if _is_refueling_locked:
		_set_feedback_message("Cannot start engine while refueling", 2.2, "FEEDBACK_CANNOT_START_REFUELING")
		return {"ok": false, "reason_key": "FEEDBACK_CANNOT_START_REFUELING"}
	if fuel_system != null and fuel_system.is_empty():
		_set_feedback_message("Cannot start engine: Fuel empty", 2.5, "FEEDBACK_CANNOT_START_EMPTY")
		return {"ok": false, "reason_key": "FEEDBACK_CANNOT_START_EMPTY"}
	if DriverRestriction.blocks_engine_start(_driver_restriction):
		_set_feedback_message("Cannot start engine: driver injured", 2.5, "FEEDBACK_CANNOT_START_INJURED")
		return {"ok": false, "reason_key": "FEEDBACK_CANNOT_START_INJURED"}
	if _damage_mods != null and not _damage_mods.engine_operable:
		_set_feedback_message("Cannot start engine: engine damaged", 2.5, "FEEDBACK_CANNOT_START_ENGINE_DAMAGED")
		return {"ok": false, "reason_key": "FEEDBACK_CANNOT_START_ENGINE_DAMAGED"}
	if not _is_engine_interlock_stopped():
		_set_feedback_message("Stop vehicle before starting engine", 2.4, "FEEDBACK_ENGINE_START_NEED_STOP")
		return {"ok": false, "reason_key": "FEEDBACK_ENGINE_START_NEED_STOP"}
	if not is_parking_locked():
		_set_feedback_message("Shift to P to start engine", 2.4, "FEEDBACK_ENGINE_START_NEED_P")
		return {"ok": false, "reason_key": "FEEDBACK_ENGINE_START_NEED_P"}
	var input_state: VehicleInputState = _sample_input(0.0)
	if input_state.foot_brake <= ENGINE_START_MIN_BRAKE_INPUT:
		_set_feedback_message("Press Brake (S) to start engine", 2.4, "FEEDBACK_ENGINE_START_NEED_BRAKE")
		return {"ok": false, "reason_key": "FEEDBACK_ENGINE_START_NEED_BRAKE"}

	_ignition_state = PowertrainBase.IgnitionState.STARTING
	_starter_timer = specs.starter_duration_sec if specs != null else 0.40
	_cranking_rpm = 0.0
	if _physics != null:
		_physics.set_engine_running(false)
	_sync_adapters_from_physics(0.0)
	_shift_feedback_message = ""
	_shift_feedback_key = ""
	_shift_feedback_timer = 0.0
	return {"ok": true, "reason_key": ""}


func try_stop_engine() -> Dictionary:
	if powertrain == null or _is_input_blocked:
		return {"ok": false, "reason_key": ""}
	if _ignition_state == PowertrainBase.IgnitionState.OFF:
		return {"ok": true, "reason_key": ""}
	if not _is_engine_interlock_stopped():
		_set_feedback_message("Stop vehicle before stopping engine", 2.4, "FEEDBACK_ENGINE_STOP_NEED_STOP")
		return {"ok": false, "reason_key": "FEEDBACK_ENGINE_STOP_NEED_STOP"}
	if not is_parking_locked():
		_set_feedback_message("Shift to P to stop engine", 2.4, "FEEDBACK_ENGINE_STOP_NEED_P")
		return {"ok": false, "reason_key": "FEEDBACK_ENGINE_STOP_NEED_P"}

	_force_stop_engine_internal()
	_shift_feedback_message = ""
	_shift_feedback_key = ""
	_shift_feedback_timer = 0.0
	return {"ok": true, "reason_key": ""}


func start_engine() -> void:
	try_start_engine()


func stop_engine() -> void:
	try_stop_engine()


func toggle_headlights() -> void:
	if _is_input_blocked:
		return
	set_headlights_on(not _headlights_on)


func set_headlights_on(on: bool) -> void:
	_headlights_on = on
	_update_lights(0.0)
	_sync_visuals()
	headlights_changed.emit(_headlights_on)


func toggle_left_blinker() -> void:
	if _is_input_blocked or _light_controller == null:
		return
	_light_controller.toggle_left_blinker()
	_update_lights(0.0)
	_sync_visuals()


func toggle_right_blinker() -> void:
	if _is_input_blocked or _light_controller == null:
		return
	_light_controller.toggle_right_blinker()
	_update_lights(0.0)
	_sync_visuals()


func toggle_hazard() -> void:
	if _is_input_blocked or _light_controller == null:
		return
	_light_controller.toggle_hazard()
	_update_lights(0.0)
	_sync_visuals()


func clear_blinkers() -> void:
	if _light_controller == null:
		return
	_light_controller.clear_blinkers()
	_update_lights(0.0)
	_sync_visuals()


func get_light_state() -> Dictionary:
	if _light_controller != null:
		return _light_controller.get_light_state()
	return {
		"headlights_on": _headlights_on,
		"tail_lights_on": _headlights_on,
		"brake_lights_on": _brake_light_on,
		"high_mount_stop_on": _high_mount_stop_on,
		"reverse_lights_on": _reverse_light_on,
		"left_blinker_active": false,
		"right_blinker_active": false,
		"hazard_active": false,
		"left_blinker_lit": false,
		"right_blinker_lit": false,
		"blink_phase_on": false,
	}


func get_light_controller() -> VehicleLightController:
	return _light_controller


func set_light_profile(profile: VehicleLightProfile) -> void:
	light_profile = profile if profile != null else VehicleLightProfile.new()
	if _light_controller != null:
		_light_controller.configure(light_profile)
	_update_lights(0.0)
	_sync_visuals()


func is_headlights_on() -> bool:
	return _headlights_on


func is_tail_lights_on() -> bool:
	return bool(get_light_state().get("tail_lights_on", _headlights_on))


func is_high_mount_stop_on() -> bool:
	return bool(get_light_state().get("high_mount_stop_on", _high_mount_stop_on))


func is_left_blinker_active() -> bool:
	return bool(get_light_state().get("left_blinker_active", false))


func is_right_blinker_active() -> bool:
	return bool(get_light_state().get("right_blinker_active", false))


func is_hazard_active() -> bool:
	return bool(get_light_state().get("hazard_active", false))


func is_left_blinker_lit() -> bool:
	return bool(get_light_state().get("left_blinker_lit", false))


func is_right_blinker_lit() -> bool:
	return bool(get_light_state().get("right_blinker_lit", false))


func set_input_blocked(blocked: bool) -> void:
	_is_input_blocked = blocked
	if blocked:
		_last_input_state.reset()
		_last_input_state.handbrake = _is_handbrake_active
		if _input_handler != null:
			_input_handler.reset_keyboard_throttle()


func is_input_blocked() -> bool:
	return _is_input_blocked


func set_refueling_locked(locked: bool) -> void:
	_is_refueling_locked = locked
	if _physics != null:
		_physics.set_refueling_park_lock_override(locked)
	if locked:
		engine_force = 0.0


func is_refueling_locked() -> bool:
	return _is_refueling_locked


func request_shift_towards_p() -> bool:
	return _perform_shift_step(-1)


func request_shift_towards_d() -> bool:
	return _perform_shift_step(1)


func request_shift_position(target_pos: TransmissionBase.ShiftPosition) -> bool:
	if transmission == null or _physics == null or _is_input_blocked:
		return false
	if _is_refueling_locked:
		_set_feedback_message("Cannot shift gear while refueling", 2.2, "FEEDBACK_CANNOT_SHIFT_REFUELING")
		return false

	var cur_pos: TransmissionBase.ShiftPosition = int(_physics.get_shift_range()) as TransmissionBase.ShiftPosition
	if DriverRestriction.blocks_leaving_park(_driver_restriction) and cur_pos == TransmissionBase.ShiftPosition.P and target_pos != TransmissionBase.ShiftPosition.P:
		_set_feedback_message("Cannot shift out of P: driver injured", 2.4, "FEEDBACK_SHIFT_LOCKED_INJURED")
		return false
	if target_pos == cur_pos:
		return false

	var input_state: VehicleInputState = _sample_input()
	var foot_brake_pressed: bool = input_state.foot_brake > 0.05
	var fwd_spd: float = get_forward_speed_mps()
	var horiz_spd: float = get_horizontal_speed_mps()

	# 1. P レンジからの解除にはフットブレーキ操作と低速/停止を必須とする
	if cur_pos == TransmissionBase.ShiftPosition.P and target_pos != TransmissionBase.ShiftPosition.P:
		if not foot_brake_pressed:
			transmission.last_shift_feedback = "Press Brake (S) to shift out of P"
			_handle_shift_result(false)
			return false
		if horiz_spd >= AutomaticTransmission.MAX_SAFE_SHIFT_SPEED_MPS:
			transmission.last_shift_feedback = "Stop vehicle before shifting out of P"
			_handle_shift_result(false)
			return false

	# 2. 走行中（横滑りを含む水平速度 > park_shift_max_horiz_speed_mps）の P レンジ切替を拒否
	if target_pos == TransmissionBase.ShiftPosition.P and not _physics.can_shift_to_park(horiz_spd):
		transmission.last_shift_feedback = "Stop vehicle to shift into P"
		_handle_shift_result(false)
		return false

	# 3. 前進走行中の R レンジ切替を拒否
	if target_pos == TransmissionBase.ShiftPosition.R and fwd_spd > AutomaticTransmission.MAX_SAFE_SHIFT_SPEED_MPS:
		transmission.last_shift_feedback = "Cannot shift to R while moving forward"
		_handle_shift_result(false)
		return false

	# 4. 後退走行中の D レンジ切替を拒否
	if target_pos == TransmissionBase.ShiftPosition.D and fwd_spd < -AutomaticTransmission.MAX_SAFE_SHIFT_SPEED_MPS:
		transmission.last_shift_feedback = "Cannot shift to D while reversing"
		_handle_shift_result(false)
		return false

	var applied: bool = _physics.apply_shift_range(int(target_pos) as PowertrainUnitBase.ShiftRange, horiz_spd)
	if not applied:
		transmission.last_shift_feedback = "Stop vehicle to shift into P"
		_handle_shift_result(false)
		return false

	transmission.last_shift_feedback = ""
	_sync_adapters_from_physics(input_state.throttle)
	_handle_shift_result(true)
	return true


func _perform_shift_step(direction: int) -> bool:
	if transmission == null or _physics == null or _is_input_blocked:
		return false
	if _is_refueling_locked:
		_set_feedback_message("Cannot shift gear while refueling", 2.2, "FEEDBACK_CANNOT_SHIFT_REFUELING")
		return false
	var current_idx: int = int(_physics.get_shift_range())
	var target_idx: int = clampi(current_idx + direction, int(TransmissionBase.ShiftPosition.P), int(TransmissionBase.ShiftPosition.D))
	if target_idx == current_idx:
		return false
	return request_shift_position(target_idx as TransmissionBase.ShiftPosition)


func _handle_shift_result(ok: bool) -> void:
	if not ok and transmission.last_shift_feedback != "":
		var key: String = _resolve_shift_feedback_key(transmission.last_shift_feedback)
		_set_feedback_message(transmission.last_shift_feedback, 2.2, key)
	elif ok:
		_shift_feedback_message = ""
		_shift_feedback_key = ""
		_shift_feedback_timer = 0.0


func _resolve_shift_feedback_key(raw_msg: String) -> String:
	match raw_msg:
		"Press Brake (S) to shift out of P":
			return "FEEDBACK_PRESS_BRAKE_FOR_P"
		"Stop vehicle before shifting out of P":
			return "FEEDBACK_STOP_TO_LEAVE_P"
		"Stop vehicle to shift into P":
			return "FEEDBACK_STOP_TO_ENTER_P"
		"Cannot shift to R while moving forward":
			return "FEEDBACK_NO_R_WHILE_FORWARD"
		"Cannot shift to D while reversing":
			return "FEEDBACK_NO_D_WHILE_REVERSE"
	return ""


func _set_feedback_message(message: String, duration_sec: float = 2.2, feedback_key: String = "") -> void:
	_shift_feedback_message = message
	_shift_feedback_key = feedback_key
	_shift_feedback_timer = duration_sec
	shift_feedback_changed.emit(_shift_feedback_message)


## -----------------------------------------------------------------------------
## 道路復帰リセット・スポーン管理インターフェース
## -----------------------------------------------------------------------------

func bind_world_builder(builder: TestWorldBuilder) -> void:
	_world_builder = builder


func get_world_builder() -> TestWorldBuilder:
	return _world_builder


func has_safe_road_checkpoint() -> bool:
	return _has_safe_road_checkpoint


func get_last_safe_road_transform() -> Transform3D:
	return _last_safe_road_transform


func clear_safe_road_checkpoint() -> void:
	_has_safe_road_checkpoint = false
	_last_safe_road_transform = Transform3D.IDENTITY
	_last_safe_road_segment_name = ""
	_last_safe_road_forward = Vector3(0.0, 0.0, 1.0)


func set_spawn_transform(new_spawn: Transform3D) -> void:
	_spawn_transform = new_spawn


func get_road_recovery_debug_state() -> Dictionary:
	var cur_pos: Vector3 = global_position
	var on_road_now: bool = false
	var cur_seg_name: String = ""
	var cur_road_fwd: Vector3 = _last_safe_road_forward if _has_safe_road_checkpoint else Vector3(0.0, 0.0, 1.0)
	var overlay_vis: bool = false
	if _world_builder != null:
		var surf: Dictionary = _world_builder.query_road_surface(cur_pos, get_forward_direction())
		on_road_now = bool(surf.get("on_road", false))
		if on_road_now:
			cur_seg_name = str(surf.get("segment_name", ""))
			cur_road_fwd = surf.get("road_forward", cur_road_fwd)
		if _world_builder.has_method("is_road_debug_overlay_visible"):
			overlay_vis = bool(_world_builder.call("is_road_debug_overlay_visible"))
	return {
		"on_road": on_road_now,
		"vehicle_pos": cur_pos,
		"has_safe_checkpoint": _has_safe_road_checkpoint,
		"safe_checkpoint_pos": _last_safe_road_transform.origin if _has_safe_road_checkpoint else Vector3.ZERO,
		"safe_checkpoint_segment": _last_safe_road_segment_name,
		"road_forward": cur_road_fwd,
		"road_segment_name": cur_seg_name,
		"last_reset_pos": _last_reset_pos,
		"last_reset_reason_key": _last_reset_reason_key,
		"last_reset_verified_on_road": _last_reset_verified_on_road,
		"last_reset_from_pos": _last_reset_from_pos,
		"last_reset_source": str(_last_reset_plan.get("source", "")),
		"last_reset_distance_m": float(_last_reset_plan.get("distance_m", 0.0)),
		"last_reset_segment": str(_last_reset_plan.get("segment_name", "")),
		"last_reset_candidates_found": int(_last_reset_plan.get("candidates_found", 0)),
		"last_reset_candidates_checked": int(_last_reset_plan.get("candidates_checked", 0)),
		"last_reset_rejected": _last_reset_plan.get("rejected", []),
		"road_debug_overlay_visible": overlay_vis,
	}


func reset_vehicle() -> void:
	# 注意: 道路復帰リセットでは燃料残量・所持金・ゲーム内時刻・走行距離は一切変更しない
	# 復帰先: 1) 現在地付近の安全な道路 2) 最後の安全地点 3) 初期スポーン（RoadRecoveryPlanner、Phase 9-D 最終補修）
	var plan: Dictionary = RoadRecoveryPlanner.plan(
		_world_builder, global_position, get_forward_direction(),
		_has_safe_road_checkpoint, _last_safe_road_transform, _spawn_transform,
		_build_lane_aligned_transform, _compute_safe_recovery_transform, _is_recovery_transform_clear,
		_recovery_traffic_reason)
	var recovery_xform: Transform3D = plan["xform"]
	var reason_key: String = str(plan["reason_key"])
	var fallback_msg: String = str(plan["message"])
	_last_reset_plan = plan
	# 安全な復帰地点がなければテレポートしない（位置・シフト・PB・燃料・損傷などは一切変えず、理由だけ通知）
	_last_reset_applied = bool(plan.get("ok", true))
	if not _last_reset_applied:
		_last_reset_reason_key = reason_key
		_set_feedback_message(fallback_msg, 2.8, reason_key)
		return
	_last_reset_from_pos = global_position

	_current_steer_rad = 0.0
	_is_foot_braking = false
	_is_assist_brake_light_requested = false
	_is_reversing = false
	_is_stationary = true

	if _physics != null:
		_physics.force_park_on_reset_or_load()

	if transmission != null:
		transmission.shift_position = TransmissionBase.ShiftPosition.P
		transmission.current_gear = 0
		transmission.last_shift_feedback = ""
		var at := transmission as AutomaticTransmission
		if at != null:
			at.reset_shift_memory()
		_last_synced_at_gear = 0

	set_parking_brake_engaged(true)

	if _input_handler != null and not _input_handler.use_external_input:
		_input_handler.reset_keyboard_throttle()

	_teleport_body_immediate(recovery_xform)
	_sync_adapters_from_physics(0.0)
	_updating_compat_fields = true
	engine_force = 0.0
	brake = 0.0
	steering = 0.0
	_updating_compat_fields = false

	var verified_on_road: bool = _verify_post_teleport_on_road(recovery_xform.origin)
	_last_reset_pos = global_position
	_last_reset_verified_on_road = verified_on_road
	if not verified_on_road:
		reason_key = "FEEDBACK_ROAD_RECOVERY_FAILED"
		fallback_msg = "Road recovery verification failed"
	_last_reset_reason_key = reason_key

	_update_lights(0.0)
	_sync_visuals()
	_set_feedback_message(fallback_msg, 2.8, reason_key)
	vehicle_reset_completed.emit()


## Phase 9-F: サービス（救急搬送・レッカー・修理後の返却）用の安全な再配置。道路復帰（R）とは別経路。
## 燃料・損傷・走行距離・所有情報は変えない。接地補正・静的干渉・交通占有/接近の検査を通った場合だけ移動し、
## P レンジ・PB・（指定時）エンジン停止の状態で停める。検査に失敗したら何も変えずに ok=false を返す。
func service_relocate(target: Transform3D, stop_engine_now: bool = true) -> Dictionary:
	var safe_xform: Transform3D = _compute_safe_recovery_transform(target)
	if not _is_recovery_transform_clear(safe_xform):
		return {"ok": false, "reason": "blocked"}
	var traffic_reason: String = _recovery_traffic_reason(safe_xform)
	if traffic_reason != "":
		return {"ok": false, "reason": traffic_reason}
	_current_steer_rad = 0.0
	_is_foot_braking = false
	_is_assist_brake_light_requested = false
	_is_reversing = false
	_is_stationary = true
	if _physics != null:
		_physics.force_park_on_reset_or_load()
	if transmission != null:
		transmission.shift_position = TransmissionBase.ShiftPosition.P
		transmission.current_gear = 0
		transmission.last_shift_feedback = ""
		var at_srv := transmission as AutomaticTransmission
		if at_srv != null:
			at_srv.reset_shift_memory()
	set_parking_brake_engaged(true)
	if stop_engine_now:
		_force_stop_engine_internal()
	_teleport_body_immediate(safe_xform)
	_sync_adapters_from_physics(0.0)
	_updating_compat_fields = true
	engine_force = 0.0
	brake = 0.0
	steering = 0.0
	_updating_compat_fields = false
	_update_lights(0.0)
	_sync_visuals()
	return {"ok": true, "xform": safe_xform}


func _teleport_body_immediate(target_xform: Transform3D) -> void:
	if _physics != null:
		_physics.teleport_body(self, target_xform)
		return
	var clean_xform := Transform3D(target_xform.basis.orthonormalized(), target_xform.origin)
	global_transform = clean_xform
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO


func _verify_post_teleport_on_road(expected_origin: Vector3) -> bool:
	var node_pos: Vector3 = global_position
	var phys_pos: Vector3 = node_pos
	if is_inside_tree():
		var rid: RID = get_rid()
		if rid.is_valid():
			var phys_xform: Variant = PhysicsServer3D.body_get_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM)
			if phys_xform is Transform3D:
				phys_pos = (phys_xform as Transform3D).origin
	if node_pos.distance_to(expected_origin) > 0.25 or phys_pos.distance_to(expected_origin) > 0.25:
		return false
	if _world_builder != null:
		return _world_builder.is_on_road(phys_pos)
	return true


var _last_reset_applied: bool = false


func was_last_reset_applied() -> bool:
	return _last_reset_applied


## 交通の安全検査（RoadRecoveryPlanner 共通）。AI 車両・駐車車両・事故車・歩行者の占有と接近を見る
func _recovery_traffic_reason(xform: Transform3D) -> String:
	if not is_inside_tree() or get_world_3d() == null:
		return ""
	var ex: Array[RID] = [get_rid()]
	return RoadRecoveryPlanner.traffic_block_reason(get_world_3d().direct_space_state, xform, ex, get_tree().get_nodes_in_group(RoadRecoveryPlanner.HAZARD_GROUP))


func _is_recovery_transform_clear(xform: Transform3D) -> bool:
	if not is_inside_tree() or get_world_3d() == null:
		return true
	var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space_state == null:
		return true
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.55, 0.72, 3.70)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	# 1G 車高基準（路面 y=0）で坂道や路面に干渉しない高さ (+0.88m 中心、底面 +0.52m) で障害物のみ検査
	query.transform = xform * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.88, 0.0))
	query.exclude = [get_rid()]
	var hits: Array[Dictionary] = space_state.intersect_shape(query, 1)
	return hits.is_empty()


func _compute_safe_recovery_transform(base_xform: Transform3D) -> Transform3D:
	var raw_fwd: Vector3 = base_xform.basis.z
	var horiz_fwd := Vector3(raw_fwd.x, 0.0, raw_fwd.z)
	if horiz_fwd.length_squared() < 0.0001:
		horiz_fwd = Vector3(0.0, 0.0, 1.0)
	else:
		horiz_fwd = horiz_fwd.normalized()
	var level_basis: Basis = Basis.from_euler(Vector3(0.0, atan2(horiz_fwd.x, horiz_fwd.z), 0.0)).orthonormalized()

	var px: float = clampf(base_xform.origin.x, -SAFE_WORLD_HALF_EXTENT_M, SAFE_WORLD_HALF_EXTENT_M)
	var pz: float = clampf(base_xform.origin.z, -SAFE_WORLD_HALF_EXTENT_M, SAFE_WORLD_HALF_EXTENT_M)
	var base_y: float = clampf(base_xform.origin.y, -0.5, SAFE_MAX_Y_M)
	var safe_y: float = clampf(maxf(base_y, ROAD_RECOVERY_CLEARANCE_Y), ROAD_RECOVERY_CLEARANCE_Y, SAFE_MAX_Y_M)

	# 車両接地面 5 点で下向きレイキャストを行い、1G 基準車高（hit_y + 0.015m）へ安全接地させる
	if is_inside_tree() and get_world_3d() != null:
		var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
		if space_state != null:
			var sample_offsets: Array[Vector3] = [
				Vector3.ZERO,
				Vector3(0.0, 0.0, 1.2),
				Vector3(0.0, 0.0, -1.2),
				Vector3(0.7, 0.0, 0.0),
				Vector3(-0.7, 0.0, 0.0),
			]
			var found_hit: bool = false
			var max_hit_y: float = -INF
			var ray_top_y: float = maxf(base_y, 0.0) + 2.5
			var ray_bottom_y: float = -2.0
			for local_off in sample_offsets:
				var world_off: Vector3 = level_basis * local_off
				var sx: float = px + world_off.x
				var sz: float = pz + world_off.z
				var query := PhysicsRayQueryParameters3D.create(
					Vector3(sx, ray_top_y, sz),
					Vector3(sx, ray_bottom_y, sz)
				)
				query.exclude = [get_rid()]
				# 接地は静的な地面（レイヤー 1）だけで測る。AI 車両・歩行者の屋根や頭を地面と誤認しない（Phase 9-E 最終補修）
				query.collision_mask = 1
				var hit: Dictionary = space_state.intersect_ray(query)
				if not hit.is_empty():
					var hy: float = (hit["position"] as Vector3).y
					if hy <= maxf(base_y, 0.0) + 2.0:
						found_hit = true
						max_hit_y = maxf(max_hit_y, hy)
			if found_hit:
				safe_y = clampf(max_hit_y + ROAD_RECOVERY_CLEARANCE_Y, -0.5, SAFE_MAX_Y_M)

	return Transform3D(level_basis, Vector3(px, safe_y, pz))


## -----------------------------------------------------------------------------
## セーブ・ロード連携インターフェース（schema_version = 1 完全互換）
## -----------------------------------------------------------------------------

func export_save_state() -> Dictionary:
	return {
		"owned_vehicle_id": owned_vehicle_id,
		"vehicle_id": specs.vehicle_id if specs != null else "compact_gasoline_01",
		"position": {
			"x": global_position.x,
			"y": global_position.y,
			"z": global_position.z,
		},
		"rotation_euler": {
			"x": global_rotation.x,
			"y": global_rotation.y,
			"z": global_rotation.z,
		},
		"fuel_state": fuel_system.export_save_state() if fuel_system != null else {},
		"odometer_m": get_odometer_m(),
		"trip_m": get_trip_m(),
		"handbrake_active": _is_handbrake_active,
		"headlights_on": _headlights_on,
	}


func apply_save_state(data: Dictionary) -> void:
	if data.is_empty():
		return

	if data.has("owned_vehicle_id"):
		owned_vehicle_id = str(data.get("owned_vehicle_id", owned_vehicle_id))

	var cur_odo: float = get_odometer_m()
	var cur_trip: float = get_trip_m()
	var saved_odo: float = float(data.get("odometer_m", cur_odo))
	if is_nan(saved_odo) or is_inf(saved_odo):
		saved_odo = cur_odo
	var saved_trip: float = float(data.get("trip_m", cur_trip))
	if is_nan(saved_trip) or is_inf(saved_trip):
		saved_trip = cur_trip

	if fuel_system != null:
		var fuel_state_val: Variant = data.get("fuel_state", {})
		if fuel_state_val is Dictionary and not (fuel_state_val as Dictionary).is_empty():
			fuel_system.apply_save_state(fuel_state_val as Dictionary)
		elif data.has("fuel_l"):
			fuel_system.set_fuel_l(float(data.get("fuel_l", fuel_system.get_tank_capacity_l())))

	_headlights_on = bool(data.get("headlights_on", false))
	set_parking_brake_engaged(bool(data.get("handbrake_active", false)))
	clear_safe_road_checkpoint()
	if _light_controller != null:
		_light_controller.clear_blinkers()

	# 安全な位置・姿勢を算出（旧 v0.0.7 の y≈0.09〜0.25 も含め hit_y + 0.015m へ安全接地）
	var safe_pos: Vector3 = _compute_safe_restore_position(data.get("position", {}))
	var safe_basis: Basis = _compute_safe_restore_basis(data.get("rotation_euler", {}))

	# ロード直後は必ず安全状態（速度ゼロ・角速度ゼロ・エンジンOFF・Pレンジ）で復元
	_current_steer_rad = 0.0
	_is_foot_braking = false
	_is_assist_brake_light_requested = false
	_is_reversing = false
	_is_stationary = true
	_is_refueling_locked = false
	_shift_feedback_message = ""
	_shift_feedback_key = ""
	_shift_feedback_timer = 0.0
	if _input_handler != null and not _input_handler.use_external_input:
		_input_handler.reset_keyboard_throttle()

	_ignition_state = PowertrainBase.IgnitionState.OFF
	_starter_timer = 0.0
	_cranking_rpm = 0.0
	if _physics != null:
		_physics.set_refueling_park_lock_override(false)
		_physics.set_engine_running(false)
		_physics.force_park_on_reset_or_load()

	if transmission != null:
		transmission.shift_position = TransmissionBase.ShiftPosition.P
		transmission.current_gear = 0
		transmission.last_shift_feedback = ""
		var at := transmission as AutomaticTransmission
		if at != null:
			at.reset_shift_memory()
		_last_synced_at_gear = 0

	_teleport_body_immediate(Transform3D(safe_basis, safe_pos))
	if _physics != null:
		_physics.set_odometer_and_trip_m(saved_odo, saved_trip)
	_sync_adapters_from_physics(0.0)
	_update_lights(0.0)
	_sync_visuals()
	headlights_changed.emit(_headlights_on)


func _compute_safe_restore_position(pos_variant: Variant) -> Vector3:
	var fallback: Vector3 = _spawn_transform.origin
	if not (pos_variant is Dictionary):
		return Vector3(fallback.x, maxf(fallback.y, SAFE_MIN_Y_M), fallback.z)
	var d := pos_variant as Dictionary
	var px: float = float(d.get("x", fallback.x))
	var py: float = float(d.get("y", fallback.y))
	var pz: float = float(d.get("z", fallback.z))
	if is_nan(px) or is_inf(px) or is_nan(py) or is_inf(py) or is_nan(pz) or is_inf(pz):
		return Vector3(fallback.x, maxf(fallback.y, SAFE_MIN_Y_M), fallback.z)

	px = clampf(px, -SAFE_WORLD_HALF_EXTENT_M, SAFE_WORLD_HALF_EXTENT_M)
	pz = clampf(pz, -SAFE_WORLD_HALF_EXTENT_M, SAFE_WORLD_HALF_EXTENT_M)
	py = clampf(py, -0.5, SAFE_MAX_Y_M)

	# 地面レイキャストで埋没・旧 v0.0.7 セーブ(y≈0.09〜0.25)の空中浮上を防止し hit_y + 0.015m へ安全接地
	if is_inside_tree() and get_world_3d() != null:
		var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
		if space_state != null:
			var ray_from := Vector3(px, maxf(py, 0.0) + 2.5, pz)
			var ray_to := Vector3(px, -5.0, pz)
			var query := PhysicsRayQueryParameters3D.create(ray_from, ray_to)
			query.exclude = [get_rid()]
			var hit: Dictionary = space_state.intersect_ray(query)
			if not hit.is_empty():
				var hit_y: float = (hit["position"] as Vector3).y
				py = clampf(hit_y + SAFE_RESTORE_CLEARANCE_Y, -0.5, SAFE_MAX_Y_M)
				return Vector3(px, py, pz)

	return Vector3(px, clampf(py, SAFE_RESTORE_CLEARANCE_Y, SAFE_MAX_Y_M), pz)


func _compute_safe_restore_basis(rot_variant: Variant) -> Basis:
	if not (rot_variant is Dictionary):
		return _spawn_transform.basis.orthonormalized()
	var d := rot_variant as Dictionary
	var rx: float = float(d.get("x", 0.0))
	var ry: float = float(d.get("y", 0.0))
	var rz: float = float(d.get("z", 0.0))
	if is_nan(rx) or is_inf(rx) or is_nan(ry) or is_inf(ry) or is_nan(rz) or is_inf(rz):
		return _spawn_transform.basis.orthonormalized()
	var safe_pitch: float = 0.0 if absf(rx) > 0.45 else clampf(rx, -0.22, 0.22)
	var safe_roll: float = 0.0 if absf(rz) > 0.45 else clampf(rz, -0.15, 0.15)
	return Basis.from_euler(Vector3(safe_pitch, ry, safe_roll)).orthonormalized()


## -----------------------------------------------------------------------------
## 公開状態・物理テレメトリ・カメラ・HUD 参照 API
## -----------------------------------------------------------------------------


# ---------------------------------------------------------------- Phase 9-E 損傷・運転制限

## 損傷係数の適用（VehicleDamageController から変化時のみ呼ばれる）。基準 Resource は変更しない。
func apply_damage_modifiers(mods: VehicleDamageModifiers) -> void:
	_damage_mods = mods
	if _physics != null:
		_physics.set_damage_modifiers(mods)
	if _light_controller != null:
		_light_controller.set_broken_lamps(mods.broken_lamps if mods != null else {})
	if _visuals != null and _visuals.has_method("set_tire_flat_states") and mods != null:
		_visuals.call("set_tire_flat_states", mods.tire_punctured)
	if mods != null and not mods.engine_operable and (_ignition_state == PowertrainBase.IgnitionState.RUNNING or _ignition_state == PowertrainBase.IgnitionState.STARTING):
		_force_stop_engine_internal()
		_set_feedback_message("Engine stalled: engine damaged", 3.0, "FEEDBACK_ENGINE_DAMAGED_STALL")


func get_damage_modifiers() -> VehicleDamageModifiers:
	return _damage_mods


func set_driver_restriction(level: int) -> void:
	_driver_restriction = clampi(level, DriverRestriction.NONE, DriverRestriction.INCAPACITATED)


func get_driver_restriction() -> int:
	return _driver_restriction


func get_physics() -> IntegratedVehiclePhysics:
	return _physics


func get_wheels() -> Array[RaycastWheelSuspension]:
	return _physics.get_wheels() if _physics != null else []


func get_wheel(index: int) -> RaycastWheelSuspension:
	return _physics.get_wheel(index) if _physics != null else null


func get_physics_telemetry() -> Dictionary:
	return _physics.get_telemetry(self) if _physics != null else {}


func get_powertrain_telemetry() -> Dictionary:
	return _physics.get_powertrain_telemetry() if _physics != null else {}


func get_tire_telemetry(index: int) -> Dictionary:
	return _physics.get_tire_telemetry(index) if _physics != null else {}


func is_tc_locked() -> bool:
	return bool(get_powertrain_telemetry().get("tc_locked", false))


func get_tc_lockup_ratio() -> float:
	return float(get_powertrain_telemetry().get("tc_lockup_ratio", 0.0))


func set_cruise_target_speed_mps(target_speed_mps: float) -> void:
	if _physics != null:
		_physics.set_cruise_target_speed_mps(target_speed_mps)


func clear_cruise_target_speed() -> void:
	if _physics != null:
		_physics.clear_cruise_target_speed()


func prime_running_speed_mps(forward_speed_mps: float) -> void:
	if _physics != null:
		_physics.prime_running_speed_mps(self, forward_speed_mps)
		_sync_adapters_from_physics(_last_input_state.throttle)


func get_fuel_system() -> FuelSystem:
	return fuel_system


func get_input_handler() -> VehicleInputHandler:
	return _input_handler


func get_input_debug_state() -> Dictionary:
	var device: String = _input_handler.get_active_input_device() if _input_handler != null else _last_input_state.input_device
	return {
		"throttle": _last_input_state.throttle,
		"foot_brake": _last_input_state.foot_brake,
		"steer": _last_input_state.steer,
		"handbrake": _is_handbrake_active,
		"device": device,
		"keyboard_throttle_active": _last_input_state.keyboard_throttle_active,
	}


func get_forward_direction() -> Vector3:
	return global_transform.basis.z.normalized()


func get_forward_speed_mps() -> float:
	return linear_velocity.dot(get_forward_direction())


func get_horizontal_speed_mps() -> float:
	return Vector2(linear_velocity.x, linear_velocity.z).length()


func get_speed_mps() -> float:
	return linear_velocity.length()


func get_speed_kmh() -> float:
	return get_speed_mps() * 3.6


func get_display_speed_kmh() -> float:
	if _is_stationary:
		return 0.0
	return get_horizontal_speed_mps() * 3.6


func is_stationary() -> bool:
	return _is_stationary


func get_engine_rpm() -> float:
	return powertrain.get_rpm() if powertrain != null else 0.0


func get_engine_load() -> float:
	return powertrain.get_load() if powertrain != null else 0.0


func is_engine_running() -> bool:
	return _ignition_state == PowertrainBase.IgnitionState.RUNNING


func get_engine_state_name() -> String:
	return powertrain.get_ignition_state_name() if powertrain != null else "OFF"


func get_shift_position_name() -> String:
	return transmission.get_shift_position_name() if transmission != null else "P"


func get_current_gear() -> int:
	return transmission.get_current_gear() if transmission != null else 0


func get_gear_display() -> String:
	return transmission.get_gear_display() if transmission != null else "P"


func get_shift_state() -> String:
	return get_gear_display()


func get_shift_feedback() -> String:
	return _shift_feedback_message


func get_shift_feedback_key() -> String:
	return _shift_feedback_key


func get_owned_vehicle_id() -> String:
	return owned_vehicle_id


func get_odometer_km() -> float:
	return get_odometer_m() / 1000.0


func get_odometer_m() -> float:
	return _physics.get_odometer_m() if _physics != null else 0.0


func is_parking_locked() -> bool:
	return _physics != null and _physics.get_shift_range() == PowertrainUnitBase.ShiftRange.P


func get_trip_km() -> float:
	return get_trip_m() / 1000.0


func get_trip_m() -> float:
	return _physics.get_trip_distance_m() if _physics != null else 0.0


func is_handbrake_active() -> bool:
	return _is_handbrake_active


func is_brake_light_on() -> bool:
	return _brake_light_on


func is_reverse_light_on() -> bool:
	return _reverse_light_on


func is_parking_brake_indicator_on() -> bool:
	return _is_handbrake_active


func set_assist_brake_light_request(active: bool) -> void:
	_is_assist_brake_light_requested = active


func get_roll_angle_rad() -> float:
	var left_vec: Vector3 = global_transform.basis.x.normalized()
	return asin(clampf(left_vec.dot(Vector3.UP), -1.0, 1.0))


func get_roll_angle_deg() -> float:
	return rad_to_deg(get_roll_angle_rad())


func get_pitch_angle_rad() -> float:
	var fwd_vec: Vector3 = global_transform.basis.z.normalized()
	return asin(clampf(fwd_vec.dot(Vector3.UP), -1.0, 1.0))


func get_pitch_angle_deg() -> float:
	return rad_to_deg(get_pitch_angle_rad())


func get_up_alignment() -> float:
	return global_transform.basis.y.normalized().dot(Vector3.UP)


func is_rolled_over() -> bool:
	return get_up_alignment() < 0.5


func get_grounded_wheel_count() -> int:
	return _physics.get_grounded_wheel_count() if _physics != null else 0


func get_drivetrain_summary() -> Dictionary:
	return {
		"fl_traction": _physics != null and _physics.is_driven_wheel_index(0),
		"fr_traction": _physics != null and _physics.is_driven_wheel_index(1),
		"rl_traction": _physics != null and _physics.is_driven_wheel_index(2),
		"rr_traction": _physics != null and _physics.is_driven_wheel_index(3),
		"fl_steering": true,
		"fr_steering": true,
		"rl_steering": false,
		"rr_steering": false,
	}


func get_driver_camera() -> Camera3D:
	return _driver_camera


func get_driver_camera_rig() -> Node3D:
	return _driver_camera_rig


func get_driver_view_transform() -> Transform3D:
	if _driver_camera != null:
		return _driver_camera.global_transform
	if _driver_seat_marker != null:
		return _driver_seat_marker.global_transform
	return global_transform.translated_local(Vector3(-0.36, 1.25, 0.08))


func get_follow_anchor_transform() -> Transform3D:
	if _follow_anchor_marker != null:
		return _follow_anchor_marker.global_transform
	return global_transform.translated_local(Vector3(0.0, 1.35, 0.0))


func get_visuals() -> VehicleVisuals:
	return _visuals


func get_audio_controller() -> VehicleAudioController:
	return _audio_controller


func set_external_input(throttle: float, foot_brake: float, steer: float, handbrake: Variant = null) -> void:
	if _input_handler != null:
		_input_handler.set_external_input(throttle, foot_brake, steer, handbrake)
	if handbrake != null:
		set_parking_brake_engaged(bool(handbrake))


func clear_external_input() -> void:
	if _input_handler != null:
		_input_handler.clear_external_input()


func set_keyboard_throttle_test_override(enabled: bool, pressed: bool = false) -> void:
	if _input_handler != null:
		_input_handler.set_keyboard_throttle_test_override(enabled, pressed)
