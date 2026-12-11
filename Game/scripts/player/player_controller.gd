class_name PlayerController
extends CharacterBody3D
## 徒歩プレイヤーコントローラ（Phase 9-B）
## - CharacterBody3D ベースで歩行(4.5 km/h)・走行(12.0 km/h)・ジャンプ(0.40 m)・坂道・段差に対応
## - 一人称 / 三人称（SpringArm3D）カメラ切替およびマウス / 右スティック視点操作を統合
## - Phase 9-E（事故・落下損傷）向けの速度・着地衝撃・接触情報取得インターフェースを公開

enum CameraViewMode {
	FIRST_PERSON,
	THIRD_PERSON,
}

enum LocomotionState {
	IDLE,
	WALK,
	RUN,
	JUMP,
	FALL,
}

signal landed_with_impact(pre_landing_vy_mps: float)
signal camera_view_changed(mode_name: String)
signal out_of_bounds_recovered(recovery_pos: Vector3)

const OUT_OF_BOUNDS_MIN_Y_M: float = -20.0

@export var specs: PlayerSpecs

@onready var _collision_shape: CollisionShape3D = get_node_or_null("BodyCollision") as CollisionShape3D
@onready var _visuals: PlayerVisuals = get_node_or_null("Visuals") as PlayerVisuals
@onready var _camera_pivot: Node3D = get_node_or_null("CameraPivot") as Node3D
@onready var _fp_camera: Camera3D = get_node_or_null("CameraPivot/FirstPersonCamera") as Camera3D
@onready var _spring_arm: SpringArm3D = get_node_or_null("CameraPivot/SpringArm3D") as SpringArm3D
@onready var _tp_camera: Camera3D = get_node_or_null("CameraPivot/SpringArm3D/ThirdPersonCamera") as Camera3D

var _look_input: PlayerLookInput = PlayerLookInput.new()
var _input_mode_manager: InputModeManager
var _camera_mode: CameraViewMode = CameraViewMode.THIRD_PERSON
var _locomotion_state: LocomotionState = LocomotionState.IDLE
var _body_facing_yaw_rad: float = 0.0

# 入力・外部テスト注入状態
var _input_blocked: bool = false
var _use_external_input: bool = false
var _ext_move_input: Vector2 = Vector2.ZERO
var _ext_sprint: bool = false
var _ext_jump_pressed: bool = false
var _jump_require_release: bool = false

# 接地・着地・接触記録（Phase 9-E 接続用）
var _was_on_floor: bool = false
var _last_pre_landing_vy_mps: float = 0.0
var _last_slide_contacts: Array[Dictionary] = []
var _safe_spawn_transform: Transform3D = Transform3D.IDENTITY
var _has_valid_position_sample: bool = false

# Phase 9-E: 負傷による移動制限・はね飛ばし・行動不能（PlayerHealthSystem が設定）
var _injury_run_allowed: bool = true
## Phase 9-F: 疲労・荷物による身体能力の倍率（負傷制限とは独立に掛ける）
var _life_walk_scale: float = 1.0
var _life_run_scale: float = 1.0
var _life_jump_scale: float = 1.0
var _injury_run_speed_mps: float = -1.0
var _injury_walk_speed_mps: float = -1.0
var _injury_jump_allowed: bool = true
var _injury_jump_height_m: float = -1.0
var _incapacitated: bool = false
var _knockback_timer: float = 0.0
const KNOCKBACK_DECEL_MPS2: float = 3.5


func _ready() -> void:
	if specs == null:
		specs = load("res://resources/player/default_player_specs.tres") as PlayerSpecs
	if specs == null:
		specs = PlayerSpecs.new()

	# Layer 3 (bit 4) に所属し、Layer 1 (地形/建物/車両) + Layer 2 (車両) と衝突
	# 車両を押さない・車両上面での意図しないプラットフォーム追従を防ぐ
	collision_layer = 4
	collision_mask = 3
	# 自分の頭部だけを徒歩一人称カメラから隠す（NPC は同じモデルでも隠さない）
	if _visuals != null:
		_visuals.set_self_view_hidden(true)
	platform_floor_layers = 0
	up_direction = Vector3.UP
	max_slides = 4
	safe_margin = 0.02

	_apply_specs_to_nodes()
	_safe_spawn_transform = global_transform
	_body_facing_yaw_rad = 0.0
	_look_input.reset(0.0, 0.0)
	_apply_camera_mode_settings()
	_sync_camera_transforms()


