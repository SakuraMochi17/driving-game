class_name LegacyVehicleControllerV007
extends VehicleBody3D
## 車両物理制御（v0.0.7: パーキングブレーキトグル・エンジン始動/停止インターロック・道路復帰リセット・灯火類統合・キーボードアクセル改善）
## 車両諸元(VehicleSpecs)・パワートレイン(PowertrainBase)・変速機(TransmissionBase)・
## 燃料系(FuelSystem)・入力処理(VehicleInputHandler)・灯火制御(VehicleLightController)・
## 表示処理(VehicleVisuals)・音声(VehicleAudioController)を分離する。

signal vehicle_reset_completed
signal shift_feedback_changed(message: String)
signal headlights_changed(on: bool)
signal parking_brake_changed(engaged: bool)

## 停車判定用ヒステリシスしきい値（水平速度 m/s）
const STATIONARY_ENTER_SPEED_MPS: float = 0.18
const STATIONARY_EXIT_SPEED_MPS: float = 0.32
const TRIP_MIN_HORIZONTAL_STEP_M: float = 0.004
## エンジン始動・停止インターロックしきい値
const ENGINE_INTERLOCK_MAX_SPEED_MPS: float = 0.3
const ENGINE_START_MIN_BRAKE_INPUT: float = 0.05
## 道路復帰チェックポイント判定・安全クリアランス定数
const ROAD_CHECKPOINT_MAX_TILT_DEG: float = 18.0
const ROAD_CHECKPOINT_MIN_LATERAL_MARGIN_M: float = 1.1
const ROAD_CHECKPOINT_MIN_LONGITUDINAL_MARGIN_M: float = 1.5
const ROAD_RECOVERY_CLEARANCE_Y: float = 0.08
## パーキングブレーキ静止摩擦保持（停車時のみ作動・走行中の瞬間停止禁止）
const PB_STATIC_HOLD_ENTER_SPEED_MPS: float = 0.35
const PB_STATIC_HOLD_BREAKAWAY_SPEED_MPS: float = 1.50
const PB_STATIC_HOLD_MAX_SLOPE_COS: float = 0.94
## セーブ復元時の安全位置クランプ範囲（テストワールド 440x440m 基準）
const SAFE_WORLD_HALF_EXTENT_M: float = 210.0
const SAFE_MIN_Y_M: float = 0.25
const SAFE_MAX_Y_M: float = 12.0

@export var specs: VehicleSpecs
@export var light_profile: VehicleLightProfile
@export var owned_vehicle_id: String = "owned_compact_01"
@export var input_handler_path: NodePath = NodePath("InputHandler")
@export var visuals_path: NodePath = NodePath("Visuals")
@export var audio_controller_path: NodePath = NodePath("AudioController")

@onready var _input_handler: VehicleInputHandler = get_node_or_null(input_handler_path) as VehicleInputHandler
@onready var _visuals: VehicleVisuals = get_node_or_null(visuals_path) as VehicleVisuals
@onready var _audio_controller: VehicleAudioController = get_node_or_null(audio_controller_path) as VehicleAudioController

@onready var _wheel_fl: VehicleWheel3D = get_node_or_null("WheelFL") as VehicleWheel3D
@onready var _wheel_fr: VehicleWheel3D = get_node_or_null("WheelFR") as VehicleWheel3D
@onready var _wheel_rl: VehicleWheel3D = get_node_or_null("WheelRL") as VehicleWheel3D
@onready var _wheel_rr: VehicleWheel3D = get_node_or_null("WheelRR") as VehicleWheel3D
@onready var _driver_seat_marker: Marker3D = get_node_or_null("DriverSeatMarker") as Marker3D
@onready var _driver_camera_rig: Node3D = get_node_or_null("DriverSeatMarker/DriverCameraRig") as Node3D
@onready var _driver_camera: Camera3D = get_node_or_null("DriverSeatMarker/DriverCameraRig/DriverCamera") as Camera3D
@onready var _follow_anchor_marker: Marker3D = get_node_or_null("FollowAnchorMarker") as Marker3D

var powertrain: PowertrainBase
var transmission: TransmissionBase
var fuel_system: FuelSystem
var _light_controller: VehicleLightController
var _world_builder: TestWorldBuilder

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
var _pending_teleport_frames: int = 0
var _pending_teleport_xform: Transform3D = Transform3D.IDENTITY
var _pb_static_hold_active: bool = false
var _pb_hold_anchor_pos: Vector3 = Vector3.ZERO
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

# 停車判定・トリップ/オドメーター・シフト/燃料/給油通知・メニュー入力遮断
var _is_stationary: bool = true
var _trip_distance_m: float = 0.0
var _odometer_m: float = 0.0
var _last_position: Vector3 = Vector3.ZERO
var _shift_feedback_message: String = ""
var _shift_feedback_key: String = ""
var _shift_feedback_timer: float = 0.0
var _is_refueling_locked: bool = false
var _is_input_blocked: bool = false


