class_name FollowCamera
extends Camera3D
## 後方追従カメラ（CHASE）と運転席カメラ（DRIVER）の切り替え・自由見回し管理コントローラ
##
## - CHASE 視点: 車両周囲を見回せるオービット対応＋地面/障害物貫通防止＋一定時間後自動正面復帰
## - DRIVER 視点: DriverCameraRig 回転によるコクピット内首振り（角度制限・正面復帰対応）
## - ON_FOOT 時は set_camera_enabled(false) で非アクティブ化し、徒歩カメラへ制御を譲る

enum CameraMode {
	CHASE,
	DRIVER,
}

signal camera_mode_changed(mode_name: String)

@export var target_vehicle_path: NodePath
@export var chase_distance: float = 6.4
@export var chase_height: float = 2.5
@export var look_ahead_distance: float = 3.5
@export var position_lerp_speed: float = 7.5
@export var rotation_lerp_speed: float = 8.5
@export var chase_fov: float = 70.0
@export var driver_fov: float = 74.0
@export var chase_near: float = 0.15
@export var driver_near: float = 0.05

@export_group("Free Look Settings (Phase 9-C)")
@export var look_enabled: bool = true
@export var mouse_sensitivity: float = 0.0024
@export var gamepad_look_speed_rad_s: float = 2.2
@export var look_stick_deadzone: float = 0.15
@export var driver_yaw_max_deg: float = 105.0
@export var driver_pitch_min_deg: float = -35.0
@export var driver_pitch_max_deg: float = 45.0
@export var driver_auto_return_enabled: bool = false
@export var chase_pitch_min_deg: float = -15.0
@export var chase_pitch_max_deg: float = 45.0
@export var chase_auto_return_enabled: bool = true
@export var chase_auto_return_delay_sec: float = 2.0
@export var chase_auto_return_speed_rad_s: float = 2.2
@export var chase_auto_return_min_speed_mps: float = 1.5
@export var chase_obstacle_margin_m: float = 0.28
@export var chase_min_ground_clearance_m: float = 0.35

var _target_vehicle: PlayableVehicle
var _driver_camera: Camera3D
var _driver_camera_rig: Node3D
var _input_mode_manager: InputModeManager
var _mode: CameraMode = CameraMode.CHASE
var _initialized: bool = false
var _camera_enabled: bool = true

var _driver_look: PlayerLookInput = PlayerLookInput.new()
var _chase_look: PlayerLookInput = PlayerLookInput.new()
var _chase_idle_timer: float = 0.0
var _driver_idle_timer: float = 0.0


func _ready() -> void:
	if not target_vehicle_path.is_empty():
		var body := get_node_or_null(target_vehicle_path) as RigidBody3D
		if body != null:
			_target_vehicle = PlayableVehicle.from_body(body)
	_bind_driver_camera()
	_apply_mode_camera_settings()
	snap_to_target()


func set_target_vehicle(vehicle: PlayableVehicle) -> void:
	_target_vehicle = vehicle
	_bind_driver_camera()
	recenter_look()
	_apply_mode_camera_settings()
	snap_to_target()


func bind_input_mode_manager(manager: InputModeManager) -> void:
	_input_mode_manager = manager


func set_camera_enabled(enabled: bool) -> void:
	_camera_enabled = enabled
	_driver_look.clear_pending_deltas()
	_chase_look.clear_pending_deltas()
	if not enabled:
		current = false
		if _driver_camera != null:
			_driver_camera.current = false
		return
	_apply_mode_camera_settings()
	if _mode == CameraMode.CHASE:
		snap_to_target()


func is_camera_enabled() -> bool:
	return _camera_enabled


func _bind_driver_camera() -> void:
	_driver_camera = _target_vehicle.get_driver_camera() if _target_vehicle != null else null
	_driver_camera_rig = _target_vehicle.get_driver_camera_rig() if _target_vehicle != null else null
	if _driver_camera != null:
		_driver_camera.set_cull_mask_value(1, true)
		_driver_camera.set_cull_mask_value(2, false)
		_driver_camera.fov = driver_fov
		_driver_camera.near = driver_near
	if _driver_camera_rig != null:
		_driver_camera_rig.rotation = Vector3.ZERO


func _is_driving_camera_controllable() -> bool:
	if not _camera_enabled or get_tree().paused:
		return false
	if _target_vehicle != null and _target_vehicle.is_input_blocked():
		return false
	if _input_mode_manager != null and not _input_mode_manager.is_driving_look_allowed():
		return false
	return true


func _unhandled_input(event: InputEvent) -> void:
	if not _is_driving_camera_controllable():
		return

	if event is InputEventMouseMotion:
		if not look_enabled:
			return
		var mm := event as InputEventMouseMotion
		if DisplayServer.get_name() == "headless" or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			if _mode == CameraMode.DRIVER:
				_driver_look.add_mouse_motion(mm.relative)
				_driver_idle_timer = 0.0
			else:
				_chase_look.add_mouse_motion(mm.relative)
				_chase_idle_timer = 0.0
		return

	if InputMap.has_action("camera_recenter") and event.is_action_pressed("camera_recenter", false):
		recenter_look()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("camera_toggle", false):
		if _input_mode_manager == null or _input_mode_manager.is_camera_toggle_allowed():
			toggle_mode()
			get_viewport().set_input_as_handled()


