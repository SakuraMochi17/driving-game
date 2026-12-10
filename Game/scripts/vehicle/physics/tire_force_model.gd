class_name TireForceModel
extends RefCounted
## Phase 8-C 単輪の接線力。force_world [N] を接地点で車体へ 1 回適用する。
## +Z 前、+Y 上、+X 左。正の ω は前進転がり。右向きの滑りに対する横力は負。
## corner_eff_mass_kg はその輪の接線インパルスに対する車体側等価質量 [kg]。
## external_holding_active は他系統が車体を保持中の通知。二重アンカーを抑止する。

var angular_velocity_rad_s: float = 0.0
var relaxed_slip_ratio: float = 0.0
var relaxed_slip_angle_rad: float = 0.0
var is_static_holding: bool = false
var telemetry: Dictionary = {}

var _specs: TireDynamicsSpecs
var _front: bool
var _radius: float
var _mass: float
var _displacement_world_m := Vector3.ZERO
var _anchor_world_m := Vector3.ZERO
var _last_hold_saturated: bool = false
## Phase 9-E: タイヤ個体の損傷係数（摩耗・パンク）。健全時 1.0 で従来と同一の計算。
var mu_scale: float = 1.0
var rr_scale: float = 1.0


func configure(specs: TireDynamicsSpecs, is_front: bool, wheel_radius_m: float, corner_eff_mass_kg: float) -> void:
	_specs = specs
	_front = is_front
	_radius = maxf(wheel_radius_m, 0.000001)
	_mass = maxf(corner_eff_mass_kg, 0.000001)
	reset()


func reset() -> void:
	angular_velocity_rad_s = 0.0
	_clear_contact()
	telemetry = _empty_sample()


func _clear_contact() -> void:
	relaxed_slip_ratio = 0.0
	relaxed_slip_angle_rad = 0.0
	is_static_holding = false
	_displacement_world_m = Vector3.ZERO
	_last_hold_saturated = false


func _empty_sample() -> Dictionary:
	return {
		"force_world": Vector3.ZERO, "longitudinal_force_n": 0.0, "lateral_force_n": 0.0,
		"rolling_resistance_n": 0.0, "slip_ratio": 0.0, "slip_angle_rad": 0.0,
		"mu_long": 0.0, "mu_lat": 0.0, "max_friction_long_n": 0.0, "max_friction_lat_n": 0.0,
		"friction_utilization": 0.0, "angular_velocity_rad_s": angular_velocity_rad_s,
		"is_static_holding": false, "service_brake_torque_nm": 0.0, "parking_brake_torque_nm": 0.0,
		"park_lock_torque_nm": 0.0, "total_brake_torque_nm": 0.0,
	}


## ピーク位置で接線勾配ゼロ。ピーク後は連続的に滑走摩擦比へ漸近。
func _curve(slip: float, peak: float) -> float:
	var x := absf(slip) / maxf(peak, 0.000001)
	if x <= 1.0:
		return signf(slip) * x * (2.0 - x)
	var tail := (x - 1.0) / x
	return signf(slip) * (1.0 - (1.0 - clampf(_specs.sliding_mu_ratio, 0.0, 1.0)) * tail * tail)


func _ellipse_use(force: Vector2, caps: Vector2) -> float:
	var x := force.x / caps.x if caps.x > 0.0 else 0.0
	var y := force.y / caps.y if caps.y > 0.0 else 0.0
	return sqrt(x * x + y * y)


## 接地点が純転がりに達する力積 [N*s]。制動は ω=0 で必要量だけ反力を出す。
## v' = v + J/m, ω' = soft_threshold(p - RJ, B)/I, Rω' = v' を区分線形に解く。
func _rolling_impulse(v: float, momentum: float, brake_impulse: float, inertia: float) -> float:
	var stop_impulse := -_mass * v
	var locked_momentum := momentum - _radius * stop_impulse
	var residual := move_toward(locked_momentum, 0.0, brake_impulse)
	return stop_impulse + (_radius / inertia) * residual / (1.0 / _mass + _radius * _radius / inertia)


func _passive_force(request: float, equilibrium: float) -> float:
	return clampf(request, minf(0.0, equilibrium), maxf(0.0, equilibrium))


