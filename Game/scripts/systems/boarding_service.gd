class_name BoardingService
extends RefCounted
## 車両乗車・降車トランザクション管理サービス（Phase 9-C）
## - 停止判定 (水平速度 <= 0.10 m/s, 鉛直/角速度, 接地・姿勢) と P/PB・給油・ポーズ・UI 検証
## - 右ハンドル運転席 (-X) 優先の 6 候補安全降車位置探索（地面/傾斜/カプセル/頭上/経路貫通防止）
## - 降車時 PB 自動作動・車両状態維持・失敗時矛盾なし復元・再乗車時 PB 維持・入力持ち越し防止

const MAX_STOP_HORIZ_SPEED_MPS: float = 0.10
const MAX_STOP_VERT_SPEED_MPS: float = 0.25
const MAX_STOP_ANGULAR_SPEED_RAD_S: float = 0.25
const MIN_UP_ALIGNMENT: float = 0.70
const MIN_GROUNDED_WHEELS: int = 2
const MAX_BOARD_DISTANCE_M: float = 2.0
const MAX_BOARD_HEIGHT_DIFF_M: float = 1.8
const MAX_EXIT_HEIGHT_DIFF_M: float = 1.2
const MAX_EXIT_SLOPE_DEG: float = 46.0

## 将来の健康状態制限フック（Phase 9-E 接続用; 戻り値 {"allowed": bool, "reason_key": String}）
var can_drive_validator: Callable = Callable()


func check_exit_conditions(
	vehicle: PlayableVehicle,
	fuel_station: FuelStation = null,
	tree_paused: bool = false,
	modal_open: bool = false
) -> Dictionary:
	if tree_paused:
		return _fail("FEEDBACK_EXIT_PAUSED")
	if modal_open:
		return _fail("FEEDBACK_EXIT_MODAL_OPEN")
	if vehicle == null or not is_instance_valid(vehicle) or vehicle.body == null:
		return _fail("FEEDBACK_EXIT_NO_VEHICLE")
	if vehicle.is_refueling_locked() or (fuel_station != null and is_instance_valid(fuel_station) and (fuel_station.is_refueling() or fuel_station.is_settling())):
		return _fail("FEEDBACK_EXIT_REFUELING")
	if vehicle.is_rolled_over() or vehicle.get_up_alignment() < MIN_UP_ALIGNMENT:
		return _fail("FEEDBACK_EXIT_UNSTABLE")
	if vehicle.get_grounded_wheel_count() < MIN_GROUNDED_WHEELS:
		return _fail("FEEDBACK_EXIT_AIRBORNE")

	var horiz_spd: float = vehicle.get_horizontal_speed_mps()
	var vert_spd: float = vehicle.get_vertical_speed_mps()
	var ang_spd: float = vehicle.get_angular_speed_rad_s()
	if not vehicle.is_stationary() or horiz_spd > MAX_STOP_HORIZ_SPEED_MPS or vert_spd > MAX_STOP_VERT_SPEED_MPS or ang_spd > MAX_STOP_ANGULAR_SPEED_RAD_S:
		return _fail("FEEDBACK_EXIT_NEED_STOP")

	if not vehicle.is_parking_locked() and not vehicle.is_parking_brake_engaged():
		return _fail("FEEDBACK_EXIT_NEED_PARK_OR_PB")

	return {"allowed": true, "reason_key": ""}


