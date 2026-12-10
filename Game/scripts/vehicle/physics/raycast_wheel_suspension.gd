class_name RaycastWheelSuspension
extends Node3D
## Phase 8-B 単輪独立レイキャスト・サスペンションモジュール（純粋 SI 単位系）
##
## 【物理モデル】
## - マウント点（本ノード位置）から車体下方向 (-up) へ単一レイキャストを実行し、
##   路面接地点・法線・ストラット長 L_cur を算出する。
## - フルリバウンド基準ストローク: x_droop = L_max_droop - L_cur
## - ばね自由長基準総縮み: x_total = δ_preload + x_droop  (L_free = L_max_droop + δ_preload)
## - 線形スプリング反力: F_spring = k * x_total
## - 漸進バンプストップ反力: F_bs = k_bs * x_bs + k_bs_quad * x_bs^2  (x_bs = max(0, x_droop - x_bs_start))
## - 非対称ダンパー反力: 剛体厳密点速度から圧縮速度 x_dot = -(v_mount · n_road) を計算し、
##   縮み側 (x_dot >= 0) は c_comp、伸び側 (x_dot < 0) は c_reb を適用（離散受動性クランプ付き）。
## - 片側接地拘束: 車体へ作用する垂直反力 F_susp = max(0, F_spring + F_bs + F_arb + F_damper)
##   （路面へ引っ張り付ける負の力は絶対に発生させない）。
## - タイヤ接地垂直荷重（Phase 8-C タイヤモデル用）: F_z = F_susp + m_u * g（接地時）/ 0（浮上時）。

@export var wheel_id: String = "FL"
@export var is_front: bool = true
@export var is_left: bool = true

# 設定済み SI パラメータ（ChassisSuspensionSpecs から注入）
var wheel_radius_m: float = 0.293
var wheel_width_m: float = 0.185
var unsprung_mass_kg: float = 30.0
var corner_sprung_mass_kg: float = 282.0
var max_droop_length_m: float = 0.350
var max_travel_m: float = 0.140
var spring_stiffness_n_per_m: float = 18240.0
var spring_preload_m: float = 0.095
var bump_stop_start_travel_m: float = 0.110
var bump_stop_linear_stiffness_n_per_m: float = 45000.0
var bump_stop_quadratic_stiffness_n_per_m2: float = 2200000.0
var damper_compression_ns_per_m: float = 1225.0
var damper_rebound_ns_per_m: float = 1905.0
var max_bottoming_overshoot_m: float = 0.08

# 将来 Phase 8-C/D 連携用ステア・回転状態
var steer_angle_rad: float = 0.0
var spin_angle_rad: float = 0.0
var angular_velocity_rad_s: float = 0.0

# 毎物理ステップ更新される計測・テレメトリ状態
var is_grounded: bool = false
var contact_point_world: Vector3 = Vector3.ZERO
var contact_normal_world: Vector3 = Vector3.UP
var contact_collider: Object = null
var strut_length_m: float = 0.350
var raw_droop_travel_m: float = 0.0
var droop_travel_m: float = 0.0
var free_compression_m: float = 0.095
var bump_stop_compression_m: float = 0.0
var compression_velocity_mps: float = 0.0
var spring_force_n: float = 0.0
var bump_stop_force_n: float = 0.0
var damper_force_n: float = 0.0
var arb_force_n: float = 0.0
var suspension_force_n: float = 0.0
var tire_normal_load_n: float = 0.0
var hub_local_y: float = 0.237
var hub_world_position: Vector3 = Vector3.ZERO

var _ray_query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()
var _visual_pivot: Node3D
var _spin_pivot: Node3D

# Phase 9-E: 損傷係数（基準値は configure_from_specs の結果を保持し、毎回そこから設定し直す）
var _damage_bases_valid: bool = false
var _base_spring_stiffness: float = 0.0
var _base_damper_compression: float = 0.0
var _base_damper_rebound: float = 0.0
var _base_wheel_radius: float = 0.0
var _damage_radius_offset_m: float = 0.0
var _damage_radius_target_m: float = 0.0
## パンクによる有効半径の変化速度 [m/s]（0.045 m を約 0.5 s で変化させる）
const DAMAGE_RADIUS_RATE_MPS: float = 0.09


