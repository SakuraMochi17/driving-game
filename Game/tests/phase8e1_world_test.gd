extends SceneTree
## 通常ワールドを起動し、両方式に同じ操作と決済・保存条件を適用する。

const WORLD := preload("res://scenes/world/main_test_world.tscn")
var passed := 0
var failed := 0


func _init() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
		print("[PASS] ", label)
	else:
		failed += 1
		printerr("[FAIL] ", label)


func frames(count: int) -> void:
	for i in count:
		await physics_frame


func press(action: StringName) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	root.push_input(event)
	event.pressed = false
	root.push_input(event)


func check_fuel_model(vehicle: PlayableVehicle, legacy: bool) -> void:
	# アイドル回転・アクセルゼロで軸出力を 1 kW とし、係数とクリープ加算を独立に検査する。
	var fuel := vehicle.get_fuel_system()
	var rpm := vehicle.specs.idle_rpm
	var torque_nm := 1000.0 / (rpm * TAU / 60.0)
	var idle_rate := vehicle.specs.idle_fuel_consumption_l_per_h
	fuel.step(1.0, PowertrainBase.IgnitionState.RUNNING, rpm, 0.0, 0.0, torque_nm, true, 0.0, true, 0.0)
	var expected_load := 0.235 + 0.28 if legacy else 0.320
	check(is_equal_approx(fuel.get_current_consumption_l_per_h(), idle_rate + expected_load), "Selected fuel coefficient and torque-converter load")
	fuel.step(1.0, PowertrainBase.IgnitionState.RUNNING, rpm, 0.0, 0.0, 0.0, true, 0.0, true, 0.0)
	check(is_equal_approx(fuel.get_current_consumption_l_per_h(), idle_rate + 0.28), "Creep load fallback at zero shaft torque")


func run() -> void:
	var legacy := "--legacy-physics" in OS.get_cmdline_user_args()
	var world := WORLD.instantiate() as WorldManager
	root.add_child(world)
	# 単独起動でもプレイヤーのセーブ先に書かない。
	var save_dir := "user://phase8e1_test_%d" % OS.get_process_id()
	world.get_save_manager().set_save_dir_override(save_dir)
	await frames(120)
	var vehicle := world.vehicle
	check(vehicle != null and vehicle.body == world.get_node("PlayerVehicle"), "World binds the player body")
	if vehicle == null:
		quit(1)
		return
	check((vehicle.body is LegacyVehicleControllerV007) if legacy else (vehicle.body is VehicleController), "Selected controller")
	check(vehicle.get_grounded_wheel_count() == 4 and vehicle.is_stationary(), "Four grounded wheels at rest")
	if not legacy:
		var car := vehicle.body as VehicleController
		check(is_equal_approx(car.mass, 940.0) and car.center_of_mass.is_equal_approx(Vector3(0, 0.52, 0.24)), "Integrated sprung mass and COM")
		var wheels := car.get_wheels()
		var specs := car.chassis_specs
		var valid := wheels.size() == 4
		for wheel in wheels:
			var stiffness := specs.spring_stiffness_front_n_per_m if wheel.is_front else specs.spring_stiffness_rear_n_per_m
			valid = valid and is_equal_approx(wheel.spring_stiffness_n_per_m, stiffness)
		check(valid, "Four raycast suspensions use specified SI spring rates")

	check_fuel_model(vehicle, legacy)
	var camera := world.follow_camera
	press("camera_toggle")
	check(camera.get_active_camera() == vehicle.get_driver_camera() and camera.get_active_camera().current, "Driver camera follows selected car")
	press("headlight_toggle")
	await frames(10)
	check(vehicle.is_headlights_on() and world.hud.get_displayed_headlights_text() == tr("HUD_HEADLIGHTS_ON"), "Headlight input reaches vehicle and HUD")

	var station := world.get_fuel_station()
	check(not station.is_vehicle_in_zone(vehicle), "Station rejects spawn position")
	var lane := station.get_refuel_lane_world_position()
	vehicle.apply_save_state({"position": {"x": lane.x, "y": lane.y, "z": lane.z}, "headlights_on": true, "handbrake_active": true})
	await frames(90)
	vehicle.get_fuel_system().set_fuel_l(20.0)
	var economy := world.get_economy_system()
	var balance := economy.get_balance_yen()
	check(station.is_vehicle_in_zone(vehicle) and world.hud.is_station_prompt_visible(), "Station and HUD detect the car in the lane")
	check(station.start_refuel_amount(vehicle, 1.0) and vehicle.is_refueling_locked(), "Refuel session locks the selected car")
	await frames(90)
	check(not station.is_refueling() and not vehicle.is_refueling_locked() and is_equal_approx(vehicle.get_fuel_system().get_fuel_l(), 21.0) and economy.get_balance_yen() == balance - 175, "One litre delivered and charged once")
	check(world.perform_manual_save().get("ok", false), "World saves parked car")

	vehicle.set_external_input(0.0, 1.0, 0.0, false)
	await frames(3)
	press("engine_toggle")
	await frames(60)
	check(vehicle.is_engine_running(), "Brake and ignition input start engine")
	for i in 3:
		press("shift_towards_d")
		await frames(3)
	vehicle.set_external_input(0.7, 0.0, 0.0)
	await frames(120)
	check(vehicle.get_shift_position_name() == "D" and vehicle.get_display_speed_kmh() > 5 and vehicle.get_trip_km() > 0.0, "D input drives car and accumulates distance")
	check(not world.perform_manual_save().get("ok", true), "Moving car cannot overwrite parked save")

	world.queue_free()
	await process_frame
	await process_frame
	# 同じセーブを反対側の物理方式で、WorldManager のロード処理で復元する。
	var other := WORLD.instantiate() as WorldManager
	other.use_legacy_physics = not legacy
	root.add_child(other)
	other.get_save_manager().set_save_dir_override(save_dir)
	check(other.perform_load_game().get("ok", false), "Other controller loads the saved world")
	await frames(90)
	var restored := other.vehicle
	check(
		restored.is_stationary() and restored.get_shift_position_name() == "P"
		and not restored.is_engine_running() and restored.is_headlights_on()
		and restored.body.global_position.distance_to(lane) < 1.0
		and is_equal_approx(restored.get_fuel_system().get_fuel_l(), 21.0)
		and other.get_economy_system().get_balance_yen() == balance - 175,
		"Position, fuel, balance and lights survive physics switch"
	)
	other.queue_free()
	await process_frame
	print("Phase 8-E1 PASS=%d FAIL=%d" % [passed, failed])
	quit(1 if failed else 0)
