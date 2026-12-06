class_name SuspensionChassisPrototype
extends RigidBody3D
## Phase 8-B シャーシ＆4 輪独立レイキャスト・サスペンション隔離試作コントローラ
##
## - 既存 v0.0.7 (`VehicleController` / `compact_car.tscn`) とは完全隔離された `RigidBody3D` 基盤。
## - 全パラメータを `ChassisSuspensionSpecs` (SI 単位系) からデータ駆動で読み込み、
##   マジックナンバーや特定車両専用補正を一切持たない。
## - `_integrate_forces` で 4 輪レイキャスト・プリロード付きスプリング・漸進バンプストップ・
##   非対称ダンパー・物理アンチロールバー（左右ストローク差）を統合計算し、
##   将来の Phase 8-C（タイヤモデル）/ Phase 8-D（パワートレイン・駆動系）向けフックを提供する。

@export var chassis_specs: ChassisSuspensionSpecs
@export_range(1, 8) var suspension_substeps: int = 1
@export var build_debug_visuals: bool = true

## 将来 Phase 8-C/D 接続用オプションコールバック:
## Callable(wheel: RaycastWheelSuspension, chassis_xform: Transform3D, lin_vel: Vector3, ang_vel: Vector3, sub_dt: float) -> Vector3
## 返却されたワールド空間タイヤ力ベクトルを wheel.contact_point_world へ適用する。
var external_wheel_force_callback: Callable = Callable()

var _wheels: Array[RaycastWheelSuspension] = []
var _body_collision: CollisionShape3D
var _body_visual_root: Node3D
var _arb_enabled: bool = true
var _last_gravity_mps2: float = 9.8
var _pending_teleport_frames: int = 0
var _pending_teleport_xform: Transform3D = Transform3D.IDENTITY


func _ready() -> void:
	if chassis_specs == null:
		chassis_specs = ChassisSuspensionSpecs.new()
	_last_gravity_mps2 = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	apply_chassis_specs(chassis_specs)


func apply_chassis_specs(new_specs: ChassisSuspensionSpecs) -> void:
	chassis_specs = new_specs if new_specs != null else ChassisSuspensionSpecs.new()
	chassis_specs.validate_specs(true)
	_arb_enabled = chassis_specs.arb_enabled

	# バネ上質量・重心・慣性テンソルを SI 諸元から直接設定（人工減衰 0）
	mass = chassis_specs.get_sprung_mass_kg()
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = chassis_specs.sprung_com_local_m
	inertia = chassis_specs.get_effective_inertia_kg_m2()
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.0
	can_sleep = false

	_ensure_body_collision()
	_ensure_wheels()
	if build_debug_visuals:
		_ensure_debug_body_visuals()
		for w in _wheels:
			w.build_debug_wheel_visual()


func _ensure_body_collision() -> void:
	if _body_collision == null:
		_body_collision = get_node_or_null("BodyCollision") as CollisionShape3D
	if _body_collision == null:
		_body_collision = CollisionShape3D.new()
		_body_collision.name = "BodyCollision"
		add_child(_body_collision)
	var box := BoxShape3D.new()
	var col_h: float = maxf(chassis_specs.body_height_m * 0.72, 0.5)
	box.size = Vector3(chassis_specs.body_width_m, col_h, chassis_specs.body_length_m)
	_body_collision.shape = box
	# 底面が最低地上高 + collider_bottom_margin_m 以上に来るよう配置し、最大バンプ時でも平坦路面へ不当干渉させない
	var bottom_margin: float = maxf(chassis_specs.collider_bottom_margin_m, 0.0)
	_body_collision.position = Vector3(0.0, chassis_specs.ground_clearance_m + bottom_margin + col_h * 0.5, 0.0)