func _ready() -> void:
	if specs == null:
		specs = VehicleSpecs.new()

	if light_profile == null and _visuals != null and _visuals.get("light_profile") is VehicleLightProfile:
		light_profile = _visuals.get("light_profile") as VehicleLightProfile
	if light_profile == null:
		light_profile = VehicleLightProfile.new()

	_light_controller = VehicleLightController.new()
	_light_controller.configure(light_profile)

	_spawn_transform = global_transform
	_last_position = global_position
	_init_powertrain_and_transmission()
	_apply_specs_to_body()

	if _visuals != null:
		_visuals.setup_visuals(
			self,
			[_wheel_fl, _wheel_fr, _wheel_rl, _wheel_rr],
			specs.wheel_radius_m,
			light_profile
		)
		# プレイヤーの車: 自車のガラスだけを運転席カメラから隠す（他車のガラスは常に描画）
		_visuals.set_owner_view_hidden(true)
	if _audio_controller != null:
		_audio_controller.setup_audio(specs)

	_update_lights(0.0)
	_sync_visuals()


func _init_powertrain_and_transmission() -> void:
	# 将来的に specs.powertrain_type / specs.transmission_type に応じて具体クラスを差し替え可能
	powertrain = GasolineEngine.new()
	powertrain.configure(specs)

	transmission = AutomaticTransmission.new()
	transmission.configure(specs)

	fuel_system = FuelSystem.new()
	fuel_system.configure(specs)
	# 初期状態: P レンジ、エンジン停止（OFF）、燃料満タン（40L）


var _damage_mods: VehicleDamageModifiers
var _driver_restriction: int = 0
var _legacy_wheel_bases: Array[Dictionary] = []


func _apply_specs_to_body() -> void:
	mass = specs.mass_kg
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = specs.rolling_linear_damp

	var all_wheels: Array[VehicleWheel3D] = [_wheel_fl, _wheel_fr, _wheel_rl, _wheel_rr]
	for w in all_wheels:
		if w != null:
			w.wheel_radius = specs.wheel_radius_m

	var front_traction: bool = (
		specs.drivetrain == VehicleSpecs.DrivetrainType.FWD
		or specs.drivetrain == VehicleSpecs.DrivetrainType.AWD
	)
	var rear_traction: bool = (
		specs.drivetrain == VehicleSpecs.DrivetrainType.RWD
		or specs.drivetrain == VehicleSpecs.DrivetrainType.AWD
	)

	if _wheel_fl != null:
		_wheel_fl.use_as_steering = true
		_wheel_fl.use_as_traction = front_traction
	if _wheel_fr != null:
		_wheel_fr.use_as_steering = true
		_wheel_fr.use_as_traction = front_traction
	if _wheel_rl != null:
		_wheel_rl.use_as_steering = false
		_wheel_rl.use_as_traction = rear_traction
	if _wheel_rr != null:
		_wheel_rr.use_as_steering = false
		_wheel_rr.use_as_traction = rear_traction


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
	if _pending_teleport_frames > 0:
		state.transform = _pending_teleport_xform
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		_pending_teleport_frames -= 1
		_pb_static_hold_active = false
		return

	_apply_parking_brake_hold_in_integrator(state)


func _apply_parking_brake_hold_in_integrator(state: PhysicsDirectBodyState3D) -> void:
	var park_locked: bool = transmission != null and transmission.is_parking_locked()
	if not _is_handbrake_active and not _is_foot_braking and not park_locked:
		_pb_static_hold_active = false
		return

	var up_dir: Vector3 = state.transform.basis.y.normalized()
	var fwd_dir: Vector3 = state.transform.basis.z.normalized()
	var right_dir: Vector3 = state.transform.basis.x.normalized()

	var can_hold: bool = (
		get_grounded_wheel_count() >= 2
		and up_dir.dot(Vector3.UP) >= PB_STATIC_HOLD_MAX_SLOPE_COS
	)
	if not can_hold:
		_pb_static_hold_active = false
		return

	var v_normal: float = state.linear_velocity.dot(up_dir)
	var v_tangent: Vector3 = state.linear_velocity - up_dir * v_normal
	var tangent_speed: float = v_tangent.length()

	if not _pb_static_hold_active:
		# 走行中に PB ON にした場合は通常の制動力で自然減速させ、低速域でのみ静止摩擦ロックへ移行
		if tangent_speed <= PB_STATIC_HOLD_ENTER_SPEED_MPS:
			_pb_static_hold_active = true
			_pb_hold_anchor_pos = state.transform.origin
		else:
			return
	elif tangent_speed >= PB_STATIC_HOLD_BREAKAWAY_SPEED_MPS:
		_pb_static_hold_active = false
		return

	# 静止摩擦ロック相当: サスペンションの上下・ピッチ/ロール沈み込みは維持しつつ路面接線方向の微速移動とヨーのみ拘束
	var pos_err: Vector3 = state.transform.origin - _pb_hold_anchor_pos
	var err_fwd: float = pos_err.dot(fwd_dir)
	var err_right: float = pos_err.dot(right_dir)
	if absf(err_fwd) > 0.15 or absf(err_right) > 0.15:
		_pb_hold_anchor_pos = state.transform.origin
		err_fwd = 0.0
		err_right = 0.0

	var step_dt: float = maxf(state.step, 1.0 / 120.0)
	var gain: float = minf((1.0 / step_dt) * 0.35, 18.0)
	var hold_vel: Vector3 = (fwd_dir * (-err_fwd) + right_dir * (-err_right)) * gain
	state.linear_velocity = up_dir * v_normal + hold_vel
	var w_up: float = state.angular_velocity.dot(up_dir)
	state.angular_velocity -= up_dir * w_up