func toggle_mode() -> void:
	if _mode == CameraMode.CHASE:
		set_mode(CameraMode.DRIVER)
	else:
		set_mode(CameraMode.CHASE)


func set_mode(new_mode: CameraMode) -> void:
	_mode = new_mode
	_driver_look.clear_pending_deltas()
	_chase_look.clear_pending_deltas()
	_apply_mode_camera_settings()
	if _mode == CameraMode.CHASE:
		snap_to_target()
	camera_mode_changed.emit(get_mode_name())


func recenter_look() -> void:
	_driver_look.reset(0.0, 0.0)
	_chase_look.reset(0.0, 0.0)
	_chase_idle_timer = 0.0
	_driver_idle_timer = 0.0
	if _driver_camera_rig != null:
		_driver_camera_rig.rotation = Vector3.ZERO


func inject_mouse_look(relative_px: Vector2) -> void:
	if not look_enabled:
		return
	if _mode == CameraMode.DRIVER:
		_driver_look.add_mouse_motion(relative_px)
		_driver_idle_timer = 0.0
	else:
		_chase_look.add_mouse_motion(relative_px)
		_chase_idle_timer = 0.0


func set_external_look_stick(stick: Vector2) -> void:
	if _mode == CameraMode.DRIVER:
		_driver_look.set_external_look_stick(stick)
		_driver_idle_timer = 0.0
	else:
		_chase_look.set_external_look_stick(stick)
		_chase_idle_timer = 0.0


func clear_external_look_stick() -> void:
	_driver_look.clear_external_look_stick()
	_chase_look.clear_external_look_stick()


func get_look_angles_deg() -> Vector2:
	var active: PlayerLookInput = _driver_look if _mode == CameraMode.DRIVER else _chase_look
	return Vector2(rad_to_deg(active.yaw_rad), rad_to_deg(active.pitch_rad))


func get_mode_name() -> String:
	return "Chase" if _mode == CameraMode.CHASE else "Driver"


func get_active_camera() -> Camera3D:
	if _mode == CameraMode.DRIVER and _driver_camera != null:
		return _driver_camera
	return self


func _apply_mode_camera_settings() -> void:
	set_cull_mask_value(1, true)
	set_cull_mask_value(2, true)
	fov = chase_fov
	near = chase_near

	if not _camera_enabled:
		current = false
		if _driver_camera != null:
			_driver_camera.current = false
		return

	if _mode == CameraMode.DRIVER and _driver_camera != null:
		_driver_camera.set_cull_mask_value(1, true)
		_driver_camera.set_cull_mask_value(2, false)
		_driver_camera.fov = driver_fov
		_driver_camera.near = driver_near
		current = false
		_driver_camera.current = true
	else:
		if _driver_camera != null:
			_driver_camera.current = false
		current = true


func snap_to_target() -> void:
	if _target_vehicle == null:
		return
	var anchor: Transform3D = _target_vehicle.get_follow_anchor_transform()
	var forward: Vector3 = _target_vehicle.get_forward_direction()
	var horizontal_forward := Vector3(forward.x, 0.0, forward.z)
	if horizontal_forward.length_squared() < 0.001:
		horizontal_forward = Vector3.BACK
	else:
		horizontal_forward = horizontal_forward.normalized()
	var pose: Dictionary = _compute_chase_desired_pose(anchor.origin, horizontal_forward)
	global_position = pose["position"]
	look_at(pose["target"], Vector3.UP)
	_initialized = true


func _physics_process(delta: float) -> void:
	if _target_vehicle == null:
		return
	if not _initialized:
		snap_to_target()
		return

	var controllable: bool = look_enabled and _is_driving_camera_controllable()
	_step_look_inputs(delta, controllable)

	if _driver_camera_rig != null:
		_driver_camera_rig.rotation = Vector3(_driver_look.pitch_rad, _driver_look.yaw_rad, 0.0)

	var anchor: Transform3D = _target_vehicle.get_follow_anchor_transform()
	var forward: Vector3 = _target_vehicle.get_forward_direction()
	var horizontal_forward: Vector3 = Vector3(forward.x, 0.0, forward.z)
	if horizontal_forward.length_squared() < 0.001:
		horizontal_forward = Vector3.BACK
	else:
		horizontal_forward = horizontal_forward.normalized()

	var pose: Dictionary = _compute_chase_desired_pose(anchor.origin, horizontal_forward)
	var desired_pos: Vector3 = pose["position"]
	var desired_target: Vector3 = pose["target"]

	if _mode == CameraMode.DRIVER or not _camera_enabled:
		global_position = desired_pos
		look_at(desired_target, Vector3.UP)
		return

	var pos_weight: float = 1.0 - exp(-position_lerp_speed * delta)
	global_position = global_position.lerp(desired_pos, pos_weight)

	var desired_tf: Transform3D = global_transform.looking_at(desired_target, Vector3.UP)
	var rot_weight: float = 1.0 - exp(-rotation_lerp_speed * delta)
	global_basis = global_basis.orthonormalized().slerp(desired_tf.basis.orthonormalized(), rot_weight)


