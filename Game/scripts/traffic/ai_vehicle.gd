class_name AIVehicle
extends RigidBody3D
## 一般車両・駐車車両の軽量物理ボディ（TRAFFIC_SYSTEM.md §4.2）。
## - 判断（AIDriver）とは分離し、ここは「加減速・操舵の指令」を力とトルクに変換するだけ
## - 座標を直接書き換えず、RigidBody3D の力・トルク・接触で動くので、衝突時は質量どおりに押し合う
## - 車高は 1 本の下向きレイ＋ばねで保持し、横転は扱わない（X/Z 回転を固定。軽量物理の割り切り）
## - 損傷は自車と同じ VehicleDamageController / VehicleDamageModifiers を使う

signal disabled_changed(disabled: bool)

const LAYER_AI_VEHICLE: int = 2
const GRAVITY: float = 9.81
const WHEELBASE_M: float = 2.4
const WHEEL_RADIUS_M: float = 0.293
## 衝突箱は自車（統合物理: 幅 1.69・長さ 3.7・上端 1.16 m）と同じ平面外形。下端は見た目のバンパー下端（0.26 m）と
## 車体下部（0.34 m）の間の 0.30 m とし、自車（0.185 m）より少し高くして路面の継ぎ目・車止め（0.16 m）に掛からないようにする。
## 当初（9-E 途中）は坂道下端の張り出し対策で 0.40 m にしていたが、張り出しは道路形状側で解消した（TRAFFIC_SYSTEM.md §4.2）。
const BODY_SIZE: Vector3 = Vector3(1.69, 0.88, 3.7)
const BODY_CENTER: Vector3 = Vector3(0.0, 0.74, 0.0)
const RIDE_SPRING: float = 70.0
const RIDE_DAMPER: float = 14.0
const RIDE_RAY_UP_M: float = 1.0
const RIDE_RAY_LEN_M: float = 1.6
## 車高レイ: 中央・前軸・後軸。車体は前後に傾かない（X/Z 回転固定）ため、前後軸の平均と中央の高い方に合わせる。
## （先読みレイで最高路面に合わせる方式は坂の手前・段差の前後で車体が浮くため廃止）
const RIDE_RAY_OFFSETS_Z: Array[float] = [0.0, 1.2, -1.2]
const RIDE_MAX_STEP_M: float = 0.5
const MAX_DRIVE_ACCEL: float = 2.6
const MAX_BRAKE_DECEL: float = 7.5
const BASE_MU: float = 0.95
const ROLLING_DECEL: float = 0.12
const PUNCTURE_PULL_RAD_S: float = 0.035

var vehicle_id: String = ""
var is_parked: bool = false
var damage: VehicleDamageController
var visuals: VehicleVisuals
var lights := VehicleLightController.new()
var ground_exclude: Array[RID] = []

## AIDriver からの指令（毎物理フレーム使う。判断更新が間引かれても最後の指令を保持）
var cmd_accel_mps2: float = 0.0
var cmd_steer_rad: float = 0.0
var cmd_hold: bool = true
var cmd_headlights: bool = false
var cmd_blinker: int = 0

var _mods: VehicleDamageModifiers = VehicleDamageModifiers.new()
var _disabled: bool = false
var _grounded: bool = false
var _wheel_nodes: Array[Node3D] = []
var _wheel_spin: float = 0.0
var _visual_accum: float = 0.0
var _last_blinker: int = 0
var visual_update_interval_sec: float = 0.0


func configure(p_id: String, color: Color, profile: VehicleLightProfile, p_parked: bool, p_mass: float = 1000.0) -> void:
	vehicle_id = p_id
	is_parked = p_parked
	name = "AIVehicle_%s" % p_id
	mass = p_mass
	collision_layer = LAYER_AI_VEHICLE
	collision_mask = 1 | LAYER_AI_VEHICLE
	# 道路復帰（R）の交通安全検査の対象（走行・駐車・事故車すべて）
	add_to_group(RoadRecoveryPlanner.HAZARD_GROUP)
	axis_lock_angular_x = true
	axis_lock_angular_z = true
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0.0, 0.45, 0.1)
	linear_damp = 0.0
	angular_damp = 0.5
	can_sleep = true
	var pm := PhysicsMaterial.new()
	pm.friction = 0.6
	pm.bounce = 0.05
	physics_material_override = pm
	var cs := CollisionShape3D.new()
	cs.name = "BodyShape"
	var box := BoxShape3D.new()
	box.size = BODY_SIZE
	cs.shape = box
	cs.position = BODY_CENTER
	add_child(cs)
	for p in [Vector3(0.74, WHEEL_RADIUS_M, 1.2), Vector3(-0.74, WHEEL_RADIUS_M, 1.2), Vector3(0.74, WHEEL_RADIUS_M, -1.2), Vector3(-0.74, WHEEL_RADIUS_M, -1.2)]:
		var w := Node3D.new()
		w.position = p
		add_child(w)
		_wheel_nodes.append(w)
	visuals = VehicleVisuals.new()
	visuals.name = "Visuals"
	visuals.body_color = color
	visuals.build_interior = false
	add_child(visuals)
	visuals.setup_visuals(self, _wheel_nodes, WHEEL_RADIUS_M, profile)
	lights.configure(profile)
	damage = VehicleDamageController.new()
	add_child(damage)
	damage.setup(self, vehicle_id, profile != null and profile.has_high_mount_stop_lamp)
	damage.drivable_changed.connect(_on_drivable_changed)