func _physics_process(delta: float) -> void:
	if delta <= 0.0:
		return

	var input_state: VehicleInputState = _sample_input(delta)
	DriverRestriction.apply_to_input(input_state, _driver_restriction, get_speed_kmh())
	_copy_last_input_state(input_state)

	_update_steering(input_state.steer, delta)
	_update_powertrain_and_drivetrain(input_state, delta)
	_apply_anti_roll_stabilizer()
	_update_stationary_state(input_state)
	_update_safe_road_checkpoint()
	var step_distance_m: float = 0.0
	if _pending_teleport_frames > 0:
		_last_position = global_position
	else:
		step_distance_m = _update_trip_meter()
	_update_fuel_system(input_state, delta, step_distance_m)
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


func _update_steering(steer_input: float, delta: float) -> void:
	var speed_kmh: float = get_speed_kmh()
	var speed_factor: float = specs.get_speed_steer_factor(speed_kmh)
	var target_steer: float = steer_input * specs.get_max_steer_rad() * speed_factor
	if _damage_mods != null:
		target_steer = target_steer * _damage_mods.max_steer_scale + _legacy_puncture_pull_rad()
	_current_steer_rad = move_toward(_current_steer_rad, target_steer, specs.steer_speed_rad * delta)
	steering = _current_steer_rad


func _apply_anti_roll_stabilizer() -> void:
	var grounded_wheels: int = get_grounded_wheel_count()
	if grounded_wheels == 0:
		return

	var up_vec: Vector3 = global_transform.basis.y.normalized()
	var forward_vec: Vector3 = global_transform.basis.z.normalized()
	var right_vec: Vector3 = global_transform.basis.x.normalized()

	var tilt_cos: float = up_vec.dot(Vector3.UP)
	if tilt_cos < 0.57:
		return

	var roll_sin: float = clampf(right_vec.dot(Vector3.UP), -1.0, 1.0)
	var roll_angle_rad: float = asin(roll_sin)
	var roll_angular_vel: float = angular_velocity.dot(forward_vec)

	var ground_ratio: float = float(grounded_wheels) / 4.0
	var restoring_torque: float = (
		-roll_angle_rad * specs.anti_roll_stiffness
		- roll_angular_vel * specs.anti_roll_damping
	) * ground_ratio
	apply_torque(forward_vec * restoring_torque)