## 暗黙 Euler の接線ばね＋ダンパー。アンカー変位は世界座標で保持し、舵角に追従回転させない。
func _hold_force(v: Vector2, fwd: Vector3, right: Vector3, caps: Vector2, dt: float, contact_point: Variant) -> Vector2:
	_last_hold_saturated = false
	var k := maxf(_specs.static_hold_stiffness_n_per_m, 0.0)
	var c := 2.0 * maxf(_specs.static_hold_damping_ratio, 0.0) * sqrt(k * _mass)
	var damping := c + dt * k
	var implicit_mass_ratio := 1.0 + dt * damping / _mass
	var disp := Vector2(_displacement_world_m.dot(fwd), _displacement_world_m.dot(right))
	var max_disp := maxf(_specs.static_hold_max_disp_m, 0.0)
	var next_disp := disp + v * dt
	# 本車両は接地点を観測できる。速度積分の丸め誤差をばねの自然長へ蓄積しない。
	if contact_point is Vector3:
		var offset: Vector3 = contact_point - _anchor_world_m
		next_disp = Vector2(offset.dot(fwd), offset.dot(right))
	if max_disp > 0.0 and next_disp.length() > max_disp:
		_last_hold_saturated = true
	disp = next_disp.limit_length(max_disp)
	# 摩擦を超える弾性ひずみを解放し、アンカーを接地点へ滑り追従させる。
	if caps.y <= 0.0:
		disp.y = 0.0
	var disp_use := _ellipse_use((k / implicit_mass_ratio) * disp, caps)
	if disp_use > 1.0:
		_last_hold_saturated = true
		disp /= disp_use
	_displacement_world_m = fwd * disp.x + right * disp.y
	var force := -(k * disp + damping * v) / implicit_mass_ratio
	if caps.y <= 0.0:
		force.y = 0.0
	var force_use := _ellipse_use(force, caps)
	if force_use > 1.0:
		_last_hold_saturated = true
		force /= force_use
	return force


