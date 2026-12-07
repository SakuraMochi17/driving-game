extends SceneTree
## 通常プレイの車両シーンを、同一材質の長い直線路で計測する。
const NEW := preload("res://scenes/vehicles/compact_car.tscn")
const OLD := preload("res://scenes/vehicles/compact_car_legacy_v007.tscn")
const Gear := TransmissionBase.ShiftPosition
var car: Variant
var road := StaticBody3D.new()
var legacy := false
var failures := 0
var checks := 0


func _init() -> void:
	run.call_deferred()


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("[FAIL] ", label)


func frames(n: int) -> void:
	for i in n:
		await physics_frame


func setup(grade := 0.0, engine := true, gear := Gear.D) -> void:
	if is_instance_valid(car):
		car.queue_free()
		await frames(2)
	road.rotation.x = -atan(grade)
	car = (OLD if legacy else NEW).instantiate()
	car.rotation = road.rotation
	car.position = road.transform.basis.y * 0.25
	root.add_child(car)
	car.set_external_input(0, 1, 0, true)
	await frames(90)
	if engine:
		car.try_start_engine()
		await frames(75)
	check(car.get_grounded_wheel_count() == 4, "four contacts")
	check(car.is_engine_running() == engine, "ignition")
	if gear != Gear.P:
		check(car.request_shift_position(gear), "select range")
	car.set_parking_brake_engaged(false)


func speed() -> float:
	return car.get_forward_speed_mps() * 3.6


func tank() -> float:
	return car.get_fuel_system().get_fuel_l()


func accelerate(target: float, throttle := 1.0) -> bool:
	car.set_external_input(throttle, 0, 0)
	for tick in 3600:
		if speed() >= target:
			return true
		await physics_frame
	check(false, "target speed %s" % target)
	return false


func performance() -> void:
	await setup()
	var fuel := tank()
	var milestones := [40, 60, 100]
	var gear: int = car.get_current_gear()
	car.set_external_input(1, 0, 0)
	for tick in range(1, 3601):
		await physics_frame
		if gear != car.get_current_gear():
			gear = car.get_current_gear()
			print("shift ", gear, " ", speed())
		if speed() >= milestones.front():
			print("accel ", milestones.pop_front(), " ", tick / 60.0, " ", fuel - tank())
			if milestones.is_empty():
				break
	check(milestones.is_empty(), "0-100")
	for target in [100, 60]:
		await setup()
		if await accelerate(target):
			var pos: Vector3 = car.position
			car.set_external_input(0, 1, 0)
			for i in 900:
				await physics_frame
				if speed() <= 0.1:
					break
			check(speed() <= 0.1, "brake stop")
			print("brake ", target, " ", car.position.z - pos.z)
	for mode in ["partial", "keyboard", "hill", "D creep", "R creep"]:
		await setup(0.05 if mode == "hill" else 0.0, true, Gear.R if mode == "R creep" else Gear.D)
		car.set_external_input(0.4 if mode in ["partial", "hill"] else 0.0, 0, 0)
		if mode == "keyboard":
			car.get_input_handler().clear_external_input()
			car.get_input_handler().set_keyboard_throttle_test_override(true, true)
		var start: Vector3 = car.position
		var odo: float = car.get_odometer_m()
		fuel = tank()
		await frames(30)
		var opening: float = car.get_input_handler().get_keyboard_throttle_value()
		var slow_start: Variant = null
		var slow_odo := 0.0
		var slow_distance := 0.0
		var slow_counted := 0.0
		for tick in 570:
			await physics_frame
			if mode.ends_with("creep") and absf(speed()) >= 1 and absf(speed()) <= 3:
				if slow_start == null:
					slow_start = car.position
					slow_odo = car.get_odometer_m()
				slow_distance = car.position.distance_to(slow_start)
				slow_counted = car.get_odometer_m() - slow_odo
		if mode.ends_with("creep"):
			print(mode, " 1-3 km/h measured/counted ", slow_distance, " ", slow_counted)
			check(slow_distance > 0 and slow_counted > 0, "low speed odometer")
			if not legacy:
				check(absf(slow_distance - slow_counted) < 0.02, "low speed accuracy")
		if mode == "keyboard":
			check(opening > 0 and opening < 1, "keyboard ramp")
		check(speed() < 0 if mode == "R creep" else speed() > 0, "travel direction")
		print(mode, " speed/dist/odo/L/kb0.5s ", speed(), " ", car.position.distance_to(start), " ", car.get_odometer_m()-odo, " ", fuel-tank(), " ", opening)
	await setup()
	car.set_external_input(0.55, 0, 0)
	gear = 1
	for i in 5400:
		await physics_frame
		if car.get_current_gear() != gear:
			gear = car.get_current_gear()
			print("55% shift gear/s/kmh ", gear, " ", (i+1)/60.0, " ", speed())
			if gear == 4:
				break
	check(gear == 4, "four forward ratios")
	await setup(0, true, Gear.N)
	car.apply_central_impulse(Vector3.RIGHT * car.mass * 5.0)
	await frames(2)
	var lateral: float = car.get_horizontal_speed_mps()
	var accepted: bool = car.request_shift_position(Gear.P)
	print("slide horizontal/P accepted ", lateral, " ", accepted)
	check(lateral > 3 and (legacy or not accepted), "lateral park interlock")