func _update_powertrain_and_drivetrain(input_state: VehicleInputState, delta: float) -> void:
	var forward_speed_mps: float = get_forward_speed_mps()
	var abs_speed_mps: float = absf(forward_speed_mps)
	var wheel_circumference: float = maxf(TAU * specs.wheel_radius_m, 0.1)
	var wheel_rpm: float = (abs_speed_mps / wheel_circumference) * 60.0

	_is_foot_braking = input_state.foot_brake > 0.01
	_is_reversing = transmission.is_reverse()

	var effective_throttle: float = 0.0 if _is_refueling_locked else input_state.throttle
	if _is_refueling_locked and input_state.throttle > 0.05 and _shift_feedback_timer <= 0.0:
		_set_feedback_message("Refueling in progress: cannot drive", 1.8, "FEEDBACK_CANNOT_DRIVE_REFUELING")

	# 燃料が空の場合は即座にエンジンを停止させる
	if fuel_system != null and fuel_system.is_empty() and (powertrain.is_running() or powertrain.is_starting()):
		powertrain.stop_engine()
		_set_feedback_message("Fuel empty! Engine stopped", 3.5, "FEEDBACK_FUEL_EMPTY_STOPPED")

	var drive_engaged: bool = transmission.is_drive_engaged() and powertrain.is_running() and not _is_refueling_locked
	var gear_ratio: float = transmission.get_active_gear_ratio()

	# 1. パワートレイン更新（始動・停止・アイドル・空ぶかし・トルク曲線・レブリミット・エンブレ）
	powertrain.step(delta, effective_throttle, wheel_rpm, drive_engaged, gear_ratio, specs.final_drive_ratio)

	# 2. 自動変速更新（D レンジ時、負荷・勾配・ブレーキ状態を渡す）
	if powertrain.is_running() and not _is_refueling_locked:
		var at := transmission as AutomaticTransmission
		if at != null:
			at.set_driving_context(powertrain.get_load(), get_forward_direction().y, _is_foot_braking)
		transmission.update_gear(delta, forward_speed_mps, effective_throttle, powertrain.get_rpm())
		gear_ratio = transmission.get_active_gear_ratio()

	# 3. 制動力の合算（フットブレーキ / パーキングブレーキ / パーキングロックはすべて独立系統）
	var applied_brake: float = 0.0
	if _is_foot_braking:
		applied_brake = maxf(applied_brake, specs.max_brake_force * input_state.foot_brake * (_damage_mods.brake_torque_scale if _damage_mods != null else 1.0))
	if _is_handbrake_active:
		applied_brake = maxf(applied_brake, specs.handbrake_force)
	if transmission.is_parking_locked() or _is_refueling_locked:
		applied_brake = maxf(applied_brake, specs.parking_lock_force)
	# 静止摩擦保持（PB 停車ロック）またはテレポート同期中は VehicleWheel3D.brake の微速オーバーシュート振動を抑止
	if _pb_static_hold_active or _pending_teleport_frames > 0:
		applied_brake = 0.0

	# 4. 駆動力とエンジンブレーキの適用
	var applied_engine_force: float = 0.0

	if _is_refueling_locked or not powertrain.is_running() or not transmission.is_drive_engaged():
		# 給油中・エンジン停止中・P / N レンジでは駆動力を完全に遮断
		applied_engine_force = 0.0
	elif not _is_foot_braking and not _is_handbrake_active:
		var is_rev: bool = transmission.is_reverse()
		var speed_limit_mps: float = (specs.max_reverse_speed_kmh if is_rev else specs.max_speed_kmh) / 3.6
		var directional_speed_mps: float = -forward_speed_mps if is_rev else forward_speed_mps

		if effective_throttle > 0.01:
			if directional_speed_mps < speed_limit_mps:
				var wheel_torque_nm: float = powertrain.get_output_torque_nm() * gear_ratio * specs.final_drive_ratio
				var raw_force: float = (wheel_torque_nm / maxf(specs.wheel_radius_m, 0.1)) * specs.drivetrain_force_scale
				# 最高速付近でのみ緩やかに減衰
				var speed_fade: float = clampf(1.0 - maxf(directional_speed_mps, 0.0) / maxf(speed_limit_mps, 1.0) * 0.25, 0.35, 1.0)
				applied_engine_force = raw_force * speed_fade * (-1.0 if is_rev else 1.0)
		else:
			# アクセルオフ時: 低速域ではクリープ現象、中高速域ではエンジンブレーキ
			var creep_target_mps: float = specs.creep_target_speed_kmh / 3.6
			if directional_speed_mps < creep_target_mps:
				var creep_ratio: float = clampf(1.0 - maxf(directional_speed_mps, 0.0) / maxf(creep_target_mps, 0.1), 0.15, 1.0)
				applied_engine_force = specs.creep_force * creep_ratio * (-1.0 if is_rev else 1.0)
			else:
				var eb_torque_nm: float = powertrain.get_engine_brake_torque_nm() * gear_ratio * specs.final_drive_ratio
				var eb_brake_force: float = (eb_torque_nm / maxf(specs.wheel_radius_m, 0.1)) * specs.engine_brake_force_scale * 0.018
				applied_brake = maxf(applied_brake, clampf(eb_brake_force, 0.35, 10.0))

	# N レンジ無入力・微速時の自然停止抵抗のみ極小で付与
	if transmission.get_shift_position() == TransmissionBase.ShiftPosition.N and applied_brake == 0.0 and abs_speed_mps < 0.15:
		applied_brake = 0.5

	# 簡易空気抵抗（速度の二乗に比例、高速域の自然な最高速バランスと 4 速巡航を両立）
	var speed_mps: float = linear_velocity.length()
	if speed_mps > 0.5 and specs.aero_drag_coeff > 0.0:
		var aero_force: Vector3 = -linear_velocity.normalized() * (specs.aero_drag_coeff * speed_mps * speed_mps)
		apply_central_force(aero_force)

	if _damage_mods != null:
		applied_engine_force *= _damage_mods.get_drive_torque_scale()
	engine_force = applied_engine_force
	brake = applied_brake
	# パンク輪の転がり抵抗増加（旧物理の近似）
	if _damage_mods != null and not _pb_static_hold_active and _pending_teleport_frames <= 0:
		var legacy_wheels: Array[VehicleWheel3D] = [_wheel_fl, _wheel_fr, _wheel_rl, _wheel_rr]
		for i in range(4):
			if _damage_mods.tire_punctured[i] and legacy_wheels[i] != null:
				legacy_wheels[i].brake = maxf(legacy_wheels[i].brake, 0.6)


func _update_fuel_system(input_state: VehicleInputState, delta: float, step_distance_m: float) -> void:
	if fuel_system == null or powertrain == null or transmission == null:
		return

	var effective_throttle: float = 0.0 if _is_refueling_locked else input_state.throttle
	var drive_engaged: bool = transmission.is_drive_engaged() and powertrain.is_running() and not _is_refueling_locked

	fuel_system.step(
		delta,
		powertrain.ignition_state,
		powertrain.get_rpm(),
		effective_throttle,
		powertrain.get_load(),
		powertrain.get_output_torque_nm(),
		drive_engaged,
		get_display_speed_kmh(),
		_is_stationary,
		step_distance_m
	)

	if fuel_system.is_empty() and (powertrain.is_running() or powertrain.is_starting()):
		powertrain.stop_engine()
		engine_force = 0.0
		_set_feedback_message("Fuel empty! Engine stopped", 3.5, "FEEDBACK_FUEL_EMPTY_STOPPED")