func _ensure_wheels() -> void:
	var wheel_defs: Array[Dictionary] = [
		{"name": "WheelFL", "id": "FL", "front": true, "left": true},
		{"name": "WheelFR", "id": "FR", "front": true, "left": false},
		{"name": "WheelRL", "id": "RL", "front": false, "left": true},
		{"name": "WheelRR", "id": "RR", "front": false, "left": false},
	]
	_wheels.clear()
	var exclude_rids: Array[RID] = [get_rid()]
	for wd in wheel_defs:
		var node_name: String = str(wd["name"])
		var w := get_node_or_null(node_name) as RaycastWheelSuspension
		if w == null:
			w = RaycastWheelSuspension.new()
			w.name = node_name
			add_child(w)
		w.configure_from_specs(
			chassis_specs,
			str(wd["id"]),
			bool(wd["front"]),
			bool(wd["left"]),
			exclude_rids
		)
		_wheels.append(w)


func _ensure_debug_body_visuals() -> void:
	if _body_visual_root != null:
		_body_visual_root.queue_free()
		_body_visual_root = null
	_body_visual_root = Node3D.new()
	_body_visual_root.name = "DebugBodyVisuals"
	add_child(_body_visual_root)

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.18, 0.48, 0.76)
	body_mat.roughness = 0.40
	body_mat.metallic = 0.20

	var cabin_mat := StandardMaterial3D.new()
	cabin_mat.albedo_color = Color(0.24, 0.54, 0.80)
	cabin_mat.roughness = 0.35

	var lower_h: float = 0.56
	var lower_mesh := MeshInstance3D.new()
	lower_mesh.name = "LowerBody"
	var lower_box := BoxMesh.new()
	lower_box.size = Vector3(chassis_specs.body_width_m, lower_h, chassis_specs.body_length_m)
	lower_mesh.mesh = lower_box
	lower_mesh.position = Vector3(0.0, chassis_specs.ground_clearance_m + 0.16 + lower_h * 0.5, 0.0)
	lower_mesh.material_override = body_mat
	_body_visual_root.add_child(lower_mesh)

	var cabin_h: float = 0.54
	var cabin_mesh := MeshInstance3D.new()
	cabin_mesh.name = "Cabin"
	var cabin_box := BoxMesh.new()
	cabin_box.size = Vector3(chassis_specs.body_width_m * 0.86, cabin_h, chassis_specs.body_length_m * 0.52)
	cabin_mesh.mesh = cabin_box
	cabin_mesh.position = Vector3(0.0, chassis_specs.ground_clearance_m + 0.16 + lower_h + cabin_h * 0.5, -0.22)
	cabin_mesh.material_override = cabin_mat
	_body_visual_root.add_child(cabin_mesh)


func _physics_process(delta: float) -> void:
	for w in _wheels:
		w.sync_visuals(delta)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _pending_teleport_frames > 0:
		state.transform = _pending_teleport_xform
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		_pending_teleport_frames -= 1
		return

	if chassis_specs == null or _wheels.size() < 4:
		return

	var space_state: PhysicsDirectSpaceState3D = state.get_space_state()
	if space_state == null:
		return

	var dt: float = state.step
	if dt <= 0.0:
		return

	var grav_vec: Vector3 = state.total_gravity
	var grav_mag: float = grav_vec.length()
	if grav_mag > 0.01:
		_last_gravity_mps2 = grav_mag

	var n_sub: int = clampi(suspension_substeps, 1, 8)
	if n_sub == 1:
		_step_suspension_single(state, space_state, dt)
	else:
		_step_suspension_substepped(state, space_state, dt, n_sub)