func find_safe_exit_transform(vehicle: PlayableVehicle, player: PlayerController) -> Dictionary:
	if vehicle == null or vehicle.body == null or player == null:
		return {"found": false, "transform": Transform3D.IDENTITY, "anchor_id": ""}

	var body: RigidBody3D = vehicle.body
	if not body.is_inside_tree() or body.get_world_3d() == null:
		return {"found": false, "transform": Transform3D.IDENTITY, "anchor_id": ""}

	var space_state: PhysicsDirectSpaceState3D = body.get_world_3d().direct_space_state
	if space_state == null:
		return {"found": false, "transform": Transform3D.IDENTITY, "anchor_id": ""}

	var veh_fwd: Vector3 = vehicle.get_forward_direction()
	var horiz_fwd := Vector3(veh_fwd.x, 0.0, veh_fwd.z)
	if horiz_fwd.length_squared() < 0.0001:
		horiz_fwd = Vector3(0.0, 0.0, 1.0)
	else:
		horiz_fwd = horiz_fwd.normalized()

	var yaw: float = atan2(horiz_fwd.x, horiz_fwd.z)
	var horiz_basis := Basis.from_euler(Vector3(0.0, yaw, 0.0)).orthonormalized()
	var veh_origin: Vector3 = body.global_position
	var veh_rid: RID = body.get_rid()
	var player_rid: RID = player.get_rid()

	var cap_radius: float = player.specs.collision_radius_m if player.specs != null else 0.28
	var cap_height: float = player.specs.height_m if player.specs != null else 1.70
	var test_cap := CapsuleShape3D.new()
	test_cap.radius = cap_radius + 0.01
	test_cap.height = cap_height

	var min_floor_normal_y: float = cos(deg_to_rad(MAX_EXIT_SLOPE_DEG))
	var exclude_both: Array[RID] = [veh_rid, player_rid]

	for anchor in vehicle.get_exit_candidate_anchors():
		var local_pos: Vector3 = anchor["local_pos"]
		var world_cand_xz: Vector3 = veh_origin + horiz_basis * local_pos

		# 1. 車体ドア付近から候補地点まで壁等を貫通しないか検査
		var door_edge_local := Vector3(
			clampf(local_pos.x, -0.82, 0.82),
			0.90,
			clampf(local_pos.z, -1.80, 1.80)
		)
		var door_edge_world: Vector3 = veh_origin + horiz_basis * door_edge_local
		var path_end := Vector3(world_cand_xz.x, veh_origin.y + 0.90, world_cand_xz.z)
		var path_query := PhysicsRayQueryParameters3D.create(door_edge_world, path_end)
		path_query.collision_mask = 3
		path_query.exclude = exclude_both
		var path_hit: Dictionary = space_state.intersect_ray(path_query)
		if not path_hit.is_empty():
			continue

		# 2. 地面の存在・傾斜・危険な高低差の検査
		var ground_from := Vector3(world_cand_xz.x, veh_origin.y + 1.60, world_cand_xz.z)
		var ground_to := Vector3(world_cand_xz.x, veh_origin.y - 2.60, world_cand_xz.z)
		var ground_query := PhysicsRayQueryParameters3D.create(ground_from, ground_to)
		ground_query.collision_mask = 1
		ground_query.exclude = exclude_both
		var ground_hit: Dictionary = space_state.intersect_ray(ground_query)
		if ground_hit.is_empty():
			continue

		var hit_pos: Vector3 = ground_hit["position"] as Vector3
		var hit_normal: Vector3 = (ground_hit["normal"] as Vector3).normalized()
		if hit_normal.y < min_floor_normal_y:
			continue
		if absf(hit_pos.y - veh_origin.y) > MAX_EXIT_HEIGHT_DIFF_M:
			continue

		# 3. プレイヤーカプセル配置・頭上空間・車両/障害物非干渉検査（veh_rid は除外しない）
		var shape_query := PhysicsShapeQueryParameters3D.new()
		shape_query.shape = test_cap
		shape_query.collision_mask = 3
		shape_query.exclude = [player_rid]
		shape_query.transform = Transform3D(Basis.IDENTITY, Vector3(hit_pos.x, hit_pos.y + cap_height * 0.5 + 0.04, hit_pos.z))
		var overlaps: Array[Dictionary] = space_state.intersect_shape(shape_query, 1)
		if not overlaps.is_empty():
			continue

		# 4. プレイヤーの初期向きは車両前方向き（-Z が正面なので yaw + PI 相当か側面向き）
		var player_yaw: float = atan2(-horiz_fwd.x, -horiz_fwd.z)
		var exit_basis := Basis.from_euler(Vector3(0.0, player_yaw, 0.0)).orthonormalized()
		var exit_pos := Vector3(hit_pos.x, hit_pos.y + 0.02, hit_pos.z)
		return {
			"found": true,
			"transform": Transform3D(exit_basis, exit_pos),
			"anchor_id": str(anchor.get("id", "")),
			"look_yaw_rad": player_yaw,
		}

	return {"found": false, "transform": Transform3D.IDENTITY, "anchor_id": ""}