func _update_stationary_state(input_state: VehicleInputState) -> void:
	var horiz_speed_mps: float = get_horizontal_speed_mps()
	var is_actively_driving: bool = (
		powertrain.is_running()
		and transmission.is_drive_engaged()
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
	if _world_builder == null or _pending_teleport_frames > 0:
		return
	# 走行中かつ 4 輪接地・非横転・傾き 18 度未満・道路内側マージン内のときのみ最新安全復帰地点を記録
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

	# 道路端ギリギリ（脱輪直前）や道路終端での危険な記録を防止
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

	# 道路進行方向ベクトルを車両の走行向きに合わせて正負整合させる
	var horiz_pref_fwd := Vector3(preferred_forward.x, 0.0, preferred_forward.z)
	if horiz_pref_fwd.length_squared() > 0.0001 and horiz_pref_fwd.normalized().dot(horiz_road_fwd) < 0.0:
		horiz_road_fwd = -horiz_road_fwd

	var target_yaw: float = atan2(horiz_road_fwd.x, horiz_road_fwd.z)
	var level_basis: Basis = Basis.from_euler(Vector3(0.0, target_yaw, 0.0)).orthonormalized()

	var target_pos := Vector3(road_center.x, road_y + ROAD_RECOVERY_CLEARANCE_Y, road_center.z)
	# 対面 2 車線道路では日本仕様（左側通行・右ハンドル）に基づき進行方向の左側車線中央へ寄せて反対車線復帰を防止
	if lane_count >= 2 and road_width >= 8.0:
		var left_vec: Vector3 = Vector3.UP.cross(horiz_road_fwd).normalized()
		var lane_offset: float = clampf(road_width * 0.22, 1.4, 2.2)
		var lane_pos: Vector3 = target_pos + left_vec * lane_offset
		if _world_builder == null or _world_builder.is_on_road(lane_pos):
			target_pos = lane_pos

	return Transform3D(level_basis, target_pos)


func _update_trip_meter() -> float:
	var current_pos: Vector3 = global_position
	var delta_vec: Vector3 = current_pos - _last_position
	var horiz_dist: float = Vector2(delta_vec.x, delta_vec.z).length()
	var total_dist: float = delta_vec.length()
	var added_dist: float = 0.0

	if not _is_stationary and horiz_dist >= TRIP_MIN_HORIZONTAL_STEP_M and total_dist < 5.0:
		_trip_distance_m += total_dist
		_odometer_m += total_dist
		added_dist = total_dist
	_last_position = current_pos
	return added_dist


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
	if not engaged:
		_pb_static_hold_active = false
	_last_input_state.handbrake = engaged
	if _input_handler != null:
		_input_handler.sync_handbrake_state(engaged)
	if changed:
		parking_brake_changed.emit(_is_handbrake_active)


func is_parking_brake_engaged() -> bool:
	return _is_handbrake_active


func is_parking_brake_static_hold_active() -> bool:
	return _pb_static_hold_active


func _is_engine_interlock_stopped() -> bool:
	return _is_stationary and get_horizontal_speed_mps() < ENGINE_INTERLOCK_MAX_SPEED_MPS


func toggle_engine() -> void:
	if powertrain == null or _is_input_blocked:
		return
	if powertrain.ignition_state == PowertrainBase.IgnitionState.OFF:
		try_start_engine()
	else:
		try_stop_engine()


func try_start_engine() -> Dictionary:
	if powertrain == null or _is_input_blocked:
		return {"ok": false, "reason_key": ""}
	if powertrain.is_running() or powertrain.is_starting():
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
	if transmission != null and transmission.get_shift_position() != TransmissionBase.ShiftPosition.P:
		_set_feedback_message("Shift to P to start engine", 2.4, "FEEDBACK_ENGINE_START_NEED_P")
		return {"ok": false, "reason_key": "FEEDBACK_ENGINE_START_NEED_P"}
	var input_state: VehicleInputState = _sample_input(0.0)
	if input_state.foot_brake <= ENGINE_START_MIN_BRAKE_INPUT:
		_set_feedback_message("Press Brake (S) to start engine", 2.4, "FEEDBACK_ENGINE_START_NEED_BRAKE")
		return {"ok": false, "reason_key": "FEEDBACK_ENGINE_START_NEED_BRAKE"}

	powertrain.start_engine()
	_shift_feedback_message = ""
	_shift_feedback_key = ""
	_shift_feedback_timer = 0.0
	return {"ok": true, "reason_key": ""}


func try_stop_engine() -> Dictionary:
	if powertrain == null or _is_input_blocked:
		return {"ok": false, "reason_key": ""}
	if powertrain.ignition_state == PowertrainBase.IgnitionState.OFF:
		return {"ok": true, "reason_key": ""}
	if not _is_engine_interlock_stopped():
		_set_feedback_message("Stop vehicle before stopping engine", 2.4, "FEEDBACK_ENGINE_STOP_NEED_STOP")
		return {"ok": false, "reason_key": "FEEDBACK_ENGINE_STOP_NEED_STOP"}
	if transmission != null and transmission.get_shift_position() != TransmissionBase.ShiftPosition.P:
		_set_feedback_message("Shift to P to stop engine", 2.4, "FEEDBACK_ENGINE_STOP_NEED_P")
		return {"ok": false, "reason_key": "FEEDBACK_ENGINE_STOP_NEED_P"}

	powertrain.stop_engine()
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



# ---------------------------------------------------------------- Phase 9-E 損傷・運転制限

## 損傷係数の適用（VehicleDamageController から変化時のみ呼ばれる）。基準 Resource は変更しない。
func apply_damage_modifiers(mods: VehicleDamageModifiers) -> void:
	_damage_mods = mods
	_apply_legacy_wheel_damage()
	if _light_controller != null:
		_light_controller.set_broken_lamps(mods.broken_lamps if mods != null else {})
	if _visuals != null and _visuals.has_method("set_tire_flat_states") and mods != null:
		_visuals.call("set_tire_flat_states", mods.tire_punctured)
	if mods != null and not mods.engine_operable and powertrain != null and (powertrain.is_running() or powertrain.is_starting()):
		powertrain.stop_engine()
		_set_feedback_message("Engine stalled: engine damaged", 3.0, "FEEDBACK_ENGINE_DAMAGED_STALL")


func get_damage_modifiers() -> VehicleDamageModifiers:
	return _damage_mods


func set_driver_restriction(level: int) -> void:
	_driver_restriction = clampi(level, DriverRestriction.NONE, DriverRestriction.INCAPACITATED)


func get_driver_restriction() -> int:
	return _driver_restriction


## 旧物理（VehicleBody3D）の近似適用: 車輪摩擦・サスペンション・半径を基準値からの倍率で設定する。
## 転がり抵抗の増加はパンク輪の微小ブレーキ、アライメント狂い・パンクの引っ張りは操舵オフセットで近似する。
func _apply_legacy_wheel_damage() -> void:
	var wheels: Array[VehicleWheel3D] = [_wheel_fl, _wheel_fr, _wheel_rl, _wheel_rr]
	if _legacy_wheel_bases.is_empty():
		for w in wheels:
			if w == null:
				_legacy_wheel_bases.append({})
				continue
			_legacy_wheel_bases.append({
				"friction": w.wheel_friction_slip, "stiffness": w.suspension_stiffness,
				"comp": w.damping_compression, "relax": w.damping_relaxation, "radius": w.wheel_radius,
			})
	var mods: VehicleDamageModifiers = _damage_mods if _damage_mods != null else VehicleDamageModifiers.new()
	for i in range(4):
		var w: VehicleWheel3D = wheels[i]
		var base: Dictionary = _legacy_wheel_bases[i]
		if w == null or base.is_empty():
			continue
		w.wheel_friction_slip = float(base["friction"]) * clampf(mods.tire_mu_scale[i], 0.3, 1.0)
		w.suspension_stiffness = float(base["stiffness"]) * clampf(mods.spring_scale, 0.55, 1.0)
		w.damping_compression = float(base["comp"]) * clampf(mods.damper_scale, 0.35, 1.0)
		w.damping_relaxation = float(base["relax"]) * clampf(mods.damper_scale, 0.35, 1.0)
		w.wheel_radius = maxf(float(base["radius"]) + clampf(mods.tire_radius_offset_m[i], -0.05, 0.0), 0.1)


func _legacy_puncture_pull_rad() -> float:
	if _damage_mods == null:
		return 0.0
	var pull: float = _damage_mods.steer_pull_rad
	# 左（+X）側のパンクは左へ、右側は右へ引っ張られる（操舵入力の正は左）
	for i in range(4):
		if _damage_mods.tire_punctured[i]:
			pull += deg_to_rad(1.2) * (1.0 if i % 2 == 0 else -1.0)
	return pull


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
	if locked:
		engine_force = 0.0


func is_refueling_locked() -> bool:
	return _is_refueling_locked


func request_shift_towards_p() -> bool:
	return _perform_shift_step(-1)


func request_shift_towards_d() -> bool:
	return _perform_shift_step(1)


func request_shift_position(target_pos: TransmissionBase.ShiftPosition) -> bool:
	if transmission == null or _is_input_blocked:
		return false
	if _is_refueling_locked:
		_set_feedback_message("Cannot shift gear while refueling", 2.2, "FEEDBACK_CANNOT_SHIFT_REFUELING")
		return false
	if DriverRestriction.blocks_leaving_park(_driver_restriction) and transmission.get_shift_position() == TransmissionBase.ShiftPosition.P and target_pos != TransmissionBase.ShiftPosition.P:
		_set_feedback_message("Cannot shift out of P: driver injured", 2.4, "FEEDBACK_SHIFT_LOCKED_INJURED")
		return false
	var input_state: VehicleInputState = _sample_input()
	var ok: bool = (transmission as AutomaticTransmission).request_shift_position(
		target_pos,
		get_forward_speed_mps(),
		input_state.foot_brake > 0.05
	)
	_handle_shift_result(ok)
	return ok


func _perform_shift_step(direction: int) -> bool:
	if transmission == null or _is_input_blocked:
		return false
	if _is_refueling_locked:
		_set_feedback_message("Cannot shift gear while refueling", 2.2, "FEEDBACK_CANNOT_SHIFT_REFUELING")
		return false
	if DriverRestriction.blocks_leaving_park(_driver_restriction) and transmission.get_shift_position() == TransmissionBase.ShiftPosition.P and direction > 0:
		_set_feedback_message("Cannot shift out of P: driver injured", 2.4, "FEEDBACK_SHIFT_LOCKED_INJURED")
		return false
	var input_state: VehicleInputState = _sample_input()
	var ok: bool = transmission.request_shift_step(
		direction,
		get_forward_speed_mps(),
		input_state.foot_brake > 0.05
	)
	_handle_shift_result(ok)
	return ok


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
## 公開インターフェース（カメラ・HUD・ワールド・テストから利用）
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

	engine_force = 0.0
	steering = 0.0
	_current_steer_rad = 0.0
	_is_foot_braking = false
	_is_assist_brake_light_requested = false
	_is_reversing = false
	_is_stationary = true
	_pb_static_hold_active = false

	if transmission != null:
		transmission.shift_position = TransmissionBase.ShiftPosition.P
		transmission.current_gear = 0
		transmission.last_shift_feedback = ""
		var at := transmission as AutomaticTransmission
		if at != null:
			at.reset_shift_memory()

	set_parking_brake_engaged(true)
	brake = 0.0

	if _input_handler != null and not _input_handler.use_external_input:
		_input_handler.reset_keyboard_throttle()

	# Node3D と PhysicsServer3D の両方を即時同期し、次物理ステップでも巻き戻らないよう確定適用
	_teleport_body_immediate(recovery_xform)
	_last_position = global_position

	# 復帰後の実座標・物理サーバー座標・道路上判定を実検証してからメッセージを決定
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
	engine_force = 0.0
	steering = 0.0
	_pb_static_hold_active = false
	if transmission != null:
		transmission.shift_position = TransmissionBase.ShiftPosition.P
		transmission.current_gear = 0
		transmission.last_shift_feedback = ""
		var at_srv := transmission as AutomaticTransmission
		if at_srv != null:
			at_srv.reset_shift_memory()
	set_parking_brake_engaged(true)
	if stop_engine_now:
		if powertrain != null:
			powertrain.stop_engine()
	_teleport_body_immediate(safe_xform)
	_last_position = global_position
	brake = 0.0
	_update_lights(0.0)
	_sync_visuals()
	return {"ok": true, "xform": safe_xform}


func _teleport_body_immediate(target_xform: Transform3D) -> void:
	var clean_xform := Transform3D(target_xform.basis.orthonormalized(), target_xform.origin)
	global_transform = clean_xform
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	if is_inside_tree():
		var rid: RID = get_rid()
		if rid.is_valid():
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, clean_xform)
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_SLEEPING, false)
	sleeping = false
	_pb_static_hold_active = false
	_pending_teleport_xform = clean_xform
	_pending_teleport_frames = 1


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
	# 車体底面が坂道や路面に干渉しない高さ (+0.88m 中心、底面 +0.52m) で障害物のみ検査
	query.transform = xform * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.88, 0.0))
	query.exclude = [get_rid()]
	var hits: Array[Dictionary] = space_state.intersect_shape(query, 1)
	return hits.is_empty()