func configure_from_specs(
	specs: ChassisSuspensionSpecs,
	p_wheel_id: String,
	p_is_front: bool,
	p_is_left: bool,
	chassis_exclude_rids: Array[RID]
) -> void:
	wheel_id = p_wheel_id
	is_front = p_is_front
	is_left = p_is_left

	wheel_radius_m = maxf(specs.wheel_radius_m, 0.1)
	wheel_width_m = maxf(specs.wheel_width_m, 0.05)

	if is_front:
		unsprung_mass_kg = maxf(specs.unsprung_mass_front_wheel_kg, 0.0)
		corner_sprung_mass_kg = specs.get_front_corner_sprung_mass_kg()
		max_droop_length_m = maxf(specs.max_droop_length_front_m, 0.05)
		max_travel_m = clampf(specs.max_travel_front_m, 0.02, max_droop_length_m - 0.02)
		spring_stiffness_n_per_m = maxf(specs.spring_stiffness_front_n_per_m, 100.0)
		spring_preload_m = maxf(specs.spring_preload_front_m, 0.0)
		bump_stop_start_travel_m = clampf(specs.bump_stop_start_travel_front_m, 0.0, max_travel_m)
		damper_compression_ns_per_m = specs.get_damper_compression_ns_per_m(true)
		damper_rebound_ns_per_m = specs.get_damper_rebound_ns_per_m(true)
	else:
		unsprung_mass_kg = maxf(specs.unsprung_mass_rear_wheel_kg, 0.0)
		corner_sprung_mass_kg = specs.get_rear_corner_sprung_mass_kg()
		max_droop_length_m = maxf(specs.max_droop_length_rear_m, 0.05)
		max_travel_m = clampf(specs.max_travel_rear_m, 0.02, max_droop_length_m - 0.02)
		spring_stiffness_n_per_m = maxf(specs.spring_stiffness_rear_n_per_m, 100.0)
		spring_preload_m = maxf(specs.spring_preload_rear_m, 0.0)
		bump_stop_start_travel_m = clampf(specs.bump_stop_start_travel_rear_m, 0.0, max_travel_m)
		damper_compression_ns_per_m = specs.get_damper_compression_ns_per_m(false)
		damper_rebound_ns_per_m = specs.get_damper_rebound_ns_per_m(false)

	bump_stop_linear_stiffness_n_per_m = maxf(specs.bump_stop_linear_stiffness_n_per_m, 0.0)
	bump_stop_quadratic_stiffness_n_per_m2 = maxf(specs.bump_stop_quadratic_stiffness_n_per_m2, 0.0)
	max_bottoming_overshoot_m = maxf(specs.max_bottoming_overshoot_m, 0.0)

	var half_track: float = (specs.track_front_m if is_front else specs.track_rear_m) * 0.5
	var local_x: float = half_track if is_left else -half_track
	var local_y: float = specs.mount_height_front_m if is_front else specs.mount_height_rear_m
	var local_z: float = specs.wheel_front_z_m if is_front else specs.wheel_rear_z_m
	position = Vector3(local_x, local_y, local_z)

	_ray_query.exclude = chassis_exclude_rids
	_ray_query.collide_with_areas = false
	_ray_query.collide_with_bodies = true
	# Phase 9-E: 一般車両（layer 2）・徒歩プレイヤー（layer 3）・歩行者（layer 5）は路面として扱わない
	_ray_query.collision_mask = 0xFFFFFFFF & ~(2 | 4 | 16)
	_base_spring_stiffness = spring_stiffness_n_per_m
	_base_damper_compression = damper_compression_ns_per_m
	_base_damper_rebound = damper_rebound_ns_per_m
	_base_wheel_radius = wheel_radius_m
	_damage_bases_valid = true
	_damage_radius_offset_m = 0.0
	_damage_radius_target_m = 0.0
	reset_state()