func _apply_specs_to_nodes() -> void:
	floor_max_angle = deg_to_rad(clampf(specs.max_floor_angle_deg, 5.0, 80.0))
	floor_snap_length = maxf(specs.floor_snap_length_m, 0.0)
	floor_stop_on_slope = true
	floor_constant_speed = true

	if _collision_shape != null:
		var cap := _collision_shape.shape as CapsuleShape3D
		if cap == null:
			cap = CapsuleShape3D.new()
			_collision_shape.shape = cap
		cap.radius = clampf(specs.collision_radius_m, 0.15, 0.5)
		cap.height = maxf(specs.height_m, cap.radius * 2.0 + 0.1)
		_collision_shape.position = Vector3(0.0, cap.height * 0.5, 0.0)

	if _camera_pivot != null:
		_camera_pivot.position = Vector3(0.0, specs.eye_height_m, 0.0)

	if _fp_camera != null:
		_fp_camera.fov = specs.first_person_fov
		_fp_camera.near = 0.05
		RenderLayers.configure_walk_first_person_camera(_fp_camera)

	if _spring_arm != null:
		_spring_arm.spring_length = specs.third_person_distance_m
		_spring_arm.margin = specs.third_person_spring_margin_m
		_spring_arm.collision_mask = 3
		_spring_arm.add_excluded_object(get_rid())
		_spring_arm.position = Vector3(0.0, specs.third_person_height_m - specs.eye_height_m, 0.0)

	if _tp_camera != null:
		_tp_camera.fov = specs.third_person_fov
		_tp_camera.near = 0.10
		RenderLayers.configure_full_camera(_tp_camera)


func bind_input_mode_manager(manager: InputModeManager) -> void:
	_input_mode_manager = manager


func set_safe_spawn_transform(xform: Transform3D) -> void:
	_safe_spawn_transform = xform


func set_input_blocked(blocked: bool) -> void:
	var was_blocked: bool = _input_blocked
	_input_blocked = blocked
	if blocked:
		_look_input.clear_pending_deltas()
	elif was_blocked and _sample_raw_jump_pressed():
		# UI を閉じた Space / Pad X をジャンプへ持ち越さない（解放は毎フレームの物理処理で検出）
		_jump_require_release = true


func is_input_blocked() -> bool:
	return _input_blocked


func set_cameras_active(active: bool) -> void:
	if not active:
		if _fp_camera != null:
			_fp_camera.current = false
		if _tp_camera != null:
			_tp_camera.current = false
		return
	_apply_camera_mode_settings()


func set_camera_view_mode(new_mode: CameraViewMode) -> void:
	if _camera_mode == new_mode:
		_apply_camera_mode_settings()
		return
	_camera_mode = new_mode
	_look_input.clear_pending_deltas()
	_apply_camera_mode_settings()
	camera_view_changed.emit(get_camera_view_name())


func toggle_camera_view_mode() -> void:
	if _camera_mode == CameraViewMode.FIRST_PERSON:
		set_camera_view_mode(CameraViewMode.THIRD_PERSON)
	else:
		set_camera_view_mode(CameraViewMode.FIRST_PERSON)


func get_camera_view_mode() -> CameraViewMode:
	return _camera_mode


func get_camera_view_name() -> String:
	return "FirstPerson" if _camera_mode == CameraViewMode.FIRST_PERSON else "ThirdPerson"


func get_active_camera() -> Camera3D:
	if _camera_mode == CameraViewMode.FIRST_PERSON and _fp_camera != null:
		return _fp_camera
	return _tp_camera if _tp_camera != null else _fp_camera