func _compute_safe_recovery_transform(base_xform: Transform3D) -> Transform3D:
	# 水平化・道路進行方向へ整合
	var raw_fwd: Vector3 = base_xform.basis.z
	var horiz_fwd := Vector3(raw_fwd.x, 0.0, raw_fwd.z)
	if horiz_fwd.length_squared() < 0.0001:
		horiz_fwd = Vector3(0.0, 0.0, 1.0)
	else:
		horiz_fwd = horiz_fwd.normalized()
	var level_basis: Basis = Basis.from_euler(Vector3(0.0, atan2(horiz_fwd.x, horiz_fwd.z), 0.0)).orthonormalized()

	var px: float = clampf(base_xform.origin.x, -SAFE_WORLD_HALF_EXTENT_M, SAFE_WORLD_HALF_EXTENT_M)
	var pz: float = clampf(base_xform.origin.z, -SAFE_WORLD_HALF_EXTENT_M, SAFE_WORLD_HALF_EXTENT_M)
	var base_y: float = clampf(base_xform.origin.y, SAFE_MIN_Y_M, SAFE_MAX_Y_M)
	var safe_y: float = maxf(base_y, ROAD_RECOVERY_CLEARANCE_Y)

	# 車両接地面 5 点で下向きレイキャストを行い、路面・坂道・障害物への埋没を防止する
	if is_inside_tree() and get_world_3d() != null:
		var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
		if space_state != null:
			var sample_offsets: Array[Vector3] = [
				Vector3.ZERO,
				Vector3(0.0, 0.0, 1.5),
				Vector3(0.0, 0.0, -1.5),
				Vector3(0.7, 0.0, 0.0),
				Vector3(-0.7, 0.0, 0.0),
			]
			var found_hit: bool = false
			var max_hit_y: float = -INF
			var ray_top_y: float = base_y + 2.5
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
					if hy <= base_y + 2.0:
						found_hit = true
						max_hit_y = maxf(max_hit_y, hy)
			if found_hit:
				safe_y = clampf(max_hit_y + ROAD_RECOVERY_CLEARANCE_Y, -0.5, SAFE_MAX_Y_M)

	return Transform3D(level_basis, Vector3(px, safe_y, pz))