func apply_damage_scales(spring_scale: float, damper_scale: float, radius_offset_target_m: float) -> void:
	if not _damage_bases_valid:
		_base_spring_stiffness = spring_stiffness_n_per_m
		_base_damper_compression = damper_compression_ns_per_m
		_base_damper_rebound = damper_rebound_ns_per_m
		_base_wheel_radius = wheel_radius_m
		_damage_bases_valid = true
	spring_stiffness_n_per_m = maxf(_base_spring_stiffness * clampf(spring_scale, 0.55, 1.0), 100.0)
	damper_compression_ns_per_m = _base_damper_compression * clampf(damper_scale, 0.35, 1.0)
	damper_rebound_ns_per_m = _base_damper_rebound * clampf(damper_scale, 0.35, 1.0)
	_damage_radius_target_m = clampf(radius_offset_target_m if is_finite(radius_offset_target_m) else 0.0, -0.05, 0.0)


## 有効半径を目標へ漸進させる。まだ変化中なら true。
func step_damage_radius_ramp(dt: float) -> bool:
	if not _damage_bases_valid:
		return false
	_damage_radius_offset_m = move_toward(_damage_radius_offset_m, _damage_radius_target_m, DAMAGE_RADIUS_RATE_MPS * maxf(dt, 0.0))
	wheel_radius_m = maxf(_base_wheel_radius + _damage_radius_offset_m, 0.1)
	return not is_equal_approx(_damage_radius_offset_m, _damage_radius_target_m)


func get_damage_radius_offset_m() -> float:
	return _damage_radius_offset_m


func reset_state() -> void:
	is_grounded = false
	contact_point_world = Vector3.ZERO
	contact_normal_world = Vector3.UP
	contact_collider = null
	strut_length_m = max_droop_length_m
	hub_local_y = position.y - strut_length_m
	raw_droop_travel_m = 0.0
	droop_travel_m = 0.0
	free_compression_m = spring_preload_m
	bump_stop_compression_m = 0.0
	compression_velocity_mps = 0.0
	spring_force_n = 0.0
	bump_stop_force_n = 0.0
	damper_force_n = 0.0
	arb_force_n = 0.0
	suspension_force_n = 0.0
	tire_normal_load_n = 0.0
	steer_angle_rad = 0.0
	spin_angle_rad = 0.0
	angular_velocity_rad_s = 0.0
	if _visual_pivot != null:
		_visual_pivot.position = Vector3(0.0, -strut_length_m, 0.0)
		_visual_pivot.rotation = Vector3.ZERO


func build_debug_wheel_visual() -> void:
	if _visual_pivot != null:
		_visual_pivot.queue_free()
		_visual_pivot = null
		_spin_pivot = null

	_visual_pivot = Node3D.new()
	_visual_pivot.name = "WheelVisualPivot"
	_visual_pivot.position = Vector3(0.0, -strut_length_m, 0.0)
	add_child(_visual_pivot)

	_spin_pivot = Node3D.new()
	_spin_pivot.name = "WheelSpinPivot"
	_visual_pivot.add_child(_spin_pivot)

	var tire_mat := StandardMaterial3D.new()
	tire_mat.albedo_color = Color(0.11, 0.11, 0.12)
	tire_mat.roughness = 0.88

	var rim_mat := StandardMaterial3D.new()
	rim_mat.albedo_color = Color(0.76, 0.78, 0.82)
	rim_mat.metallic = 0.55
	rim_mat.roughness = 0.30

	var tire := MeshInstance3D.new()
	tire.name = "TireMesh"
	var tire_cyl := CylinderMesh.new()
	tire_cyl.top_radius = wheel_radius_m
	tire_cyl.bottom_radius = wheel_radius_m
	tire_cyl.height = wheel_width_m
	tire_cyl.radial_segments = 20
	tire.mesh = tire_cyl
	tire.material_override = tire_mat
	tire.rotation_degrees = Vector3(0.0, 0.0, 90.0)
	_spin_pivot.add_child(tire)

	var rim := MeshInstance3D.new()
	rim.name = "RimMesh"
	var rim_cyl := CylinderMesh.new()
	rim_cyl.top_radius = wheel_radius_m * 0.62
	rim_cyl.bottom_radius = wheel_radius_m * 0.62
	rim_cyl.height = wheel_width_m + 0.015
	rim_cyl.radial_segments = 16
	rim.mesh = rim_cyl
	rim.material_override = rim_mat
	rim.rotation_degrees = Vector3(0.0, 0.0, 90.0)
	_spin_pivot.add_child(rim)


