class_name FollowCamera
extends Camera3D
## 車両と独立して配置するカメラコントローラ
## 後方追従視点（CHASE）と簡易運転席視点（DRIVER）を C キーで切り替え、滑らかに追従する。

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

var _target_vehicle: VehicleController
var _mode: CameraMode = CameraMode.CHASE
var _initialized: bool = false


func _ready() -> void:
	if not target_vehicle_path.is_empty():
		_target_vehicle = get_node_or_null(target_vehicle_path) as VehicleController
	current = true
	snap_to_target()


func set_target_vehicle(vehicle: VehicleController) -> void:
	_target_vehicle = vehicle
	snap_to_target()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("camera_toggle"):
		toggle_mode()


func toggle_mode() -> void:
	if _mode == CameraMode.CHASE:
		_mode = CameraMode.DRIVER
	else:
		_mode = CameraMode.CHASE
	snap_to_target()
	camera_mode_changed.emit(get_mode_name())


func get_mode_name() -> String:
	return "Chase" if _mode == CameraMode.CHASE else "Driver"


func snap_to_target() -> void:
	if _target_vehicle == null:
		return
	if _mode == CameraMode.CHASE:
		var anchor: Transform3D = _target_vehicle.get_follow_anchor_transform()
		var forward: Vector3 = _target_vehicle.get_forward_direction()
		global_position = anchor.origin - forward * chase_distance + Vector3.UP * chase_height
		look_at(anchor.origin + forward * look_ahead_distance, Vector3.UP)
	else:
		global_transform = _target_vehicle.get_driver_view_transform()
	_initialized = true


func _physics_process(delta: float) -> void:
	if _target_vehicle == null:
		return
	if not _initialized:
		snap_to_target()
		return

	if _mode == CameraMode.DRIVER:
		var driver_tf: Transform3D = _target_vehicle.get_driver_view_transform()
		global_position = global_position.lerp(driver_tf.origin, clampf(delta * 24.0, 0.0, 1.0))
		global_basis = global_basis.slerp(driver_tf.basis.orthonormalized(), clampf(delta * 20.0, 0.0, 1.0))
		return

	# 後方追従視点
	var anchor: Transform3D = _target_vehicle.get_follow_anchor_transform()
	var forward: Vector3 = _target_vehicle.get_forward_direction()
	var horizontal_forward: Vector3 = Vector3(forward.x, 0.0, forward.z)
	if horizontal_forward.length_squared() < 0.001:
		horizontal_forward = Vector3.BACK
	else:
		horizontal_forward = horizontal_forward.normalized()

	var desired_pos: Vector3 = anchor.origin - horizontal_forward * chase_distance + Vector3.UP * chase_height
	var desired_target: Vector3 = anchor.origin + horizontal_forward * look_ahead_distance

	var pos_weight: float = 1.0 - exp(-position_lerp_speed * delta)
	global_position = global_position.lerp(desired_pos, pos_weight)

	var desired_tf: Transform3D = global_transform.looking_at(desired_target, Vector3.UP)
	var rot_weight: float = 1.0 - exp(-rotation_lerp_speed * delta)
	global_basis = global_basis.orthonormalized().slerp(desired_tf.basis.orthonormalized(), rot_weight)