func get_spring_arm() -> SpringArm3D:
	return _spring_arm


func get_visuals() -> PlayerVisuals:
	return _visuals


func _apply_camera_mode_settings() -> void:
	RenderLayers.configure_walk_first_person_camera(_fp_camera)
	RenderLayers.configure_full_camera(_tp_camera)

	if _camera_mode == CameraViewMode.FIRST_PERSON:
		if _tp_camera != null:
			_tp_camera.current = false
		if _fp_camera != null:
			_fp_camera.current = true
	else:
		if _fp_camera != null:
			_fp_camera.current = false
		if _tp_camera != null:
			_tp_camera.current = true


func _unhandled_input(event: InputEvent) -> void:
	if not _is_foot_control_active():
		return

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if DisplayServer.get_name() == "headless" or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			_look_input.add_mouse_motion(mm.relative)
		return

	if InputMap.has_action("camera_toggle") and event.is_action_pressed("camera_toggle", false):
		if _input_mode_manager == null or _input_mode_manager.is_camera_toggle_allowed():
			toggle_camera_view_mode()
			get_viewport().set_input_as_handled()
		return

	if InputMap.has_action("camera_recenter") and event.is_action_pressed("camera_recenter", false):
		recenter_look()
		get_viewport().set_input_as_handled()


func recenter_look() -> void:
	_look_input.reset(_body_facing_yaw_rad, 0.0)
	_sync_camera_transforms()


func _is_foot_control_active() -> bool:
	if not is_visible_in_tree() or get_tree().paused or _input_blocked:
		return false
	if _input_mode_manager != null and not _input_mode_manager.is_foot_input_allowed():
		return false
	return true