func cruise(target: int, grade := 0.0, steer := -1.0) -> void:
	await setup(grade)
	# 同じ PI ドライバが両車の通常ペダルを操作。着速・変速中は測定外。
	var integral := 0.0
	var stable := 0
	var locked_ticks := 0
	var count := 0
	var fuel := 0.0
	var distance := 0.0
	var sums := PackedFloat64Array([0, 0, 0, 0, 0])
	var gear: int = 0
	for tick in 10800:
		var error := target - speed()
		integral = clampf(integral + error * 0.002, 0, 1)
		var pedal := clampf(0.12 * error + integral, 0, 1)
		car.set_external_input(pedal, 0, 0)
		await physics_frame
		if absf(speed() - target) > 0.25 or gear != car.get_current_gear():
			stable = 0
			count = 0
			locked_ticks = 0
			sums.fill(0)
			gear = car.get_current_gear()
			continue
		gear = car.get_current_gear()
		stable += 1
		if stable == 600:
			fuel = tank()
			distance = car.get_odometer_m()
		elif stable > 600:
			count += 1
			sums[0] += car.get_engine_rpm()
			sums[1] += pedal
			sums[2] += car.get_engine_load()
			sums[3] += car.powertrain.get_output_torque_nm() * car.get_engine_rpm() * TAU / 60000
			if not legacy:
				sums[4] += car.get_tc_lockup_ratio()
				if car.is_tc_locked():
					locked_ticks += 1
			if count == 1800:
				var km: float = (car.get_odometer_m() - distance) / 1000
				var litres := fuel - tank()
				check(km > 0 and litres > 0, "positive cruise distance and fuel")
				if not legacy and grade == 0:
					check(gear == 4 and locked_ticks == count and is_equal_approx(sums[4] / count, 1.0), "D4 lockup")
				print("cruise ", target, " ", grade, " km/L,km,L,gear,rpm,pedal,load,kW,lock ", km/litres, " ", km, " ", litres, " ", gear, " ", Array(sums).map(func(x): return x/count))
				if steer >= 0:
					car.set_external_input(0, 0, steer)
					var roll := 0.0
					for i in 120:
						await physics_frame
						roll = maxf(roll, absf(car.get_roll_angle_deg()))
					print("corner steer/exit/peak roll ", steer, " ", speed(), " ", roll)
				elif target == 60 and grade == 0:
					car.set_external_input(1, 0, 0)
					var lowest := gear
					for i in 90:
						await physics_frame
						lowest = mini(lowest, car.get_current_gear())
					print("kickdown ", gear, " -> ", lowest)
					check(lowest < gear, "kickdown")
				return
	check(false, "steady cruise %d/%f" % [target, grade])


func hill_consumption() -> void:
	# 同一の定開度・時間で勾配による速度・燃料変化を測る。定速とは扱わない。
	for grade in [0.0, 0.05]:
		await setup(grade)
		car.set_external_input(0.55, 0, 0)
		await frames(1800)
		var fuel := tank()
		var odo: float = car.get_odometer_m()
		var entry := speed()
		await frames(1800)
		print("hill run grade/entry/end/m/L ", grade, " ", entry, " ", speed(), " ", car.get_odometer_m()-odo, " ", fuel-tank())
		check(car.get_odometer_m() > odo and tank() < fuel, "climb fuel")