## -----------------------------------------------------------------------------
## セーブ・ロード連携インターフェース（v0.0.6）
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
		"odometer_m": _odometer_m,
		"trip_m": _trip_distance_m,
		"handbrake_active": _is_handbrake_active,
		"headlights_on": _headlights_on,
	}


func apply_save_state(data: Dictionary) -> void:
	if data.is_empty():
		return

	if data.has("owned_vehicle_id"):
		owned_vehicle_id = str(data.get("owned_vehicle_id", owned_vehicle_id))

	var saved_odo: float = float(data.get("odometer_m", _odometer_m))
	if not (is_nan(saved_odo) or is_inf(saved_odo)):
		_odometer_m = maxf(saved_odo, 0.0)

	var saved_trip: float = float(data.get("trip_m", _trip_distance_m))
	if not (is_nan(saved_trip) or is_inf(saved_trip)):
		_trip_distance_m = maxf(saved_trip, 0.0)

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

	# 安全な位置・姿勢を算出（ワールド範囲クランプ・埋没/空中防止・極端な傾き補正）
	var safe_pos: Vector3 = _compute_safe_restore_position(data.get("position", {}))
	var safe_basis: Basis = _compute_safe_restore_basis(data.get("rotation_euler", {}))

	# ロード直後は必ず安全状態（速度ゼロ・角速度ゼロ・エンジンOFF・Pレンジ）で復元
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	engine_force = 0.0
	var lock_force: float = specs.parking_lock_force if specs != null else 115.0
	var pb_force: float = specs.handbrake_force if specs != null else 95.0
	brake = maxf(lock_force, pb_force) if _is_handbrake_active else lock_force
	steering = 0.0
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

	if powertrain != null:
		powertrain.stop_engine()
		powertrain.current_rpm = 0.0

	if transmission != null:
		transmission.shift_position = TransmissionBase.ShiftPosition.P
		transmission.current_gear = 0
		transmission.last_shift_feedback = ""
		var at := transmission as AutomaticTransmission
		if at != null:
			at.reset_shift_memory()

	_teleport_body_immediate(Transform3D(safe_basis, safe_pos))
	_last_position = global_position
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
	py = clampf(py, SAFE_MIN_Y_M, SAFE_MAX_Y_M)

	# 地面レイキャストで埋没・空中出現を防止（スロープ上の復元にも対応）
	if is_inside_tree() and get_world_3d() != null:
		var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
		if space_state != null:
			var ray_from := Vector3(px, py + 2.5, pz)
			var ray_to := Vector3(px, -2.0, pz)
			var query := PhysicsRayQueryParameters3D.create(ray_from, ray_to)
			query.exclude = [get_rid()]
			var hit: Dictionary = space_state.intersect_ray(query)
			if not hit.is_empty():
				var hit_y: float = (hit["position"] as Vector3).y
				if py < hit_y + SAFE_MIN_Y_M:
					py = hit_y + SAFE_MIN_Y_M
				elif py > hit_y + 1.5:
					py = hit_y + 0.28

	return Vector3(px, py, pz)