func _physics_process(delta: float) -> void:
	if delta <= 0.0 or specs == null:
		return

	var foot_active: bool = _is_foot_control_active()
	var look_active: bool = foot_active and not _incapacitated
	if _knockback_timer > 0.0:
		_knockback_timer = maxf(_knockback_timer - delta, 0.0)
	# 行動不能中・はね飛ばされ中は移動・ジャンプ入力を受け付けない
	if _incapacitated or _knockback_timer > 0.0:
		foot_active = false

	# 1. 視点入力の更新（操作許可中のみ）
	_look_input.step_look(
		delta,
		specs.mouse_sensitivity,
		specs.gamepad_look_speed_rad_s,
		specs.look_stick_deadzone,
		specs.get_pitch_min_rad(),
		specs.get_pitch_max_rad(),
		look_active
	)
	_sync_camera_transforms()

	# 2. 入力サンプリング（WASD / 左スティック / Shift(L3) / Space(X)）
	var move_vec: Vector2 = Vector2.ZERO
	var sprint_held: bool = false
	var jump_pressed: bool = false
	if foot_active:
		var sampled: Dictionary = _sample_foot_inputs()
		move_vec = sampled["move"]
		sprint_held = bool(sampled["sprint"])
		jump_pressed = bool(sampled["jump"])
		if not _injury_run_allowed:
			sprint_held = false
		if not _injury_jump_allowed:
			jump_pressed = false
	else:
		if not _sample_raw_jump_pressed():
			_jump_require_release = false

	# 3. 水平目標速度（実際の CameraPivot ワールド姿勢を水平投影し、二重回転やピッチ影響を防ぐ）
	var yaw_basis: Basis = global_transform.basis * Basis(Vector3.UP, _look_input.yaw_rad)
	var pivot_basis: Basis = _camera_pivot.global_transform.basis if _camera_pivot != null else yaw_basis
	var raw_fwd: Vector3 = -pivot_basis.z
	var cam_fwd := Vector3(raw_fwd.x, 0.0, raw_fwd.z)
	if cam_fwd.length_squared() < 0.0001:
		cam_fwd = Vector3(-yaw_basis.z.x, 0.0, -yaw_basis.z.z)
	cam_fwd = cam_fwd.normalized() if cam_fwd.length_squared() > 0.0001 else Vector3(0.0, 0.0, -1.0)
	var cam_right: Vector3 = cam_fwd.cross(Vector3.UP).normalized()
	var wish_dir_world: Vector3 = cam_right * move_vec.x - cam_fwd * move_vec.y
	var input_mag: float = minf(move_vec.length(), 1.0)
	if wish_dir_world.length_squared() > 0.0001:
		wish_dir_world = wish_dir_world.normalized()
	else:
		wish_dir_world = Vector3.ZERO
		input_mag = 0.0

	var run_speed: float = (_injury_run_speed_mps if _injury_run_speed_mps > 0.0 else specs.run_speed_mps) * _life_run_scale
	var walk_speed: float = (_injury_walk_speed_mps if _injury_walk_speed_mps > 0.0 else specs.walk_speed_mps) * _life_walk_scale
	var max_speed: float = run_speed if sprint_held else walk_speed
	var target_horiz_vel: Vector3 = wish_dir_world * (max_speed * input_mag)

	var cur_horiz_vel := Vector3(velocity.x, 0.0, velocity.z)
	var accel_rate: float = specs.ground_accel_mps2 if target_horiz_vel.length_squared() > 0.0001 else specs.ground_decel_mps2
	if not is_on_floor():
		accel_rate *= clampf(specs.air_control_ratio, 0.0, 1.0)
	if _knockback_timer > 0.0:
		accel_rate = 0.0 if not is_on_floor() else KNOCKBACK_DECEL_MPS2

	var next_horiz_vel: Vector3 = cur_horiz_vel.move_toward(target_horiz_vel, accel_rate * delta)
	velocity.x = next_horiz_vel.x
	velocity.z = next_horiz_vel.z

	# 4. ジャンプと重力（長押し連続ジャンプ・空中二段ジャンプを防止）
	if not jump_pressed:
		_jump_require_release = false

	var jumped_this_step: bool = false
	if is_on_floor() and jump_pressed and not _jump_require_release:
		velocity.y = specs.get_jump_velocity_mps(delta) if _injury_jump_height_m <= 0.0 else maxf(sqrt(2.0 * maxf(specs.gravity_mps2, 0.1) * _injury_jump_height_m) - 0.5 * maxf(specs.gravity_mps2, 0.1) * delta, 0.1)
		velocity.y *= _life_jump_scale
		_jump_require_release = true
		jumped_this_step = true
	elif not is_on_floor():
		velocity.y -= specs.gravity_mps2 * delta

	var vy_before_slide: float = velocity.y

	# 5. CharacterBody3D 移動・坂道/壁判定＋小段差補助＋走行車両接触処理
	var was_grounded: bool = is_on_floor()
	move_and_slide()
	if not jumped_this_step and was_grounded and is_on_wall() and wish_dir_world.length_squared() > 0.01:
		_try_step_up(wish_dir_world, target_horiz_vel, delta)
	_resolve_moving_vehicle_overlap(delta)

	# 6. 接地・着地衝撃・接触情報更新（Phase 9-E 接続用）
	var now_grounded: bool = is_on_floor()
	if not _was_on_floor and now_grounded:
		_last_pre_landing_vy_mps = maxf(-vy_before_slide, 0.0)
		landed_with_impact.emit(_last_pre_landing_vy_mps)
	_was_on_floor = now_grounded
	_record_slide_contacts()

	# 7. 安全境界チェック（ワールド外落下時の開発・検証用復帰）
	if global_position.y < OUT_OF_BOUNDS_MIN_Y_M:
		recover_from_out_of_bounds()

	# 8. NaN / Inf 安全ガード
	if not velocity.is_finite():
		velocity = Vector3.ZERO
	if not global_position.is_finite():
		recover_from_out_of_bounds()
	_has_valid_position_sample = true

	# 9. ロコモーション状態と人型ビジュアル更新
	var horiz_speed: float = get_horizontal_speed_mps()
	_locomotion_state = _compute_locomotion_state(now_grounded, horiz_speed, sprint_held)
	if _camera_mode == CameraViewMode.FIRST_PERSON:
		_body_facing_yaw_rad = _look_input.yaw_rad
	elif wish_dir_world.length_squared() > 0.001:
		# PlayerVisuals は親ノード (PlayerController) 配下で -Z 正面のため、ローカル空間へ変換して向きを揃える
		var local_wish: Vector3 = global_transform.basis.inverse() * wish_dir_world
		_body_facing_yaw_rad = atan2(-local_wish.x, -local_wish.z)

	if _visuals != null:
		_visuals.update_pose(
			delta,
			int(_locomotion_state),
			horiz_speed,
			_body_facing_yaw_rad,
			_camera_mode == CameraViewMode.FIRST_PERSON
		)