func fuel_tests() -> void:
	for gear in [Gear.P, Gear.N]:
		await setup(0, true, gear)
		for pedal in [0.0, 0.6]:
			car.set_external_input(pedal, 0, 0)
			await frames(300)
			var fuel := tank()
			await frames(600)
			var rate := (fuel - tank()) * 360
			check(absf(rate - 0.70) < 0.001 if pedal == 0 else rate > 0.70, "idle/rev fuel")
			check(is_zero_approx(car.get_powertrain_telemetry().total_wheel_torque_nm), "P/N disconnected")
			print("stationary ", gear, " ", pedal, " rpm/Lh ", car.get_engine_rpm(), " ", (fuel-tank())*360)
	for gear in [Gear.D, Gear.N]:
		await setup()
		if await accelerate(80):
			if gear == Gear.N:
				check(car.request_shift_position(Gear.N), "coast neutral")
			car.set_external_input(0, 0, 0)
			var fuel := tank()
			var cut := 0
			for i in 600:
				await physics_frame
				if car.get_fuel_system().is_fuel_cut_active():
					cut += 1
			print("coast ", gear, " speed/L/cut_s ", speed(), " ", fuel-tank(), " ", cut/60.0)
			check((cut == 600 and fuel == tank()) if gear == Gear.D else (cut == 0 and fuel > tank()), "coast cut")
	await setup()
	car.get_fuel_system().set_fuel_l(0.001)
	car.set_external_input(1, 0, 0)
	await frames(300)
	var torque: float = car.get_powertrain_telemetry().total_wheel_torque_nm
	print("depletion litres/running/torque ", tank(), " ", car.is_engine_running(), " ", torque)
	check(car.get_fuel_system().is_empty() and not car.is_engine_running() and is_zero_approx(torque), "empty cuts drive")

	var probe := FuelSystem.new()
	probe.configure(car.specs, FuelSystem.LoadModel.SHAFT_OUTPUT)
	for stopped in [true, false]:
		for torque_nm in [0.0, 0.4]:
			var rpm: float = car.specs.idle_rpm
			probe.step(1.0, PowertrainBase.IgnitionState.RUNNING, rpm, 0, 0, torque_nm, true, 0 if stopped else 5, stopped, 0)
			var expected: float = car.specs.idle_fuel_consumption_l_per_h + torque_nm * rpm * TAU / 60000 * 0.320
			if stopped and torque_nm == 0:
				expected += 0.28
			check(is_equal_approx(probe.get_current_consumption_l_per_h(), expected), "single creep load")


func horizontal(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)