## VehicleDamageController から呼ばれる（自車と同じインターフェース）。
func apply_damage_modifiers(mods: VehicleDamageModifiers) -> void:
	_mods = mods if mods != null else VehicleDamageModifiers.new()
	lights.set_broken_lamps(_mods.broken_lamps)
	if visuals != null:
		visuals.set_tire_flat_states(Array(_mods.tire_punctured))
	if not _mods.engine_operable or not _mods.drive_operable:
		_set_disabled(true)


func get_damage_modifiers() -> VehicleDamageModifiers:
	return _mods


func is_disabled() -> bool:
	return _disabled


func _on_drivable_changed(drivable: bool) -> void:
	_set_disabled(not drivable)


func _set_disabled(v: bool) -> void:
	if v == _disabled:
		return
	_disabled = v
	disabled_changed.emit(v)


func set_command(accel_mps2: float, steer_rad: float, hold: bool) -> void:
	cmd_accel_mps2 = accel_mps2 if is_finite(accel_mps2) else 0.0
	cmd_steer_rad = clampf(steer_rad if is_finite(steer_rad) else 0.0, -0.6, 0.6)
	cmd_hold = hold
	if not hold or absf(accel_mps2) > 0.01:
		sleeping = false


func get_forward() -> Vector3:
	var f: Vector3 = global_transform.basis.z
	f.y = 0.0
	return f.normalized() if f.length_squared() > 0.0001 else Vector3.BACK


func get_forward_speed() -> float:
	return linear_velocity.dot(get_forward())


func get_speed_kmh() -> float:
	return linear_velocity.length() * 3.6