func _step_suspension_single(
	state: PhysicsDirectBodyState3D,
	space_state: PhysicsDirectSpaceState3D,
	dt: float
) -> void:
	var xform: Transform3D = state.transform
	var com_world: Vector3 = xform * center_of_mass
	var lin_vel: Vector3 = state.linear_velocity
	var ang_vel: Vector3 = state.angular_velocity

	for w in _wheels:
		w.sample_contact(space_state, xform, com_world, lin_vel, ang_vel)

	var arb_forces: PackedFloat32Array = _compute_axle_arb_forces()
	for i in range(4):
		var w: RaycastWheelSuspension = _wheels[i]
		w.evaluate_forces(arb_forces[i], dt, _last_gravity_mps2)
		if w.is_grounded and w.suspension_force_n > 0.0:
			var force_vec: Vector3 = w.contact_normal_world * w.suspension_force_n
			# Godot 4 PhysicsDirectBodyState3D.apply_force(force, position) の position は
			# ボディ原点 (state.transform.origin) 基準のグローバル軸オフセット
			var apply_offset: Vector3 = w.contact_point_world - xform.origin
			state.apply_force(force_vec, apply_offset)
		if w.is_grounded and external_wheel_force_callback.is_valid():
			var ext_force: Variant = external_wheel_force_callback.call(w, xform, lin_vel, ang_vel, dt)
			if ext_force is Vector3 and (ext_force as Vector3).length_squared() > 0.0:
				state.apply_force(ext_force as Vector3, w.contact_point_world - xform.origin)


func _step_suspension_substepped(
	state: PhysicsDirectBodyState3D,
	space_state: PhysicsDirectSpaceState3D,
	dt: float,
	n_sub: int
) -> void:
	var sub_dt: float = dt / float(n_sub)
	var grav_vec: Vector3 = state.total_gravity
	var inv_mass: float = state.inverse_mass
	var inv_inertia_local: Vector3 = state.inverse_inertia
	var inv_n: float = 1.0 / float(n_sub)

	# _integrate_forces 突入時の state.linear_velocity は重力積分前の v(t)。
	# サブステップ内で仮想姿勢・速度を sub_dt 刻みで予測積分し、平均合力を Godot 本体へ適用する。
	var sim_xform: Transform3D = state.transform
	var sim_v: Vector3 = state.linear_velocity
	var sim_w: Vector3 = state.angular_velocity
	var avg_force := Vector3.ZERO
	var avg_torque := Vector3.ZERO

	for s in range(n_sub):
		var com_world: Vector3 = sim_xform * center_of_mass

		for w in _wheels:
			w.sample_contact(space_state, sim_xform, com_world, sim_v, sim_w)

		var arb_forces: PackedFloat32Array = _compute_axle_arb_forces()
		var net_force := Vector3.ZERO
		var net_torque := Vector3.ZERO

		for i in range(4):
			var w: RaycastWheelSuspension = _wheels[i]
			w.evaluate_forces(arb_forces[i], sub_dt, _last_gravity_mps2)
			if w.is_grounded and w.suspension_force_n > 0.0:
				var f_vec: Vector3 = w.contact_normal_world * w.suspension_force_n
				var r_com: Vector3 = w.contact_point_world - com_world
				net_force += f_vec
				net_torque += r_com.cross(f_vec)
			if w.is_grounded and external_wheel_force_callback.is_valid():
				var ext_force: Variant = external_wheel_force_callback.call(w, sim_xform, sim_v, sim_w, sub_dt)
				if ext_force is Vector3 and (ext_force as Vector3).length_squared() > 0.0:
					var ef: Vector3 = ext_force as Vector3
					var r_com_e: Vector3 = w.contact_point_world - com_world
					net_force += ef
					net_torque += r_com_e.cross(ef)

		avg_force += net_force * inv_n
		avg_torque += net_torque * inv_n

		if s < n_sub - 1:
			sim_v += (grav_vec + net_force * inv_mass) * sub_dt
			var basis_inv: Basis = sim_xform.basis.transposed()
			var local_torque: Vector3 = basis_inv * net_torque
			var local_dw := Vector3(
				local_torque.x * inv_inertia_local.x * sub_dt,
				local_torque.y * inv_inertia_local.y * sub_dt,
				local_torque.z * inv_inertia_local.z * sub_dt
			)
			sim_w += sim_xform.basis * local_dw
			# 剛体重心 (com_world) を並進させ、姿勢回転後にボディ原点を厳密復元する
			var next_com: Vector3 = com_world + sim_v * sub_dt
			var next_basis: Basis = sim_xform.basis
			var w_mag: float = sim_w.length()
			if w_mag > 0.00001:
				next_basis = Basis(sim_w / w_mag, w_mag * sub_dt) * next_basis
				next_basis = next_basis.orthonormalized()
			var next_origin: Vector3 = next_com - next_basis * center_of_mass
			sim_xform = Transform3D(next_basis, next_origin)

	state.apply_central_force(avg_force)
	state.apply_torque(avg_torque)