func hold(grade: float, mask: int, engine: bool, pedal: float) -> void:
	await setup(grade, engine, Gear.P if mask & 1 else Gear.D)
	car.set_external_input(0, 1 if mask & 4 else 0, 0, bool(mask & 2))
	await frames(20)
	var origin: Vector3 = car.position
	var com: Vector3 = car.transform * car.center_of_mass
	var pitch: float = car.get_pitch_angle_deg()
	car.set_external_input(pedal, 1 if mask & 4 else 0, 0)
	var points := []
	var mid := Vector2.ZERO
	var peak_demand_ratio := 0.0
	var max_held_motion := 0.0
	var peak10 := 0.0
	var peak30 := 0.0
	var rear_slipped := false
	var previous_omega := PackedFloat64Array()
	for tick in range(1, 3601):
		await physics_frame
		if mask == 2 and engine and pedal > 0 and (tick <= 180 or tick % 60 == 0):
			# タイヤ側の等価総質量で、前輪推力＋斜面重力を後輪2本の摩擦容量と比較。
			var demand: float = -car.chassis_specs.total_curb_mass_kg * 9.8 * sin(atan(grade))
			var capacity := 0.0
			for i in 4:
				var t: Dictionary = car.get_tire_telemetry(i)
				if i < 2:
					demand += t.longitudinal_force_n
				else:
					capacity += t.max_friction_long_n
					if not t.is_static_holding and absf(t.longitudinal_force_n) >= 0.93 * t.max_friction_long_n and t.max_friction_long_n > 0:
						rear_slipped = true
			if capacity > 0:
				peak_demand_ratio = maxf(peak_demand_ratio, absf(demand) / capacity)
		if tick <= 1800:
			var displacement := horizontal(car.position - origin).length()
			peak30 = maxf(peak30, displacement)
			if tick <= 600:
				peak10 = maxf(peak10, displacement)
		if tick in [60, 600, 1800, 3600]:
			var h := horizontal(car.position - origin).length()
			points.append([h, horizontal(car.transform * car.center_of_mass - com).length(), car.get_pitch_angle_deg()-pitch])
			if tick == 1800:
				mid = horizontal(car.position)
		if tick == 3599:
			for i in [0, 2]:
				previous_omega.append(car.get_tire_telemetry(i).angular_velocity_rad_s)
		if tick > 1800:
			max_held_motion = maxf(max_held_motion, horizontal(car.position).distance_to(mid))
	var overloaded := rear_slipped and peak_demand_ratio > 1
	var expect_slide := mask == 2 and engine and pedal == 0.8
	check(overloaded == expect_slide, "rear traction capacity %s" % str([grade, mask, engine, pedal]))
	if expect_slide:
		check(points[-1][0] > 0.1 and absf(car.get_tire_telemetry(2).angular_velocity_rad_s) < 0.01, "locked rear wheel slides")
	else:
		check(peak10 <= 0.02 and peak30 <= 0.03 and max_held_motion <= 0.002, "hold %s" % str([grade, mask, engine, pedal, points]))
	var axles := []
	for i in [0, 2]:
		var t: Dictionary = car.get_tire_telemetry(i)
		var drive: float = car.get_powertrain_telemetry().wheel_torques_nm[i]
		var shear: float = t.longitudinal_force_n - t.rolling_resistance_n
		var alpha: float = (t.angular_velocity_rad_s - previous_omega[axles.size()]) * Engine.physics_ticks_per_second
		# Iα = 駆動 − 接地せん断力×半径 ＋ 拘束反力。複数の制動器に任意配分しない。
		var reaction: float = car.tire_specs.wheel_inertia_kg_m2 * alpha - drive + shear * car.chassis_specs.wheel_radius_m
		axles.append([drive, t.service_brake_torque_nm, t.parking_brake_torque_nm, t.park_lock_torque_nm,
			t.longitudinal_force_n, t.angular_velocity_rad_s, reaction])
	print("hold ", JSON.stringify([grade, mask, engine, pedal, points, axles, peak_demand_ratio, overloaded, max_held_motion, peak10, peak30]))


func impact() -> void:
	await setup()
	car.set_external_input(0, 0, 0, true)
	await frames(120)
	var pos: Vector3 = car.position
	car.apply_central_impulse(car.get_forward_direction() * 3500)
	await frames(5)
	var impact_speed: float = car.get_horizontal_speed_mps()
	await frames(900)
	print("PB impact speed/displacement/end speed ", impact_speed, " ", car.position.distance_to(pos), " ", speed())
	check(impact_speed > 1 and car.position.distance_to(pos) > 0.1 and absf(speed()) < 0.1, "PB impact and recapture")


func run() -> void:
	root.add_child(road)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1000, 2, 20000)
	shape.shape = box
	shape.position.y = -1
	road.add_child(shape)
	legacy = "--legacy-physics" in OS.get_cmdline_user_args()
	if "--hold" in OS.get_cmdline_user_args():
		await impact()
		for grade in [0.0, 0.05, -0.05]:
			for mask in range(1, 8):
				for engine in [false, true]:
					for pedal in ([0.0, 0.2, 0.8] if mask == 2 and engine else [0.0, 0.8]):
						await hold(grade, mask, engine, pedal)
	else:
		await performance()
		for steer in [0.0, 0.4]:
			await cruise(60, 0, steer)
		if legacy:
			await cruise(60)
		else:
			for target in [40, 60, 80, 100]:
				await cruise(target)
			await hill_consumption()
			await fuel_tests()
	print("E2 failures=", failures, " checks=", checks)
	quit(int(failures > 0))