func is_grounded() -> bool:
	return _grounded


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	var dt: float = maxf(state.step, 0.0001)
	var ground_y: float = -INF
	var xf: Transform3D = state.transform
	var origin: Vector3 = xf.origin
	var v: Vector3 = state.linear_velocity
	# 車高：中央・前軸・後軸のレイ。前後軸の平均（車体中心の路面高さ）と中央の高い方に合わせる
	var excl: Array[RID] = [get_rid()]
	excl.append_array(ground_exclude)
	var space: PhysicsDirectSpaceState3D = state.get_space_state()
	var hits: Array[float] = []
	for off_z in RIDE_RAY_OFFSETS_Z:
		var from: Vector3 = origin + xf.basis.z * off_z + Vector3.UP * RIDE_RAY_UP_M
		var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * RIDE_RAY_LEN_M, 1)
		query.exclude = excl
		var hit: Dictionary = space.intersect_ray(query)
		# 車体より高い障害物（壁・柵の上面）は路面として扱わない
		if not hit.is_empty() and (hit["position"] as Vector3).y < origin.y + RIDE_MAX_STEP_M:
			hits.append((hit["position"] as Vector3).y)
		else:
			hits.append(-INF)
	ground_y = _ride_ground_height(hits[0], hits[1], hits[2])
	_grounded = false
	if ground_y == -INF:
		return
	var h: float = origin.y - ground_y
	if h > 0.45:
		return
	_grounded = true
	var fy: float = mass * (GRAVITY + RIDE_SPRING * (-h) - RIDE_DAMPER * v.y)
	state.apply_central_force(Vector3(0.0, maxf(fy, 0.0), 0.0))

	var fwd: Vector3 = xf.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.BACK
	var side: Vector3 = Vector3.UP.cross(fwd).normalized()
	var v_long: float = v.dot(fwd)
	var v_lat: float = v.dot(side)
	var mu_scale: float = 1.0
	var rr_scale: float = 1.0
	for i in range(4):
		mu_scale += (_mods.tire_mu_scale[i] - 1.0) * 0.25
		rr_scale += (_mods.tire_rr_scale[i] - 1.0) * 0.25
	var mu: float = BASE_MU * clampf(mu_scale, 0.2, 1.0)
	var f_max: float = mu * mass * GRAVITY

	# 縦方向：駆動・制動の指令＋転がり抵抗。停止保持はブレーキ（静摩擦）として扱う
	var a_cmd: float = cmd_accel_mps2
	if _disabled or is_parked:
		a_cmd = -MAX_BRAKE_DECEL
	var f_long: float = 0.0
	var hold: bool = cmd_hold or _disabled or is_parked
	if a_cmd >= 0.0 and not hold:
		f_long = mass * minf(a_cmd, MAX_DRIVE_ACCEL * _mods.get_drive_torque_scale())
	elif a_cmd < 0.0 or hold:
		var decel: float = minf(-minf(a_cmd, 0.0), MAX_BRAKE_DECEL * clampf(_mods.brake_torque_scale, 0.1, 1.0))
		if hold:
			decel = MAX_BRAKE_DECEL * clampf(_mods.brake_torque_scale, 0.3, 1.0)
		var stop_force: float = absf(v_long) * mass / dt
		f_long = -signf(v_long) * minf(mass * decel, stop_force)
	var rr: float = ROLLING_DECEL * clampf(rr_scale, 1.0, 4.5) * mass
	f_long -= signf(v_long) * minf(rr, absf(v_long) * mass / dt)

	# 横方向：タイヤ横力で横滑りを打ち消す（摩擦円で上限）
	var lat_gain: float = 0.85 if not (_disabled or is_parked) else 1.0
	var f_lat: float = -v_lat * mass / dt * lat_gain
	var f_vec: Vector2 = Vector2(f_long, f_lat)
	if f_vec.length() > f_max:
		f_vec = f_vec.normalized() * f_max
	state.apply_central_force(fwd * f_vec.x + side * f_vec.y)

	# ヨー：自転車モデルの目標ヨーレートへトルクで寄せる。パンクは片側へ流れる
	var pull: float = 0.0
	if _mods.tire_punctured[0] or _mods.tire_punctured[2]:
		pull += PUNCTURE_PULL_RAD_S
	if _mods.tire_punctured[1] or _mods.tire_punctured[3]:
		pull -= PUNCTURE_PULL_RAD_S
	var steer: float = 0.0 if (_disabled or is_parked) else cmd_steer_rad * clampf(_mods.max_steer_scale, 0.2, 1.0)
	var omega_target: float = v_long * tan(steer) / WHEELBASE_M + pull * clampf(absf(v_long) / 8.0, 0.0, 1.0)
	var inertia_y: float = mass * (BODY_SIZE.x * BODY_SIZE.x + BODY_SIZE.z * BODY_SIZE.z) / 12.0
	var torque: float = (omega_target - state.angular_velocity.y) * inertia_y / dt * 0.5
	var t_max: float = f_max * 1.4
	state.apply_torque(Vector3(0.0, clampf(torque, -t_max, t_max), 0.0))


## 車体中心の路面高さ（-INF = 路面なし）。前後軸の平均を基本とし、片側しか当たらなければその値。中央の方が高ければ中央。
static func _ride_ground_height(center: float, front: float, rear: float) -> float:
	var axle: float = -INF
	if front > -INF and rear > -INF:
		axle = (front + rear) * 0.5
	elif front > -INF:
		axle = front
	elif rear > -INF:
		axle = rear
	return maxf(center, axle)


func _physics_process(delta: float) -> void:
	var v_long: float = get_forward_speed()
	var foot_brake: bool = (cmd_accel_mps2 < -0.3 or cmd_hold) and not is_parked
	if cmd_blinker != _last_blinker:
		lights.clear_blinkers()
		if cmd_blinker < 0:
			lights.toggle_left_blinker()
		elif cmd_blinker > 1:
			lights.toggle_hazard()
		elif cmd_blinker > 0:
			lights.toggle_right_blinker()
		_last_blinker = cmd_blinker
	lights.step(delta, cmd_headlights and not is_parked, foot_brake and not _disabled, false, v_long < -0.3)
	_wheel_spin = fmod(_wheel_spin + v_long * delta / WHEEL_RADIUS_M, TAU)
	_visual_accum += delta
	if _visual_accum >= visual_update_interval_sec:
		_visual_accum = 0.0
		if visuals != null and visuals.is_visible_in_tree():
			visuals.apply_light_state(lights.get_light_state(), cmd_steer_rad)
			for i in range(_wheel_nodes.size()):
				var w: Node3D = _wheel_nodes[i]
				w.rotation = Vector3(_wheel_spin, cmd_steer_rad if i < 2 else 0.0, 0.0)


func get_debug_state() -> Dictionary:
	return {
		"id": vehicle_id, "parked": is_parked, "disabled": _disabled, "grounded": _grounded,
		"speed_kmh": get_speed_kmh(), "accel_cmd": cmd_accel_mps2, "steer_cmd": cmd_steer_rad,
		"position": global_position, "damage": damage.state.get_summary() if damage != null and damage.state != null else {},
	}