func _sample_foot_inputs() -> Dictionary:
	if _use_external_input:
		var clamped_ext: Vector2 = _ext_move_input
		if clamped_ext.length() > 1.0:
			clamped_ext = clamped_ext.normalized()
		return {
			"move": clamped_ext,
			"sprint": _ext_sprint,
			"jump": _ext_jump_pressed,
		}

	var move_vec: Vector2 = Input.get_vector(
		"walk_left",
		"walk_right",
		"walk_forward",
		"walk_back",
		specs.move_stick_deadzone
	)
	var sprint_now: bool = InputMap.has_action("walk_sprint") and Input.is_action_pressed("walk_sprint")
	var jump_now: bool = _sample_raw_jump_pressed()
	return {
		"move": move_vec,
		"sprint": sprint_now,
		"jump": jump_now,
	}


func _sample_raw_jump_pressed() -> bool:
	if _use_external_input:
		return _ext_jump_pressed
	return InputMap.has_action("walk_jump") and Input.is_action_pressed("walk_jump")


func _sync_camera_transforms() -> void:
	if _camera_pivot != null:
		_camera_pivot.rotation = Vector3(_look_input.pitch_rad, _look_input.yaw_rad, 0.0)


func _try_step_up(wish_dir: Vector3, target_horiz_vel: Vector3, delta: float) -> void:
	var step_h: float = clampf(specs.step_assist_height_m, 0.02, 0.35)
	if test_move(global_transform, Vector3.UP * step_h):
		return
	var probe_dist: float = maxf(target_horiz_vel.length() * delta, 0.08)
	var horiz_probe: Vector3 = wish_dir * probe_dist
	var lifted_tf: Transform3D = global_transform.translated(Vector3.UP * step_h)
	if test_move(lifted_tf, horiz_probe):
		return

	var forward_lifted: Transform3D = lifted_tf.translated(horiz_probe)
	var down_col := KinematicCollision3D.new()
	if not test_move(forward_lifted, Vector3.DOWN * (step_h + 0.04), down_col):
		return

	var normal: Vector3 = down_col.get_normal()
	if normal.y < cos(floor_max_angle):
		return

	var hit_collider: Object = down_col.get_collider()
	if hit_collider is Node3D and PlayableVehicle.from_body(hit_collider as Node3D) != null:
		return

	var step_delta_y: float = step_h - down_col.get_travel().length()
	if step_delta_y <= 0.005 or step_delta_y > step_h + 0.01:
		return

	global_position = forward_lifted.origin + down_col.get_travel()
	velocity.x = target_horiz_vel.x
	velocity.z = target_horiz_vel.z


func _resolve_moving_vehicle_overlap(delta: float) -> void:
	if not is_inside_tree() or get_world_3d() == null or _collision_shape == null or _collision_shape.shape == null:
		return
	var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space_state == null:
		return

	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _collision_shape.shape
	query.transform = global_transform.translated(_collision_shape.position)
	query.collision_mask = collision_mask
	query.exclude = [get_rid()]
	var hits: Array[Dictionary] = space_state.intersect_shape(query, 4)
	if hits.is_empty():
		return

	for h in hits:
		var col: Object = h.get("collider", null)
		if not (col is RigidBody3D):
			continue
		var rb := col as RigidBody3D
		var push_dir: Vector3 = global_position - rb.global_position
		push_dir.y = 0.0
		if push_dir.length_squared() < 0.0001:
			push_dir = rb.global_transform.basis.x
			push_dir.y = 0.0
		push_dir = push_dir.normalized()

		# 車両へは一切の逆インパルスを与えず、プレイヤー側だけ接触外へ押し出す
		var step_push: Vector3 = push_dir * maxf(rb.linear_velocity.length() * delta + 0.08, 0.08)
		if not test_move(global_transform, step_push):
			global_position += step_push
		_last_slide_contacts.append({
			"collider": rb,
			"collider_name": rb.name,
			"normal": push_dir,
			"position": global_position,
			"relative_velocity": rb.linear_velocity - velocity,
			"is_vehicle": PlayableVehicle.from_body(rb) != null,
		})