func try_exit_vehicle(
	vehicle: PlayableVehicle,
	player: PlayerController,
	follow_camera: FollowCamera,
	input_mode_manager: InputModeManager,
	fuel_station: FuelStation = null,
	tree_paused: bool = false,
	modal_open: bool = false
) -> Dictionary:
	# 1. 降車条件検証
	var cond: Dictionary = check_exit_conditions(vehicle, fuel_station, tree_paused, modal_open)
	if not bool(cond.get("allowed", false)):
		return {"ok": false, "reason_key": str(cond.get("reason_key", "FEEDBACK_EXIT_BLOCKED")), "anchor_id": ""}

	if player == null or not is_instance_valid(player):
		return {"ok": false, "reason_key": "FEEDBACK_EXIT_NO_PLAYER", "anchor_id": ""}

	# 2. 安全な降車位置を確定（確定するまで一切状態を変更しない）
	var spot: Dictionary = find_safe_exit_transform(vehicle, player)
	if not bool(spot.get("found", false)):
		return {"ok": false, "reason_key": "FEEDBACK_EXIT_NO_SAFE_SPOT", "anchor_id": ""}

	# 失敗時ロールバック用の元の状態を保持
	var prev_pb: bool = vehicle.is_parking_brake_engaged()
	var prev_input_blocked: bool = vehicle.is_input_blocked()
	var prev_mode: InputModeManager.PlayMode = input_mode_manager.get_mode() if input_mode_manager != null else InputModeManager.PlayMode.DRIVING

	# 3. 車両への操作入力を解除・遮断
	vehicle.set_input_blocked(true)
	# 4. パーキングブレーキを自動作動（シフト・エンジン・灯火状態は維持）
	vehicle.set_parking_brake_engaged(true)

	# 5. プレイヤーを安全位置に配置
	var exit_xform: Transform3D = spot["transform"]
	player.global_transform = exit_xform
	player.velocity = Vector3.ZERO
	player.clear_external_input()
	player.set_look_angles(float(spot.get("look_yaw_rad", 0.0)), 0.0)

	# 6. 徒歩物理・人型モデルを有効化
	player.visible = true
	player.process_mode = Node.PROCESS_MODE_PAUSABLE
	player.collision_layer = 4
	player.collision_mask = 3
	player.set_input_blocked(false)
	player.set_safe_spawn_transform(exit_xform)

	# 7. 操作モードを ON_FOOT へ変更
	if input_mode_manager != null:
		input_mode_manager.set_mode(InputModeManager.PlayMode.ON_FOOT, 0.15)
		input_mode_manager.trigger_boarding_guard(0.18, true)

	# 8. カメラを徒歩カメラへ切替
	if follow_camera != null:
		follow_camera.set_camera_enabled(false)
	player.set_cameras_active(true)

	var active_cam: Camera3D = player.get_active_camera()
	if active_cam == null or not active_cam.current:
		# 異常時の整合復元
		player.set_cameras_active(false)
		player.set_input_blocked(true)
		player.visible = false
		player.process_mode = Node.PROCESS_MODE_DISABLED
		player.collision_layer = 0
		player.collision_mask = 0
		vehicle.set_parking_brake_engaged(prev_pb)
		vehicle.set_input_blocked(prev_input_blocked)
		if input_mode_manager != null:
			input_mode_manager.set_mode(prev_mode)
		if follow_camera != null:
			follow_camera.set_camera_enabled(true)
		return {"ok": false, "reason_key": "FEEDBACK_EXIT_FAILED", "anchor_id": ""}

	return {
		"ok": true,
		"reason_key": "",
		"anchor_id": str(spot.get("anchor_id", "")),
		"exit_position": exit_xform.origin,
	}