func _compute_axle_arb_forces() -> PackedFloat32Array:
	var arb := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	if not _arb_enabled or chassis_specs == null or _wheels.size() < 4:
		return arb

	# 前軸 (0=FL, 1=FR): 左がより縮んだら左へ +F_arb、右へ -F_arb（底突き域でも弾性エネルギーと整合する raw_droop_travel_m を使用）
	var fl: RaycastWheelSuspension = _wheels[0]
	var fr: RaycastWheelSuspension = _wheels[1]
	if fl.is_grounded or fr.is_grounded:
		var diff_f: float = fl.raw_droop_travel_m - fr.raw_droop_travel_m
		var f_arb_f: float = chassis_specs.arb_stiffness_front_n_per_m * diff_f
		arb[0] = f_arb_f
		arb[1] = -f_arb_f

	# 後軸 (2=RL, 3=RR)
	var rl: RaycastWheelSuspension = _wheels[2]
	var rr: RaycastWheelSuspension = _wheels[3]
	if rl.is_grounded or rr.is_grounded:
		var diff_r: float = rl.raw_droop_travel_m - rr.raw_droop_travel_m
		var f_arb_r: float = chassis_specs.arb_stiffness_rear_n_per_m * diff_r
		arb[2] = f_arb_r
		arb[3] = -f_arb_r

	return arb


## -----------------------------------------------------------------------------
## 公開制御・テレポート・テレメトリ・エネルギー計測 API
## -----------------------------------------------------------------------------

func set_arb_enabled(enabled: bool) -> void:
	_arb_enabled = enabled


func is_arb_enabled() -> bool:
	return _arb_enabled


func set_front_steer_angle_rad(steer_rad: float) -> void:
	if _wheels.size() >= 2:
		_wheels[0].steer_angle_rad = steer_rad
		_wheels[1].steer_angle_rad = steer_rad


func teleport_to(target_xform: Transform3D) -> void:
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
	for w in _wheels:
		w.reset_state()
	_pending_teleport_xform = clean_xform
	_pending_teleport_frames = 1


func get_wheels() -> Array[RaycastWheelSuspension]:
	return _wheels.duplicate()


func get_wheel(index: int) -> RaycastWheelSuspension:
	if index < 0 or index >= _wheels.size():
		return null
	return _wheels[index]


func get_grounded_wheel_count() -> int:
	var count: int = 0
	for w in _wheels:
		if w.is_grounded:
			count += 1
	return count


func get_total_suspension_force_n() -> float:
	var total: float = 0.0
	for w in _wheels:
		total += w.suspension_force_n
	return total


func get_total_tire_normal_load_n() -> float:
	var total: float = 0.0
	for w in _wheels:
		total += w.tire_normal_load_n
	return total


func get_front_axle_normal_load_n() -> float:
	if _wheels.size() < 2:
		return 0.0
	return _wheels[0].tire_normal_load_n + _wheels[1].tire_normal_load_n


func get_rear_axle_normal_load_n() -> float:
	if _wheels.size() < 4:
		return 0.0
	return _wheels[2].tire_normal_load_n + _wheels[3].tire_normal_load_n