func _record_slide_contacts() -> void:
	_last_slide_contacts.clear()
	for i in range(get_slide_collision_count()):
		var col: KinematicCollision3D = get_slide_collision(i)
		var collider_obj: Object = col.get_collider()
		var col_vel: Vector3 = col.get_collider_velocity()
		var is_veh: bool = (collider_obj is Node3D) and (PlayableVehicle.from_body(collider_obj as Node3D) != null)
		_last_slide_contacts.append({
			"collider": collider_obj,
			"collider_name": collider_obj.name if collider_obj is Node else "",
			"normal": col.get_normal(),
			"position": col.get_position(),
			"relative_velocity": col_vel - velocity,
			"is_vehicle": is_veh,
		})


func _compute_locomotion_state(grounded: bool, horiz_speed: float, sprint_held: bool) -> LocomotionState:
	if not grounded:
		return LocomotionState.JUMP if velocity.y > 0.1 else LocomotionState.FALL
	if horiz_speed < 0.08:
		return LocomotionState.IDLE
	if sprint_held and horiz_speed > specs.walk_speed_mps + 0.35:
		return LocomotionState.RUN
	return LocomotionState.WALK


func recover_from_out_of_bounds() -> void:
	global_transform = _safe_spawn_transform
	velocity = Vector3.ZERO
	_was_on_floor = false
	out_of_bounds_recovered.emit(global_position)


## -----------------------------------------------------------------------------
## テスト・外部入力・Phase 9-E 観測用公開 API
## -----------------------------------------------------------------------------

func set_external_input(
	move_input: Vector2,
	sprint: bool = false,
	jump: bool = false,
	look_stick: Variant = null
) -> void:
	_use_external_input = true
	_ext_move_input = move_input
	_ext_sprint = sprint
	_ext_jump_pressed = jump
	if look_stick is Vector2:
		_look_input.set_external_look_stick(look_stick as Vector2)


func clear_external_input() -> void:
	_use_external_input = false
	_ext_move_input = Vector2.ZERO
	_ext_sprint = false
	_ext_jump_pressed = false
	_jump_require_release = false
	_look_input.clear_external_look_stick()


func inject_mouse_look(relative_px: Vector2) -> void:
	_look_input.add_mouse_motion(relative_px)


func set_look_angles(yaw_rad: float, pitch_rad: float, align_body_immediately: bool = false) -> void:
	var p_min: float = specs.get_pitch_min_rad() if specs != null else deg_to_rad(-80.0)
	var p_max: float = specs.get_pitch_max_rad() if specs != null else deg_to_rad(80.0)
	_look_input.yaw_rad = wrapf(yaw_rad, -PI, PI)
	_look_input.pitch_rad = clampf(pitch_rad, p_min, p_max)
	if align_body_immediately:
		_body_facing_yaw_rad = _look_input.yaw_rad
		if _visuals != null:
			_visuals.update_pose(0.0, int(LocomotionState.IDLE), 0.0, _body_facing_yaw_rad, true)
	_sync_camera_transforms()


func get_look_yaw_rad() -> float:
	return _look_input.yaw_rad


func get_look_pitch_rad() -> float:
	return _look_input.pitch_rad


func get_horizontal_speed_mps() -> float:
	return Vector2(velocity.x, velocity.z).length()