func evaluate_step(input: Dictionary) -> Dictionary:
	var dt: float = input.get("dt", 0.0)
	telemetry = _empty_sample()
	telemetry.is_static_holding = is_static_holding
	if _specs == null or dt <= 0.0 or not is_finite(dt):
		return telemetry
	var driven: bool = input.get("is_driven_wheel", _front)
	var drive: float = input.get("drive_torque_nm", 0.0) if driven else 0.0
	var service := _specs.get_service_brake_torque_nm(_front, input.get("service_brake_input", 0.0))
	var parking := maxf(_specs.parking_brake_max_torque_nm, 0.0) if not _front and input.get("parking_brake_engaged", false) else 0.0
	var park_lock := maxf(_specs.park_lock_max_torque_nm, 0.0) if driven and input.get("park_lock_engaged", false) else 0.0
	var brake := service + parking + park_lock
	telemetry.service_brake_torque_nm = service
	telemetry.parking_brake_torque_nm = parking
	telemetry.park_lock_torque_nm = park_lock
	telemetry.total_brake_torque_nm = brake

	var inertia := maxf(_specs.wheel_inertia_kg_m2, 0.000001)
	var momentum := inertia * angular_velocity_rad_s + drive * dt
	var free_omega := move_toward(momentum, 0.0, brake * dt) / inertia
	var load_n := maxf(input.get("normal_load_n", 0.0), 0.0)
	var normal: Vector3 = input.get("contact_normal_world", Vector3.UP)
	normal = normal.normalized()
	var fwd: Vector3 = input.get("wheel_forward_world", Vector3.BACK)
	var supplied_right: Vector3 = input.get("wheel_right_world", Vector3.LEFT)
	var right := fwd.cross(normal)
	if right.is_zero_approx() and normal != Vector3.ZERO:
		right = supplied_right.slide(normal)
	right = right.normalized()
	fwd = normal.cross(right).normalized()
	if not input.get("grounded", false) or load_n <= 0.0 or fwd == Vector3.ZERO:
		_clear_contact()
		angular_velocity_rad_s = free_omega
		telemetry.angular_velocity_rad_s = free_omega
		telemetry.is_static_holding = false
		return telemetry
	right = fwd.cross(normal).normalized()
	var velocity: Vector3 = input.get("contact_velocity_world", Vector3.ZERO)
	var v := Vector2(velocity.dot(fwd), velocity.dot(right))
	var mu_x := _specs.get_effective_mu_long(load_n)
	var mu_y := _specs.get_effective_mu_lat(load_n)
	var caps := Vector2(mu_x, mu_y) * load_n
	if mu_scale != 1.0:
		caps *= clampf(mu_scale, 0.3, 1.0)
	var force := Vector2.ZERO
	var rr := 0.0
	var engage := maxf(_specs.static_hold_engage_speed_mps, 0.0)
	var had_anchor := is_static_holding
	var hold_saturated_force_ready := false
	is_static_holding = (brake > 0.0 and caps.x > 0.0 and v.length() <= engage
		and absf(free_omega * _radius) <= engage and not input.get("external_holding_active", false))
	if is_static_holding:
		var hold_caps := Vector2(minf(caps.x, brake / _radius), caps.y)
		if had_anchor:
			force = _hold_force(v, fwd, right, hold_caps, dt, input.get("contact_point_world"))
			if _last_hold_saturated:
				# 摩擦楕円上限を超過して滑走したフレームは保持フラグを確実に解除する（飽和摩擦力は維持）
				is_static_holding = false
				_displacement_world_m = Vector3.ZERO
				hold_saturated_force_ready = true
		else:
			_anchor_world_m = input.get("contact_point_world", Vector3.ZERO)
			# 捕捉時は残留運動量を散逸させる。容量不足なら動摩擦のまま減速する。
			force = -v * (_mass / dt)
			is_static_holding = _ellipse_use(force, hold_caps) <= 1.0 and (hold_caps.y > 0.0 or force.y == 0.0)
		# 駆動・接地反力の合成がブレーキ容量を超えればロックを解放する。
		if is_static_holding and absf(momentum - force.x * _radius * dt) > brake * dt:
			is_static_holding = false
	if is_static_holding:
		relaxed_slip_ratio = 0.0
		relaxed_slip_angle_rad = 0.0
	elif not hold_saturated_force_ready:
		_displacement_world_m = Vector3.ZERO
		var speed := maxf(absf(v.x), maxf(_specs.low_speed_reg_mps, 0.000001))
		var ratio := (free_omega * _radius - v.x) / speed
		var angle := atan2(v.y, speed)
		var blend := 1.0 - exp(-speed * dt / maxf(_specs.relaxation_length_m, 0.000001))
		relaxed_slip_ratio = lerpf(relaxed_slip_ratio, ratio, blend)
		relaxed_slip_angle_rad = lerpf(relaxed_slip_angle_rad, angle, blend)
		# 転がり抵抗は符号付きの車体抵抗。接地せん断力だけが車輪へ反トルクを与える。
		rr = -clampf(v.x / speed, -1.0, 1.0) * maxf(_specs.rolling_resistance_coeff, 0.0) * load_n * clampf(rr_scale, 1.0, 4.5)
		rr = _passive_force(clampf(rr, -caps.x, caps.x), -v.x * _mass / dt)
		var match_force := _rolling_impulse(v.x + rr * dt / _mass, momentum, brake * dt, inertia) / dt
		var traction := caps.x * _curve(relaxed_slip_ratio, _specs.peak_slip_ratio)
		force.x = rr + _passive_force(traction, match_force)
		var side := -caps.y * _curve(relaxed_slip_angle_rad, _specs.get_peak_slip_angle_rad())
		force.y = _passive_force(side, -v.y * _mass / dt)
	# Vector2 は単精度。境界近傍で丸め誤差分だけ内側へ投影する。
	var scale_factor := minf(1.0, 0.9999995 / maxf(_ellipse_use(force, caps), 0.000001))
	force *= scale_factor
	rr *= scale_factor
	angular_velocity_rad_s = move_toward(momentum - (force.x - rr) * _radius * dt, 0.0, brake * dt) / inertia
	telemetry.force_world = fwd * force.x + right * force.y
	telemetry.longitudinal_force_n = force.x
	telemetry.lateral_force_n = force.y
	telemetry.rolling_resistance_n = rr
	telemetry.slip_ratio = relaxed_slip_ratio
	telemetry.slip_angle_rad = relaxed_slip_angle_rad
	telemetry.mu_long = mu_x
	telemetry.mu_lat = mu_y
	telemetry.max_friction_long_n = caps.x
	telemetry.max_friction_lat_n = caps.y
	telemetry.friction_utilization = _ellipse_use(force, caps)
	telemetry.angular_velocity_rad_s = angular_velocity_rad_s
	telemetry.is_static_holding = is_static_holding
	return telemetry