func _compute_safe_restore_basis(rot_variant: Variant) -> Basis:
	if not (rot_variant is Dictionary):
		return _spawn_transform.basis.orthonormalized()
	var d := rot_variant as Dictionary
	var rx: float = float(d.get("x", 0.0))
	var ry: float = float(d.get("y", 0.0))
	var rz: float = float(d.get("z", 0.0))
	if is_nan(rx) or is_inf(rx) or is_nan(ry) or is_inf(ry) or is_nan(rz) or is_inf(rz):
		return _spawn_transform.basis.orthonormalized()
	# 横転や極端な傾斜状態でセーブ/破損していた場合は水平へ安全補正（通常坂道のみ許容）
	var safe_pitch: float = 0.0 if absf(rx) > 0.45 else clampf(rx, -0.22, 0.22)
	var safe_roll: float = 0.0 if absf(rz) > 0.45 else clampf(rz, -0.15, 0.15)
	return Basis.from_euler(Vector3(safe_pitch, ry, safe_roll)).orthonormalized()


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
	return powertrain != null and powertrain.is_running()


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
	return _odometer_m / 1000.0


func get_odometer_m() -> float:
	return _odometer_m


func is_parking_locked() -> bool:
	return transmission != null and transmission.is_parking_locked()


func get_trip_km() -> float:
	return _trip_distance_m / 1000.0


func get_trip_m() -> float:
	return _trip_distance_m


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


func get_roll_angle_deg() -> float:
	var right_vec: Vector3 = global_transform.basis.x.normalized()
	return rad_to_deg(asin(clampf(right_vec.dot(Vector3.UP), -1.0, 1.0)))


func get_up_alignment() -> float:
	return global_transform.basis.y.normalized().dot(Vector3.UP)


func is_rolled_over() -> bool:
	return get_up_alignment() < 0.5


func get_grounded_wheel_count() -> int:
	var count: int = 0
	for wheel in [_wheel_fl, _wheel_fr, _wheel_rl, _wheel_rr]:
		if wheel != null and wheel.is_in_contact():
			count += 1
	return count


func get_drivetrain_summary() -> Dictionary:
	return {
		"fl_traction": _wheel_fl != null and _wheel_fl.use_as_traction,
		"fr_traction": _wheel_fr != null and _wheel_fr.use_as_traction,
		"rl_traction": _wheel_rl != null and _wheel_rl.use_as_traction,
		"rr_traction": _wheel_rr != null and _wheel_rr.use_as_traction,
		"fl_steering": _wheel_fl != null and _wheel_fl.use_as_steering,
		"fr_steering": _wheel_fr != null and _wheel_fr.use_as_steering,
		"rl_steering": _wheel_rl != null and _wheel_rl.use_as_steering,
		"rr_steering": _wheel_rr != null and _wheel_rr.use_as_steering,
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