func get_locomotion_state_name() -> String:
	match _locomotion_state:
		LocomotionState.IDLE:
			return "IDLE"
		LocomotionState.WALK:
			return "WALK"
		LocomotionState.RUN:
			return "RUN"
		LocomotionState.JUMP:
			return "JUMP"
		LocomotionState.FALL:
			return "FALL"
	return "IDLE"


func is_grounded() -> bool:
	return is_on_floor()


func get_last_pre_landing_vertical_speed_mps() -> float:
	return _last_pre_landing_vy_mps


func get_last_slide_contacts() -> Array[Dictionary]:
	return _last_slide_contacts.duplicate(true)


func get_relative_velocity_to(target: Node3D) -> Vector3:
	if target == null:
		return -velocity
	if target is RigidBody3D:
		return (target as RigidBody3D).linear_velocity - velocity
	if target is CharacterBody3D:
		return (target as CharacterBody3D).velocity - velocity
	return -velocity


func get_current_play_mode_name() -> String:
	if _input_mode_manager != null:
		return _input_mode_manager.get_mode_name()
	return "ON_FOOT"


func get_debug_state() -> Dictionary:
	return {
		"position": global_position,
		"velocity": velocity,
		"horizontal_speed_mps": get_horizontal_speed_mps(),
		"grounded": is_on_floor(),
		"locomotion": get_locomotion_state_name(),
		"camera_view": get_camera_view_name(),
		"yaw_deg": rad_to_deg(_look_input.yaw_rad),
		"pitch_deg": rad_to_deg(_look_input.pitch_rad),
		"play_mode": get_current_play_mode_name(),
		"last_pre_landing_vy_mps": _last_pre_landing_vy_mps,
	}


# ---------------------------------------------------------------- Phase 9-E 負傷

## limits: { run_allowed, run_speed_mps(-1=既定), walk_speed_mps(-1=既定), jump_allowed, jump_height_m(-1=既定) }
func set_injury_movement_limits(limits: Dictionary) -> void:
	_injury_run_allowed = bool(limits.get("run_allowed", true))
	_injury_run_speed_mps = float(limits.get("run_speed_mps", -1.0))
	_injury_walk_speed_mps = float(limits.get("walk_speed_mps", -1.0))
	_injury_jump_allowed = bool(limits.get("jump_allowed", true))
	_injury_jump_height_m = float(limits.get("jump_height_m", -1.0))


func set_life_movement_scales(walk: float, run: float, jump: float) -> void:
	_life_walk_scale = clampf(walk, 0.3, 1.0)
	_life_run_scale = clampf(run, 0.3, 1.0)
	_life_jump_scale = clampf(jump, 0.3, 1.0)


func get_life_movement_scales() -> Dictionary:
	return {"walk": _life_walk_scale, "run": _life_run_scale, "jump": _life_jump_scale}


func get_injury_movement_limits() -> Dictionary:
	return {
		"run_allowed": _injury_run_allowed,
		"run_speed_mps": _injury_run_speed_mps if _injury_run_speed_mps > 0.0 else specs.run_speed_mps,
		"walk_speed_mps": _injury_walk_speed_mps if _injury_walk_speed_mps > 0.0 else specs.walk_speed_mps,
		"jump_allowed": _injury_jump_allowed,
		"jump_height_m": _injury_jump_height_m if _injury_jump_height_m > 0.0 else specs.jump_height_m,
	}


func set_incapacitated(value: bool) -> void:
	_incapacitated = value
	if value:
		_ext_move_input = Vector2.ZERO
		_ext_jump_pressed = false


func is_incapacitated() -> bool:
	return _incapacitated


## 車両との衝突によるはね飛ばし。一定時間は操作を受け付けず、地上では緩やかに減速する。
func apply_knockback(knock_velocity: Vector3, stun_sec: float = 0.7) -> void:
	if not knock_velocity.is_finite():
		return
	velocity = knock_velocity
	_knockback_timer = maxf(_knockback_timer, stun_sec)
	_was_on_floor = false


func is_knocked_back() -> bool:
	return _knockback_timer > 0.0