func _step_look_inputs(delta: float, controllable: bool) -> void:
	if _mode == CameraMode.DRIVER:
		var had_input: bool = controllable and (_has_look_activity(_driver_look))
		_driver_look.step_look(
			delta,
			mouse_sensitivity,
			gamepad_look_speed_rad_s,
			look_stick_deadzone,
			deg_to_rad(driver_pitch_min_deg),
			deg_to_rad(driver_pitch_max_deg),
			controllable
		)
		var max_yaw: float = deg_to_rad(clampf(driver_yaw_max_deg, 10.0, 170.0))
		_driver_look.yaw_rad = clampf(_driver_look.yaw_rad, -max_yaw, max_yaw)
		if had_input:
			_driver_idle_timer = 0.0
		else:
			_driver_idle_timer += delta
			if driver_auto_return_enabled and _driver_idle_timer >= chase_auto_return_delay_sec:
				_driver_look.yaw_rad = move_toward(_driver_look.yaw_rad, 0.0, chase_auto_return_speed_rad_s * delta)
				_driver_look.pitch_rad = move_toward(_driver_look.pitch_rad, 0.0, chase_auto_return_speed_rad_s * delta)
	else:
		var had_chase_input: bool = controllable and (_has_look_activity(_chase_look))
		_chase_look.step_look(
			delta,
			mouse_sensitivity,
			gamepad_look_speed_rad_s,
			look_stick_deadzone,
			deg_to_rad(chase_pitch_min_deg),
			deg_to_rad(chase_pitch_max_deg),
			controllable
		)
		if had_chase_input:
			_chase_idle_timer = 0.0
		else:
			_chase_idle_timer += delta
			var veh_spd: float = _target_vehicle.get_horizontal_speed_mps() if _target_vehicle != null else 0.0
			if chase_auto_return_enabled and _chase_idle_timer >= chase_auto_return_delay_sec and veh_spd >= chase_auto_return_min_speed_mps:
				_chase_look.yaw_rad = move_toward(_chase_look.yaw_rad, 0.0, chase_auto_return_speed_rad_s * delta)
				_chase_look.pitch_rad = move_toward(_chase_look.pitch_rad, 0.0, chase_auto_return_speed_rad_s * delta)


func _has_look_activity(look: PlayerLookInput) -> bool:
	if look._pending_mouse_delta.length_squared() > 0.001:
		return true
	return look.sample_right_stick(look_stick_deadzone).length_squared() > 0.001


func _compute_chase_desired_pose(anchor_origin: Vector3, horizontal_forward: Vector3) -> Dictionary:
	var base_offset: Vector3 = -horizontal_forward * chase_distance + Vector3.UP * chase_height
	var yaw_basis := Basis(Vector3.UP, _chase_look.yaw_rad)
	var rotated_fwd: Vector3 = (yaw_basis * horizontal_forward).normalized()
	var side_axis: Vector3 = rotated_fwd.cross(Vector3.UP).normalized()
	if side_axis.length_squared() < 0.0001:
		side_axis = Vector3.RIGHT
	var pitch_basis := Basis(side_axis, -_chase_look.pitch_rad)
	var orbit_offset: Vector3 = pitch_basis * (yaw_basis * base_offset)

	var desired_pos: Vector3 = anchor_origin + orbit_offset
	var desired_target: Vector3 = anchor_origin + rotated_fwd * look_ahead_distance

	# 地面・建物・障害物とのカメラ貫通対策
	if _target_vehicle != null and _target_vehicle.body != null and _target_vehicle.body.is_inside_tree() and _target_vehicle.body.get_world_3d() != null:
		var space_state: PhysicsDirectSpaceState3D = _target_vehicle.body.get_world_3d().direct_space_state
		if space_state != null:
			var ray_q := PhysicsRayQueryParameters3D.create(anchor_origin, desired_pos)
			ray_q.collision_mask = 1
			ray_q.exclude = [_target_vehicle.body.get_rid()]
			var hit: Dictionary = space_state.intersect_ray(ray_q)
			if not hit.is_empty():
				var hit_pos: Vector3 = hit["position"] as Vector3
				var ray_dir: Vector3 = (desired_pos - anchor_origin)
				var ray_len: float = ray_dir.length()
				if ray_len > 0.001:
					var hit_dist: float = anchor_origin.distance_to(hit_pos)
					var safe_dist: float = maxf(hit_dist - chase_obstacle_margin_m, 1.2)
					if safe_dist < ray_len:
						desired_pos = anchor_origin + (ray_dir / ray_len) * safe_dist

		var min_cam_y: float = _target_vehicle.body.global_position.y + chase_min_ground_clearance_m
		if desired_pos.y < min_cam_y:
			desired_pos.y = min_cam_y

	return {
		"position": desired_pos,
		"target": desired_target,
	}
