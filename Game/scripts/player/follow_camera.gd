class_name FollowCamera
extends Camera3D
## 後方追従カメラ（CHASE）と運転席カメラ（DRIVER）の切り替えを管理するコントローラ
##
## - CHASE 視点: 本カメラがワールド空間上で滑らかに後方追従する（v0.0.1〜v0.0.2 の良好な追従感を維持）。
## - DRIVER 視点: 車両ローカルの専用アンカー（DriverSeatMarker/DriverCameraRig/DriverCamera）へ
##   アクティブカメラを切り替えることで、遅延追従や物理/描画フレーム差による振動を構造上ゼロにする。
##   将来の首振り・ミラー確認・頭部揺れは DriverCameraRig のローカル変換で拡張可能。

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

var _target_vehicle: PlayableVehicle
var _driver_camera: Camera3D
var _mode: CameraMode = CameraMode.CHASE
var _initialized: bool = false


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
	_apply_mode_camera_settings()
	snap_to_target()


func _bind_driver_camera() -> void:
	_driver_camera = _target_vehicle.get_driver_camera() if _target_vehicle != null else null
	if _driver_camera != null:
		_driver_camera.set_cull_mask_value(1, true)
		_driver_camera.set_cull_mask_value(2, false)
		_driver_camera.fov = driver_fov
		_driver_camera.near = driver_near


func _unhandled_input(event: InputEvent) -> void:
	if get_tree().paused or (_target_vehicle != null and _target_vehicle.is_input_blocked()):
		return
	if event.is_action_pressed("camera_toggle", false):
		toggle_mode()
		get_viewport().set_input_as_handled()


func toggle_mode() -> void:
	if _mode == CameraMode.CHASE:
		set_mode(CameraMode.DRIVER)
	else:
		set_mode(CameraMode.CHASE)


func set_mode(new_mode: CameraMode) -> void:
	_mode = new_mode
	_apply_mode_camera_settings()
	if _mode == CameraMode.CHASE:
		snap_to_target()
	camera_mode_changed.emit(get_mode_name())


func get_mode_name() -> String:
	return "Chase" if _mode == CameraMode.CHASE else "Driver"


func get_active_camera() -> Camera3D:
	if _mode == CameraMode.DRIVER and _driver_camera != null:
		return _driver_camera
	return self


func _apply_mode_camera_settings() -> void:
	# 後方追従カメラ（self）は常に Layer 1 + Layer 2 を描画
	set_cull_mask_value(1, true)
	set_cull_mask_value(2, true)
	fov = chase_fov
	near = chase_near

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
	global_position = anchor.origin - forward * chase_distance + Vector3.UP * chase_height
	look_at(anchor.origin + forward * look_ahead_distance, Vector3.UP)
	_initialized = true


func _physics_process(delta: float) -> void:
	if _target_vehicle == null:
		return
	if not _initialized:
		snap_to_target()
		return

	# 運転席モードでは車両ローカルの DriverCamera がアクティブなため、
	# ワールド座標上での遅延追従は一切行わない（Chase 復帰時用に後方位置のみ静かに更新）
	var anchor: Transform3D = _target_vehicle.get_follow_anchor_transform()
	var forward: Vector3 = _target_vehicle.get_forward_direction()
	var horizontal_forward: Vector3 = Vector3(forward.x, 0.0, forward.z)
	if horizontal_forward.length_squared() < 0.001:
		horizontal_forward = Vector3.BACK
	else:
		horizontal_forward = horizontal_forward.normalized()

	var desired_pos: Vector3 = anchor.origin - horizontal_forward * chase_distance + Vector3.UP * chase_height
	var desired_target: Vector3 = anchor.origin + horizontal_forward * look_ahead_distance

	if _mode == CameraMode.DRIVER:
		global_position = desired_pos
		look_at(desired_target, Vector3.UP)
		return

	# 後方追従視点（v0.0.1〜v0.0.2 の良好な位置・追従感を維持）
	var pos_weight: float = 1.0 - exp(-position_lerp_speed * delta)
	global_position = global_position.lerp(desired_pos, pos_weight)

	var desired_tf: Transform3D = global_transform.looking_at(desired_target, Vector3.UP)
	var rot_weight: float = 1.0 - exp(-rotation_lerp_speed * delta)
	global_basis = global_basis.orthonormalized().slerp(desired_tf.basis.orthonormalized(), rot_weight)
