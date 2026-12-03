class_name FollowCamera
extends Camera3D
## 車両と独立して配置するカメラコントローラ
## 後方追従視点（CHASE）と簡易運転席視点（DRIVER）を C キーで切り替え、滑らかに追従する。
## 運転席視点では Layer 2（外観専用ガラス等）を非表示にし、クリッピング近面も調整して前方視界を確保する。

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
@export var driver_near: float = 0.06

var _target_vehicle: VehicleController
var _mode: CameraMode = CameraMode.CHASE
var _initialized: bool = false


func _ready() -> void:
	if not target_vehicle_path.is_empty():
		_target_vehicle = get_node_or_null(target_vehicle_path) as VehicleController
	current = true
	_apply_mode_camera_settings()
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
	_apply_mode_camera_settings()
	snap_to_target()
	camera_mode_changed.emit(get_mode_name())


func set_mode(new_mode: CameraMode) -> void:
	_mode = new_mode
	_apply_mode_camera_settings()
	snap_to_target()
	camera_mode_changed.emit(get_mode_name())


func get_mode_name() -> String:
	return "Chase" if _mode == CameraMode.CHASE else "Driver"


func _apply_mode_camera_settings() -> void:
	if _mode == CameraMode.CHASE:
		# 後方追従視点では Layer 1 + Layer 2 を含め車体全体を描画
		set_cull_mask_value(1, true)
		set_cull_mask_value(2, true)
		fov = chase_fov
		near = chase_near
	else:
		# 運転席視点では Layer 2（外観専用ガラス等）を除外し、近接クリップ面を狭めて内装を見やすくする
		set_cull_mask_value(1, true)
		set_cull_mask_value(2, false)
		fov = driver_fov
		near = driver_near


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
		global_position = global_position.lerp(driver_tf.origin, clampf(delta * 28.0, 0.0, 1.0))
		global_basis = global_basis.orthonormalized().slerp(driver_tf.basis.orthonormalized(), clampf(delta * 24.0, 0.0, 1.0))
		return

	# 後方追従視点（v0.0.1 の良好な位置・追従感を維持）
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