func get_min_strut_length_m() -> float:
	return maxf(max_droop_length_m - max_travel_m, 0.02)


func get_spring_free_length_m() -> float:
	return max_droop_length_m + spring_preload_m


func sample_contact(
	space_state: PhysicsDirectSpaceState3D,
	chassis_xform: Transform3D,
	chassis_com_world: Vector3,
	chassis_linear_vel: Vector3,
	chassis_angular_vel: Vector3
) -> void:
	var chassis_up: Vector3 = chassis_xform.basis.y.normalized()
	var mount_world: Vector3 = chassis_xform * position
	var ray_max_len: float = max_droop_length_m + wheel_radius_m
	var ray_to: Vector3 = mount_world - chassis_up * ray_max_len

	_ray_query.from = mount_world
	_ray_query.to = ray_to
	var hit: Dictionary = space_state.intersect_ray(_ray_query)

	if hit.is_empty():
		is_grounded = false
		contact_point_world = ray_to
		contact_normal_world = chassis_up
		contact_collider = null
		strut_length_m = max_droop_length_m
		hub_local_y = position.y - strut_length_m
		raw_droop_travel_m = 0.0
		droop_travel_m = 0.0
		free_compression_m = spring_preload_m
		bump_stop_compression_m = 0.0
		compression_velocity_mps = 0.0
		hub_world_position = mount_world - chassis_up * strut_length_m
		return

	var hit_pos: Vector3 = hit["position"] as Vector3
	var hit_normal: Vector3 = (hit["normal"] as Vector3).normalized()
	var hit_dist: float = mount_world.distance_to(hit_pos)
	var raw_strut_len: float = hit_dist - wheel_radius_m
	var min_strut_len: float = get_min_strut_length_m()

	is_grounded = true
	contact_point_world = hit_pos
	contact_normal_world = hit_normal
	contact_collider = hit.get("collider", null)

	# 物理ストローク算出（極端な落下時の底突き貫通を防ぐため、ハードストップ超過分も漸進剛性へ反映）
	raw_droop_travel_m = clampf(max_droop_length_m - raw_strut_len, 0.0, max_travel_m + max_bottoming_overshoot_m)
	droop_travel_m = clampf(raw_droop_travel_m, 0.0, max_travel_m)
	# ビジュアル用ストラット長は物理許容範囲 [min_strut_len, max_droop_length_m] 内に厳密クランプし路面貫通を防止
	strut_length_m = clampf(raw_strut_len, min_strut_len, max_droop_length_m)
	hub_local_y = position.y - strut_length_m
	free_compression_m = spring_preload_m + raw_droop_travel_m
	bump_stop_compression_m = maxf(0.0, raw_droop_travel_m - bump_stop_start_travel_m)
	hub_world_position = mount_world - chassis_up * strut_length_m

	# 力作用点（接地点）における剛体厳密点速度から圧縮速度を算出
	# これにより F_damper * n と v_contact の内積 <= 0（厳密受動性）を車体回転・傾斜時も構造的に保証する
	var r_arm: Vector3 = contact_point_world - chassis_com_world
	var v_contact: Vector3 = chassis_linear_vel + chassis_angular_vel.cross(r_arm)
	compression_velocity_mps = -v_contact.dot(hit_normal)


func evaluate_forces(p_arb_force_n: float, step_dt: float, gravity_mps2: float) -> void:
	arb_force_n = p_arb_force_n
	if not is_grounded:
		spring_force_n = 0.0
		bump_stop_force_n = 0.0
		damper_force_n = 0.0
		arb_force_n = 0.0
		suspension_force_n = 0.0
		tire_normal_load_n = 0.0
		return

	spring_force_n = spring_stiffness_n_per_m * free_compression_m

	if bump_stop_compression_m > 0.0:
		bump_stop_force_n = (
			bump_stop_linear_stiffness_n_per_m * bump_stop_compression_m
			+ bump_stop_quadratic_stiffness_n_per_m2 * bump_stop_compression_m * bump_stop_compression_m
		)
	else:
		bump_stop_force_n = 0.0

	var c_damp: float = damper_compression_ns_per_m if compression_velocity_mps >= 0.0 else damper_rebound_ns_per_m
	var raw_damper_n: float = c_damp * compression_velocity_mps
	# 離散時間受動性ガード: 単一ステップで法線方向速度を反転させてエネルギー注入しないよう上限クランプ
	var safe_dt: float = maxf(step_dt, 1.0 / 1000.0)
	var max_passive_damper_n: float = (corner_sprung_mass_kg / safe_dt) * absf(compression_velocity_mps) * 0.85
	damper_force_n = clampf(raw_damper_n, -max_passive_damper_n, max_passive_damper_n)

	# 片側接地拘束: タイヤは車体を押し上げることのみ可能（路面へ引き込む負反力を禁止）
	suspension_force_n = maxf(0.0, spring_force_n + bump_stop_force_n + arb_force_n + damper_force_n)
	# タイヤ接地面の総垂直荷重（バネ上反力 + バネ下自重の路面法線成分 m_u * g * cos(theta)）
	tire_normal_load_n = suspension_force_n + unsprung_mass_kg * gravity_mps2 * maxf(contact_normal_world.y, 0.0)