func get_left_side_normal_load_n() -> float:
	if _wheels.size() < 4:
		return 0.0
	return _wheels[0].tire_normal_load_n + _wheels[2].tire_normal_load_n


func get_right_side_normal_load_n() -> float:
	if _wheels.size() < 4:
		return 0.0
	return _wheels[1].tire_normal_load_n + _wheels[3].tire_normal_load_n


func get_com_world_position() -> Vector3:
	return global_transform * center_of_mass


func get_com_height_above_ground_m() -> float:
	var com_y: float = get_com_world_position().y
	var grounded: int = 0
	var avg_ground_y: float = 0.0
	for w in _wheels:
		if w.is_grounded:
			avg_ground_y += w.contact_point_world.y
			grounded += 1
	if grounded > 0:
		return com_y - (avg_ground_y / float(grounded))
	return com_y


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


func get_gravity_mps2() -> float:
	return _last_gravity_mps2


func get_mechanical_energy_summary() -> Dictionary:
	# バネ上剛体の運動エネルギー K + 重力位置エネルギー U_g + ばね/バンプ/ARB 弾性エネルギー U_s
	var k_lin: float = 0.5 * mass * linear_velocity.length_squared()
	var local_w: Vector3 = global_transform.basis.transposed() * angular_velocity
	var eff_inertia: Vector3 = chassis_specs.get_effective_inertia_kg_m2() if chassis_specs != null else inertia
	var k_ang: float = 0.5 * (
		eff_inertia.x * local_w.x * local_w.x
		+ eff_inertia.y * local_w.y * local_w.y
		+ eff_inertia.z * local_w.z * local_w.z
	)
	var k_tot: float = k_lin + k_ang

	var u_grav: float = mass * _last_gravity_mps2 * get_com_world_position().y
	var u_spring: float = 0.0
	for w in _wheels:
		u_spring += w.get_elastic_potential_energy_j()

	var u_arb: float = 0.0
	if _arb_enabled and chassis_specs != null and _wheels.size() >= 4:
		var df: float = _wheels[0].raw_droop_travel_m - _wheels[1].raw_droop_travel_m
		var dr: float = _wheels[2].raw_droop_travel_m - _wheels[3].raw_droop_travel_m
		u_arb = 0.5 * chassis_specs.arb_stiffness_front_n_per_m * df * df + 0.5 * chassis_specs.arb_stiffness_rear_n_per_m * dr * dr

	var u_tot: float = u_grav + u_spring + u_arb
	return {
		"kinetic_linear_j": k_lin,
		"kinetic_angular_j": k_ang,
		"kinetic_j": k_tot,
		"potential_gravity_j": u_grav,
		"potential_spring_j": u_spring,
		"potential_arb_j": u_arb,
		"potential_total_j": u_tot,
		"total_energy_j": k_tot + u_tot,
	}


func get_telemetry() -> Dictionary:
	var wheel_list: Array[Dictionary] = []
	for w in _wheels:
		wheel_list.append(w.get_contact_telemetry(global_transform.basis))
	return {
		"origin": global_position,
		"com_world": get_com_world_position(),
		"com_height_above_ground_m": get_com_height_above_ground_m(),
		"pitch_rad": get_pitch_angle_rad(),
		"roll_rad": get_roll_angle_rad(),
		"pitch_deg": get_pitch_angle_deg(),
		"roll_deg": get_roll_angle_deg(),
		"grounded_wheels": get_grounded_wheel_count(),
		"total_suspension_force_n": get_total_suspension_force_n(),
		"total_tire_normal_load_n": get_total_tire_normal_load_n(),
		"front_axle_normal_load_n": get_front_axle_normal_load_n(),
		"rear_axle_normal_load_n": get_rear_axle_normal_load_n(),
		"arb_enabled": _arb_enabled,
		"suspension_substeps": suspension_substeps,
		"energy": get_mechanical_energy_summary(),
		"wheels": wheel_list,
	}