func check_board_conditions(
	player: PlayerController,
	vehicle: PlayableVehicle,
	fuel_station: FuelStation = null,
	tree_paused: bool = false,
	modal_open: bool = false
) -> Dictionary:
	if tree_paused:
		return _fail("FEEDBACK_BOARD_PAUSED")
	if modal_open:
		return _fail("FEEDBACK_BOARD_MODAL_OPEN")
	if player == null or not is_instance_valid(player):
		return _fail("FEEDBACK_BOARD_NO_PLAYER")
	if vehicle == null or not is_instance_valid(vehicle) or vehicle.body == null:
		return _fail("FEEDBACK_BOARD_NO_VEHICLE")
	if vehicle.is_refueling_locked() or (fuel_station != null and is_instance_valid(fuel_station) and (fuel_station.is_refueling() or fuel_station.is_settling())):
		return _fail("FEEDBACK_BOARD_BUSY")

	if can_drive_validator.is_valid():
		var health_res: Variant = can_drive_validator.call()
		if health_res is Dictionary and not bool((health_res as Dictionary).get("allowed", true)):
			return _fail(str((health_res as Dictionary).get("reason_key", "FEEDBACK_CANNOT_DRIVE_SEVERE")))

	var horiz_spd: float = vehicle.get_horizontal_speed_mps()
	if not vehicle.is_stationary() or horiz_spd > MAX_STOP_HORIZ_SPEED_MPS or vehicle.get_vertical_speed_mps() > MAX_STOP_VERT_SPEED_MPS:
		return _fail("FEEDBACK_BOARD_VEHICLE_MOVING")

	var ref_points: Array[Vector3] = vehicle.get_boarding_reference_points()
	if ref_points.is_empty():
		ref_points.append(vehicle.body.global_position)

	var p_pos: Vector3 = player.global_position
	var best_dist: float = INF
	var best_point: Vector3 = ref_points[0]
	for pt in ref_points:
		var d_horiz: float = Vector2(p_pos.x - pt.x, p_pos.z - pt.z).length()
		var d_vert: float = absf(p_pos.y - (pt.y - 0.85))
		if d_vert <= MAX_BOARD_HEIGHT_DIFF_M and d_horiz < best_dist:
			best_dist = d_horiz
			best_point = pt

	if best_dist > MAX_BOARD_DISTANCE_M:
		return _fail("FEEDBACK_BOARD_TOO_FAR")

	# プレイヤー胸位置から最寄り乗降基準点までの障害物検査
	if player.is_inside_tree() and player.get_world_3d() != null:
		var space_state: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
		if space_state != null:
			var from_pt: Vector3 = p_pos + Vector3(0.0, 1.0, 0.0)
			var ray_q := PhysicsRayQueryParameters3D.create(from_pt, best_point)
			ray_q.collision_mask = 3
			ray_q.exclude = [player.get_rid(), vehicle.body.get_rid()]
			var hit: Dictionary = space_state.intersect_ray(ray_q)
			if not hit.is_empty():
				return _fail("FEEDBACK_BOARD_OBSTRUCTED")

	return {
		"allowed": true,
		"reason_key": "",
		"distance_m": best_dist,
	}


func try_board_vehicle(
	player: PlayerController,
	vehicle: PlayableVehicle,
	follow_camera: FollowCamera,
	input_mode_manager: InputModeManager,
	fuel_station: FuelStation = null,
	tree_paused: bool = false,
	modal_open: bool = false
) -> Dictionary:
	var cond: Dictionary = check_board_conditions(player, vehicle, fuel_station, tree_paused, modal_open)
	if not bool(cond.get("allowed", false)):
		return {"ok": false, "reason_key": str(cond.get("reason_key", "FEEDBACK_BOARD_BLOCKED"))}

	# 1. プレイヤーを非アクティブ・非表示・無衝突化（車両物理への干渉をゼロにする）
	player.clear_external_input()
	player.set_input_blocked(true)
	player.set_cameras_active(false)
	player.velocity = Vector3.ZERO
	player.visible = false
	player.process_mode = Node.PROCESS_MODE_DISABLED
	player.collision_layer = 0
	player.collision_mask = 0

	# 2. 車両操作を有効化（PB・シフト・エンジン・灯火・燃料・走行距離は変更しない）
	vehicle.arm_post_mount_input_guard(0.16)
	vehicle.set_input_blocked(false)

	# 3. 操作モードを DRIVING へ復帰
	if input_mode_manager != null:
		input_mode_manager.set_mode(InputModeManager.PlayMode.DRIVING, 0.15)
		input_mode_manager.trigger_boarding_guard(0.18, true)

	# 4. 車両カメラを有効化
	if follow_camera != null:
		follow_camera.set_camera_enabled(true)

	return {
		"ok": true,
		"reason_key": "",
		"mounted_vehicle_id": vehicle.get_owned_vehicle_id(),
	}


func _fail(reason_key: String) -> Dictionary:
	return {
		"allowed": false,
		"reason_key": reason_key,
	}