func sync_visuals(delta: float = 0.0) -> void:
	if delta > 0.0 and absf(angular_velocity_rad_s) > 0.0001:
		spin_angle_rad = fposmod(spin_angle_rad + angular_velocity_rad_s * delta, TAU)
	if _visual_pivot == null:
		return
	_visual_pivot.position = Vector3(0.0, -strut_length_m, 0.0)
	_visual_pivot.rotation = Vector3(0.0, steer_angle_rad, 0.0)
	if _spin_pivot != null:
		_spin_pivot.rotation = Vector3(spin_angle_rad, 0.0, 0.0)


func get_visual_pivot() -> Node3D:
	return _visual_pivot


func get_hub_world_position() -> Vector3:
	return hub_world_position


func get_wheel_forward_world(chassis_basis: Basis) -> Vector3:
	var local_fwd: Vector3 = Vector3(sin(steer_angle_rad), 0.0, cos(steer_angle_rad))
	return (chassis_basis * local_fwd).normalized()


func get_wheel_right_world(chassis_basis: Basis) -> Vector3:
	# 車両ローカルは +Z=前, +Y=上, +X=左 のため、右方向は fwd x up = (-cos(steer), 0, sin(steer))
	var local_right: Vector3 = Vector3(-cos(steer_angle_rad), 0.0, sin(steer_angle_rad))
	return (chassis_basis * local_right).normalized()


func get_elastic_potential_energy_j() -> float:
	# ばね弾性エネルギー U_spring = 1/2 k x_total^2 + バンプストップ積分エネルギー
	var x_tot: float = free_compression_m if is_grounded else spring_preload_m
	var u_spring: float = 0.5 * spring_stiffness_n_per_m * x_tot * x_tot
	var u_bs: float = 0.0
	if is_grounded and bump_stop_compression_m > 0.0:
		var xb: float = bump_stop_compression_m
		u_bs = (
			0.5 * bump_stop_linear_stiffness_n_per_m * xb * xb
			+ (1.0 / 3.0) * bump_stop_quadratic_stiffness_n_per_m2 * xb * xb * xb
		)
	return u_spring + u_bs


func get_contact_telemetry(chassis_basis: Basis) -> Dictionary:
	return {
		"wheel_id": wheel_id,
		"is_front": is_front,
		"is_left": is_left,
		"grounded": is_grounded,
		"contact_point": contact_point_world,
		"contact_normal": contact_normal_world,
		"hub_position": hub_world_position,
		"wheel_forward": get_wheel_forward_world(chassis_basis),
		"wheel_right": get_wheel_right_world(chassis_basis),
		"strut_length_m": strut_length_m,
		"droop_travel_m": droop_travel_m,
		"raw_droop_travel_m": raw_droop_travel_m,
		"free_compression_m": free_compression_m,
		"bump_stop_compression_m": bump_stop_compression_m,
		"compression_velocity_mps": compression_velocity_mps,
		"spring_force_n": spring_force_n,
		"bump_stop_force_n": bump_stop_force_n,
		"damper_force_n": damper_force_n,
		"arb_force_n": arb_force_n,
		"suspension_force_n": suspension_force_n,
		"tire_normal_load_n": tire_normal_load_n,
		"steer_angle_rad": steer_angle_rad,
	}
