extends SceneTree
## Phase 9-E 事故判定・人体損傷・車両損傷・交通 AI・歩行者・駐車車両の自動検証。
## 統合物理（既定）と --legacy-physics の両方で実行する。--script 実行なので交通量の既定は 0 で、
## 必要な車両・歩行者・駐車車両は各節で明示的に生成する（決定的に動かすため）。

const WORLD_SCENE := preload("res://scenes/world/main_test_world.tscn")

var passed: int = 0
var failed: int = 0
var legacy: bool = false
var world: WorldManager
var vehicle: PlayableVehicle
var player: PlayerController
var dt: DamageTrafficCoordinator
var acc: AccidentManager


func _init() -> void:
	run.call_deferred()


func check(ok: bool, label: String, detail: String = "") -> void:
	if ok:
		passed += 1
		print("[PASS] %s%s" % [label, (" (%s)" % detail) if detail != "" else ""])
	else:
		failed += 1
		printerr("[FAIL] %s%s" % [label, (" (%s)" % detail) if detail != "" else ""])


func frames(count: int) -> void:
	for _i in range(count):
		await physics_frame


# ------------------------------------------------------------------ 補助

func yaw_for(dir: Vector3) -> float:
	return atan2(dir.x, dir.z)


func teleport_car(pos: Vector3, dir: Vector3, speed: float = 0.0) -> void:
	var body: RigidBody3D = vehicle.body
	var basis := Basis(Vector3.UP, yaw_for(dir))
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.global_transform = Transform3D(basis, pos)
	PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, body.global_transform)
	# 旧物理の前方向が逆なら 180° 回す
	if vehicle.get_forward_direction().dot(dir.normalized()) < 0.0:
		body.global_transform = Transform3D(Basis(Vector3.UP, yaw_for(dir) + PI), pos)
		PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, body.global_transform)
	var v: Vector3 = dir.normalized() * speed
	body.linear_velocity = v
	PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, v)
	PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)


func car_shift(pos: TransmissionBase.ShiftPosition) -> void:
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(3)
	vehicle.body.call("request_shift_position", pos)
	await frames(5)


func car_engine_on() -> void:
	await car_shift(TransmissionBase.ShiftPosition.P)
	if not vehicle.is_engine_running():
		vehicle.body.call("start_engine")
		await frames(60)


## 惰性で走らせる準備（R や駐車後は P・PB なので N・PB 解除にする）
func coast_ready() -> void:
	vehicle.set_parking_brake_engaged(false)
	await car_shift(TransmissionBase.ShiftPosition.N)
	vehicle.set_external_input(0.0, 0.0, 0.0)


## 自車を停車・P・PB にして安定させる
func park_car() -> void:
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(30)
	await car_shift(TransmissionBase.ShiftPosition.P)
	vehicle.set_parking_brake_engaged(true)
	vehicle.set_external_input(0.0, 0.0, 0.0)
	await frames(20)


func lane_by_name(lane_name: String) -> int:
	for lane in dt.lanes.lanes:
		if String(lane["name"]) == lane_name:
			return int(lane["id"])
	return -1


func longest_lane(skip_connector: bool = true) -> int:
	var best: int = -1
	var best_len: float = 0.0
	for lane in dt.lanes.lanes:
		if skip_connector and bool(lane["is_connector"]):
			continue
		if float(lane["length"]) > best_len:
			best_len = float(lane["length"])
			best = int(lane["id"])
	return best


## 指定車線と逆向き・平行な車線（対向車線）
func opposite_lane(lid: int) -> int:
	var lane: Dictionary = dt.lanes.get_lane(lid)
	var mid: Vector3 = dt.lanes.position_at(lid, float(lane["length"]) * 0.5)
	var t: Vector3 = dt.lanes.tangent_at(lid, float(lane["length"]) * 0.5)
	var best: int = -1
	var best_d: float = INF
	for other in dt.lanes.lanes:
		var oid: int = int(other["id"])
		if oid == lid or bool(other["is_connector"]):
			continue
		var s_o: float = dt.lanes.project(oid, mid)
		var p_o: Vector3 = dt.lanes.position_at(oid, s_o)
		var t_o: Vector3 = dt.lanes.tangent_at(oid, s_o)
		var d: float = Vector2(p_o.x - mid.x, p_o.z - mid.z).length()
		if t_o.dot(t) < -0.95 and d < 6.0 and d < best_d:
			best_d = d
			best = oid
	return best


## 生成した数だけ目標台数を上げる（目標 0 のままだと台数管理がすぐに削除する）。自動生成は起きない。
func spawn_ai(lid: int, s: float) -> AIVehicle:
	var car: AIVehicle = dt.traffic.spawn_at(lid, s)
	dt.settings.moving_vehicles = dt.traffic.get_vehicle_count()
	return car


func spawn_ped(pos: Vector3, toward: int) -> PedestrianNPC:
	var npc: PedestrianNPC = dt.pedestrians.spawn_at(pos, toward)
	dt.settings.pedestrians = dt.pedestrians.get_count()
	return npc


func events_since(n0: int) -> Array[Dictionary]:
	var log: Array[Dictionary] = acc.get_event_log()
	var total: int = acc.get_total_event_count()
	var new_count: int = total - n0
	if new_count <= 0:
		return []
	return log.slice(maxi(log.size() - new_count, 0))


func clear_traffic() -> void:
	dt.settings.moving_vehicles = 0
	dt.settings.pedestrians = 0
	dt.traffic.clear_all()
	dt.pedestrians.clear_all()
	dt.parked.clear()
	await frames(3)


func clear_peds() -> void:
	dt.settings.pedestrians = 0
	dt.pedestrians.clear_all()


func reset_health_and_damage() -> void:
	dt.debug_heal_player()
	dt.debug_repair_owned()
	await frames(2)


# ------------------------------------------------------------------ 本体

func run() -> void:
	legacy = "--legacy-physics" in OS.get_cmdline_user_args()
	print("=== Phase 9-E Damage / Traffic Verification (%s) ===" % ("Legacy" if legacy else "Integrated"))
	world = WORLD_SCENE.instantiate() as WorldManager
	root.add_child(world)
	var save_dir: String = "user://phase9e_test_%d" % OS.get_process_id()
	world.get_save_manager().set_save_dir_override(save_dir)
	await frames(90)
	vehicle = world.vehicle
	player = world.get_player()
	dt = world.get_damage_traffic()
	acc = dt.accidents if dt != null else null
	check(vehicle != null and player != null and dt != null and acc != null, "WorldManager provides vehicle, player and DamageTrafficCoordinator")
	if dt == null:
		_finish()
		return

	await test_settings_and_defaults()
	await test_normal_driving_no_false_positive()
	await test_static_collision_single_event_and_r()
	await test_vehicle_vehicle_both_damaged()
	await test_tire_and_lamp_damage()
	await test_human_injury_restrictions()
	await test_parked_vehicles_and_boarding()
	await test_pedestrian_motion()
	await test_pedestrian_crossing_and_hits()
	await test_intersection_controller()
	await test_overtake_safety()
	await test_resting_contact_aggregation()
	await test_traffic_run_no_permanent_stop()
	_finish()


func _finish() -> void:
	print("Phase 9-E damage/traffic (%s): PASS=%d FAIL=%d" % ["legacy" if legacy else "integrated", passed, failed])
	quit(1 if failed > 0 else 0)


# ------------------------------------------------------------------ 0. 設定

func test_settings_and_defaults() -> void:
	var data := load(DamageTrafficCoordinator.TRAFFIC_DATA_PATH) as TrafficNetworkData
	check(data != null and data.default_moving_vehicles == 8 and data.default_pedestrians == 12 and data.default_parked_vehicles == 6,
		"Normal play defaults: 8 vehicles / 12 pedestrians / 6 parked (TrafficNetworkData)",
		"%d/%d/%d" % [data.default_moving_vehicles, data.default_pedestrians, data.default_parked_vehicles] if data != null else "null")
	var s: TrafficSettings = TrafficSettings.from_environment(data)
	check(s.moving_vehicles == 0 and s.pedestrians == 0 and s.parked_vehicles == 0, "--script (headless test) run defaults to traffic 0 for determinism")
	check(dt.traffic.get_vehicle_count() == 0 and dt.pedestrians.get_count() == 0 and dt.parked.vehicles.is_empty(), "No AI vehicles / pedestrians / parked vehicles exist in a traffic-0 test world")
	check(acc.get_total_event_count() == 0, "No accident events at startup", "events=%d" % acc.get_total_event_count())
	check(dt.lanes.lanes.size() > 0 and dt.lanes.junctions.size() > 0, "Lane network is generated from road segments", str(dt.lanes.get_stats()))


# ------------------------------------------------------------------ 1. 通常走行の誤検知

func test_normal_driving_no_false_positive() -> void:
	await car_engine_on()
	vehicle.set_parking_brake_engaged(false)
	var n0: int = acc.get_total_event_count()
	var minor0: int = acc.get_rejected_minor_count()
	# 直線の加速・制動・操舵
	teleport_car(Vector3(2.5, 0.3, -60.0), Vector3(0, 0, 1))
	await frames(20)
	await car_shift(TransmissionBase.ShiftPosition.D)
	vehicle.set_external_input(0.7, 0.0, 0.0)
	await frames(300)
	var v_top: float = vehicle.get_horizontal_speed_mps()
	vehicle.set_external_input(0.3, 0.0, 0.25)
	await frames(60)
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(180)
	check(v_top > 8.0, "Normal driving test reaches speed", "v=%.1f m/s" % v_top)
	check(acc.get_total_event_count() == n0, "Normal acceleration / steering / hard braking create no accident event", "events=%d" % (acc.get_total_event_count() - n0))
	# 旧坂道下端の張り出しがあった東行き車線（x=-74〜-62, z≈77.5）を東西方向に通過
	teleport_car(Vector3(-100.0, 0.35, 77.5), Vector3(1, 0, 0), 10.0)
	vehicle.set_external_input(0.35, 0.0, 0.0)
	await frames(330)
	var pos: Vector3 = vehicle.body.global_position
	var ramp_contacts: int = 0
	for e in acc.get_minor_contact_summary(64):
		if String(e["b"]).begins_with("Ramp") or String(e["a"]).begins_with("Ramp"):
			ramp_contacts += 1
	check(pos.x > -55.0 and vehicle.get_horizontal_speed_mps() > 6.0, "Player car drives east through the former ramp-edge overhang without being blocked", "x=%.1f v=%.1f" % [pos.x, vehicle.get_horizontal_speed_mps()])
	check(acc.get_total_event_count() == n0 and ramp_contacts == 0, "No accident / no side contact with RampDown on the east-bound lane", "events=%d ramp_contacts=%d" % [acc.get_total_event_count() - n0, ramp_contacts])
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(120)
	# 坂道（RampDown）を下って東西幹線へ合流
	teleport_car(Vector3(-68.0, 4.85, 30.0), Vector3(0, 0, 1), 5.0)
	vehicle.set_external_input(0.15, 0.0, 0.0)
	await frames(480)
	var p2: Vector3 = vehicle.body.global_position
	check(p2.z > 74.0 and p2.y < 1.0, "Player car descends RampDown and the approach onto the trunk road", "pos=(%.1f,%.2f,%.1f)" % [p2.x, p2.y, p2.z])
	check(acc.get_total_event_count() == n0, "Ramp descent and grade change create no accident (landing/collision)", "events=%d minor=%d" % [acc.get_total_event_count() - n0, acc.get_rejected_minor_count() - minor0])
	check(not dt.owned_damage.state.has_any_damage(), "Owned vehicle undamaged after normal driving")
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(120)


# ------------------------------------------------------------------ 2. 固定物衝突・二重計上・R

func test_static_collision_single_event_and_r() -> void:
	await reset_health_and_damage()
	var block: Node3D = world.find_child("TestBarrierBlock1", true, false) as Node3D
	check(block != null, "Test barrier block exists")
	if block == null:
		return
	await coast_ready()
	var n0: int = acc.get_total_event_count()
	teleport_car(block.global_position + Vector3(0.0, -0.15, -14.0), Vector3(0, 0, 1), 11.0)
	vehicle.set_external_input(0.0, 0.0, 0.0)
	await frames(150)
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(60)
	var evs: Array[Dictionary] = events_since(n0)
	var static_hits: int = 0
	var ev0: Dictionary = {}
	for e in evs:
		if String(e.get("kind", "")) == "vehicle_collision" and String(e.get("collider_category", "")) == "static":
			static_hits += 1
			ev0 = e
	check(static_hits == 1, "Hitting a concrete block at ~40 km/h creates exactly one collision event (no double count)", "events=%s" % str(evs.map(func(x): return [x.get("kind"), x.get("severity_label"), x.get("collider_category")])))
	var st: VehicleDamageState = dt.owned_damage.state
	check(st.has_any_damage() and st.body_health < 100.0, "Static collision damages the owned vehicle", "body=%.1f engine=%.1f" % [st.body_health, st.engine_health])
	check(st.get_part_health("engine") < 100.0 or st.get_part_health("headlight_l") < 100.0 or st.get_part_health("headlight_r") < 100.0, "Front impact damages front parts (engine / headlights)")
	var hp_after_crash: int = dt.health.get_hp()
	check(hp_after_crash < 100, "Mounted driver is injured by the impact", "hp=%d" % hp_after_crash)
	# R（道路復帰）では損傷・HP は回復せず、事故にもならない
	var before: Dictionary = st.get_summary()
	var n1: int = acc.get_total_event_count()
	world.reset_player_vehicle()
	await frames(90)
	check(st.get_summary() == before, "R (road recovery) does not repair vehicle damage")
	check(dt.health.get_hp() == hp_after_crash, "R does not heal the player", "hp=%d" % dt.health.get_hp())
	check(acc.get_total_event_count() == n1, "R teleport is not detected as an accident")
	# ロード相当（on_game_loaded）でも変わらない
	dt.on_game_loaded()
	await frames(30)
	check(st.get_summary() == before and dt.health.get_hp() == hp_after_crash, "Load hook keeps damage and HP (no free recovery)")
	await reset_health_and_damage()


# ------------------------------------------------------------------ 3. 車両同士: 双方損傷

func test_vehicle_vehicle_both_damaged() -> void:
	dt.settings.ai_enabled = false
	var lid: int = longest_lane()
	var lane: Dictionary = dt.lanes.get_lane(lid)
	var s_ai: float = float(lane["length"]) * 0.5
	var ai: AIVehicle = spawn_ai(lid, s_ai)
	await frames(60)
	var ai_pos: Vector3 = ai.global_position
	var t: Vector3 = dt.lanes.tangent_at(lid, s_ai)
	await coast_ready()
	var n0: int = acc.get_total_event_count()
	teleport_car(ai_pos - t * 13.0 + Vector3.UP * 0.35, t, 9.0)
	vehicle.set_external_input(0.0, 0.0, 0.0)
	await frames(120)
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(60)
	var evs: Array[Dictionary] = events_since(n0)
	var pair_events: int = 0
	for e in evs:
		var ids: Array = e.get("involved", [])
		if String(e.get("kind", "")) == "vehicle_collision" and ids.has(ai.vehicle_id) and ids.has(vehicle.get_owned_vehicle_id()):
			pair_events += 1
	check(pair_events == 1, "Rear-end into an AI car creates exactly one event with both vehicles", "events=%s" % str(evs.map(func(x): return [x.get("kind"), x.get("involved")])))
	check(dt.owned_damage.state.has_any_damage(), "Rear-end damages the player's vehicle")
	check(ai.damage.state.has_any_damage(), "Rear-end damages the AI vehicle (both sides)", str(ai.damage.state.get_summary()))
	var drv: AIDriver = dt.traffic.get_driver(ai.vehicle_id)
	check(drv != null and (drv.state == AIDriver.State.ACCIDENT_STOP or drv.is_crashed()), "AI driver stops after being involved in an accident", drv.get_state_name() if drv != null else "null")
	# 共有 Resource へ伝播しない（別の AI 車両は無傷）
	var ai2: AIVehicle = spawn_ai(lid, 10.0)
	await frames(5)
	check(ai2.get_damage_modifiers().is_identity() and not ai2.damage.state.has_any_damage(), "Damage is per-vehicle (another AI car is unaffected)")
	await park_car()
	await clear_traffic()
	dt.settings.ai_enabled = true
	await reset_health_and_damage()


# ------------------------------------------------------------------ 4. パンク・灯火

func test_tire_and_lamp_damage() -> void:
	await reset_health_and_damage()
	teleport_car(Vector3(2.5, 0.35, -60.0), Vector3(0, 0, 1))
	await frames(60)
	dt.debug_puncture_owned(2)
	await frames(5)
	var st: VehicleDamageState = dt.owned_damage.state
	var mods: VehicleDamageModifiers = st.compute_modifiers()
	check(st.get_punctured_tires() == [2] and mods.tire_punctured == [false, false, true, false], "Puncture is per wheel (RL only)", str(mods.tire_punctured))
	check(is_equal_approx(mods.tire_mu_scale[2], VehicleDamageState.PUNCTURE_MU_SCALE) and mods.tire_mu_scale[0] == 1.0 and mods.tire_mu_scale[1] == 1.0 and mods.tire_mu_scale[3] == 1.0, "Puncture lowers grip of that wheel only", str(mods.tire_mu_scale))
	if not legacy:
		var ph: IntegratedVehiclePhysics = vehicle.body.call("get_physics")
		var mu: Array = []
		for tm in ph._tire_models:
			mu.append(snappedf(tm.mu_scale, 0.01))
		check(mu == [1.0, 1.0, 0.32, 1.0], "Integrated physics: tire model mu_scale applied to RL only", str(mu))
	else:
		var wheels: Array = [vehicle.body.get("_wheel_fl"), vehicle.body.get("_wheel_fr"), vehicle.body.get("_wheel_rl"), vehicle.body.get("_wheel_rr")]
		var bases: Array = vehicle.body.get("_legacy_wheel_bases")
		var ratios: Array = []
		for i in range(4):
			ratios.append(snappedf((wheels[i] as VehicleWheel3D).wheel_friction_slip / float((bases[i] as Dictionary)["friction"]), 0.01))
		check(ratios == [1.0, 1.0, 0.32, 1.0], "Legacy physics: VehicleWheel3D friction scaled for RL only", str(ratios))
	dt.debug_puncture_owned(0)
	await frames(3)
	check(st.get_punctured_tires() == [0, 2], "A second puncture is tracked independently", str(st.get_punctured_tires()))
	# 灯火の部分故障
	dt.debug_break_owned_lamp("headlight_l")
	dt.debug_break_owned_lamp("brake_r")
	await frames(3)
	if not vehicle.is_headlights_on():
		vehicle.body.call("toggle_headlights")
		await frames(5)
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(5)
	var ls: Dictionary = vehicle.get_light_state()
	var actual: Dictionary = ls.get("lamps_actual", {})
	check(vehicle.is_headlights_on() and not bool(actual.get("headlight_l", true)) and bool(actual.get("headlight_r", false)), "Broken left headlight stays dark while the right one lights", str(actual))
	check(bool(actual.get("brake_l", false)) and not bool(actual.get("brake_r", true)), "Broken right brake lamp stays dark while the left one lights on braking")
	# R ではパンク・灯火は直らない
	world.reset_player_vehicle()
	await frames(60)
	check(st.get_punctured_tires() == [0, 2] and st.is_lamp_broken("headlight_l") and st.is_lamp_broken("brake_r"), "R does not fix punctures or broken lamps")
	# 一般車両の灯火も個別に壊れる
	var lid: int = longest_lane()
	dt.settings.ai_enabled = false
	var ai: AIVehicle = spawn_ai(lid, 20.0)
	await frames(3)
	ai.damage.debug_break_lamp("brake_l")
	await frames(5)
	var al: Dictionary = ai.lights.get_light_state().get("lamps_actual", {})
	check(not bool(al.get("brake_l", true)) and bool(al.get("brake_r", false)), "AI vehicle lamp failure is per lamp (held AI: left brake lamp dark, right lit)", str(al))
	if vehicle.is_headlights_on():
		vehicle.body.call("toggle_headlights")
	await clear_traffic()
	dt.settings.ai_enabled = true
	await reset_health_and_damage()


# ------------------------------------------------------------------ 5. 人体損傷と操作制限

func test_human_injury_restrictions() -> void:
	await reset_health_and_damage()
	var hs: PlayerHealthSystem = dt.health
	teleport_car(Vector3(2.5, 0.35, -40.0), Vector3(0, 0, 1))
	await frames(30)
	await car_engine_on()
	vehicle.set_parking_brake_engaged(false)
	await car_shift(TransmissionBase.ShiftPosition.D)
	vehicle.set_external_input(0.6, 0.0, 0.0)
	await frames(150)
	hs.debug_set_hp(20)
	await frames(5)
	check(hs.get_stage() == HumanHealth.InjuryStage.SEVERE and hs.get_driving_restriction() == DriverRestriction.SAFE_STOP, "Severe injury while driving -> SAFE_STOP (steer/brake kept, throttle cut)", DriverRestriction.level_name(hs.get_driving_restriction()))
	var inp := VehicleInputState.new()
	inp.throttle = 1.0
	inp.steer = 0.5
	DriverRestriction.apply_to_input(inp, DriverRestriction.SAFE_STOP, 40.0)
	check(inp.throttle == 0.0 and inp.steer == 0.5, "SAFE_STOP cuts throttle above 10 km/h but keeps steering")
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(120)
	await car_shift(TransmissionBase.ShiftPosition.P)
	vehicle.set_parking_brake_engaged(true)
	await frames(10)
	check(hs.get_driving_restriction() == DriverRestriction.LOCKED, "Stopped with P after severe injury -> LOCKED", DriverRestriction.level_name(hs.get_driving_restriction()))
	vehicle.body.call("request_shift_position", TransmissionBase.ShiftPosition.D)
	await frames(5)
	check(vehicle.get_shift_position_name() == "P", "LOCKED: cannot shift out of P")
	check(not hs.can_start_driving(), "Severe injury blocks starting to drive")
	# 降車してから乗車を試みる
	var ex: Dictionary = world.try_exit_vehicle()
	await frames(20)
	check(bool(ex.get("ok", false)) and world.is_on_foot(), "Injured driver can still get out of a parked car", str(ex.get("reason_key", "")))
	var bd: Dictionary = world.try_board_vehicle()
	check(not bool(bd.get("ok", false)) and String(bd.get("reason_key", "")) == "FEEDBACK_BOARD_BLOCKED_INJURED", "Severe injury: boarding is refused", str(bd))
	# HP 0（行動不能）
	hs.debug_set_hp(0)
	await frames(5)
	check(hs.is_incapacitated() and hs.get_driving_restriction() == DriverRestriction.INCAPACITATED, "HP 0 -> incapacitated")
	var inp2 := VehicleInputState.new()
	inp2.throttle = 1.0
	inp2.steer = 1.0
	DriverRestriction.apply_to_input(inp2, DriverRestriction.INCAPACITATED, 0.0)
	check(inp2.throttle == 0.0 and inp2.steer == 0.0 and inp2.foot_brake == 1.0, "Incapacitated: no throttle / steer, full brake")
	var p0: Vector3 = player.global_position
	if InputMap.has_action("walk_forward"):
		Input.action_press("walk_forward")
	await frames(40)
	if InputMap.has_action("walk_forward"):
		Input.action_release("walk_forward")
	check(player.global_position.distance_to(p0) < 0.3, "Incapacitated player cannot walk", "moved=%.2f" % player.global_position.distance_to(p0))
	check(not dt.get_phase9f_snapshot().get("incapacitation", {}).is_empty(), "Phase 9-F snapshot carries the incapacitation info")
	# R・ロードでは回復しない
	world.reset_player_vehicle()
	dt.on_game_loaded()
	await frames(20)
	check(hs.get_hp() == 0, "R / load do not heal HP", "hp=%d" % hs.get_hp())
	dt.debug_heal_player()
	await frames(5)
	var bd2: Dictionary = world.try_board_vehicle()
	await frames(20)
	check(bool(bd2.get("ok", false)) and not world.is_on_foot(), "After (debug) recovery boarding works again", str(bd2.get("reason_key", "")))
	await park_car()


# ------------------------------------------------------------------ 6. 駐車車両・不正乗車防止

func test_parked_vehicles_and_boarding() -> void:
	var excl: Array[RID] = [vehicle.body.get_rid()]
	var profile := load(DamageTrafficCoordinator.LIGHT_PROFILE_PATH) as VehicleLightProfile
	dt.parked.spawn(6, profile, acc, excl)
	await frames(10)
	var cars: Array = dt.parked.vehicles
	check(cars.size() >= 3, "Parked vehicles spawn into facility slots", "count=%d slots=%d rejected=%d" % [cars.size(), dt.parked.get_slot_count(), dt.parked.rejected_slots.size()])
	var station: FuelStation = world.get_fuel_station()
	var ok_place: bool = true
	var detail: String = ""
	var home_park: Vector3 = (world.get_home_service().get_vehicle_park()["transform"] as Transform3D).origin
	for c in cars:
		var car: AIVehicle = c
		var p: Vector3 = car.global_position
		if not dt.lanes.find_nearest_lane(p, Vector3.ZERO, 3.0, true).is_empty():
			ok_place = false
			detail += " %s on lane" % car.vehicle_id
		if station != null and p.distance_to(station.global_position) < ParkedVehicleManager.FUEL_STATION_CLEARANCE_M:
			ok_place = false
			detail += " %s at fuel station" % car.vehicle_id
		if p.distance_to(home_park) < ParkedVehicleManager.RESERVED_CLEARANCE_M:
			ok_place = false
			detail += " %s on HOME parking" % car.vehicle_id
	check(ok_place, "Parked vehicles avoid lanes, the fuel station and the player's HOME parking", detail)
	var before: Array = cars.map(func(c): return (c as AIVehicle).global_position)
	var minor0: int = acc.get_rejected_minor_count()
	var n0: int = acc.get_total_event_count()
	await frames(240)
	var max_move: float = 0.0
	for i in range(cars.size()):
		max_move = maxf(max_move, (cars[i] as AIVehicle).global_position.distance_to(before[i]))
	check(max_move < 0.05, "Parked vehicles stay put (no creep / float)", "max_move=%.3f m" % max_move)
	check(acc.get_total_event_count() == n0 and acc.get_rejected_minor_count() - minor0 <= cars.size(), "Parked vehicles create no accidents and no growing contact reports", "minor+=%d" % (acc.get_rejected_minor_count() - minor0))
	# 不正乗車防止: 駐車車両の横で乗車操作しても自車以外には乗れない
	var target: AIVehicle = cars[0]
	await park_car()
	var ex: Dictionary = world.try_exit_vehicle()
	await frames(20)
	check(bool(ex.get("ok", false)), "Player exits the owned car for the boarding test", str(ex.get("reason_key", "")))
	var side: Vector3 = target.global_transform.basis.x.normalized()
	player.velocity = Vector3.ZERO
	player.global_position = target.global_position + side * 1.6 + Vector3.UP * 0.05
	await frames(10)
	var far_from_own: bool = player.global_position.distance_to(vehicle.body.global_position) > 8.0
	var bd: Dictionary = world.try_board_vehicle()
	await frames(10)
	check(far_from_own and not bool(bd.get("ok", false)) and world.is_on_foot(), "Cannot board a parked (non-owned) vehicle", "reason=%s far=%s" % [bd.get("reason_key", ""), far_from_own])
	var has_interactable: bool = false
	for n in target.find_children("*", "", true, false):
		if n is InteractableTarget:
			has_interactable = true
	check(not has_interactable, "Parked / AI vehicles expose no interactable (no entry prompt)")
	# 徒歩のプレイヤーが止まっている車へ走って当たっても事故（はねられた）にしない
	var n_run: int = acc.get_total_event_count()
	var hp_run: int = dt.health.get_hp()
	player.velocity = Vector3.ZERO
	player.global_position = target.global_position + side * 6.0 + Vector3.UP * 0.05
	player.set_look_angles(atan2(side.x, side.z), 0.0, true)
	await frames(10)
	Input.action_press("walk_forward")
	Input.action_press("walk_sprint")
	await frames(150)
	Input.action_release("walk_sprint")
	Input.action_release("walk_forward")
	await frames(10)
	var reached: float = Vector2(player.global_position.x - target.global_position.x, player.global_position.z - target.global_position.z).length()
	check(reached < 2.2 and acc.get_total_event_count() == n_run and dt.health.get_hp() == hp_run, "Running on foot into a parked car is not a pedestrian accident", "dist=%.2f events=%d hp=%d" % [reached, acc.get_total_event_count() - n_run, dt.health.get_hp()])
	# 自車へ戻る
	player.global_position = vehicle.body.global_position + vehicle.body.global_transform.basis.x * 1.8 + Vector3.UP * 0.05
	await frames(10)
	var back: Dictionary = world.try_board_vehicle()
	await frames(20)
	check(bool(back.get("ok", false)), "Owned vehicle can still be boarded", str(back.get("reason_key", "")))
	dt.parked.clear()
	await frames(3)


# ------------------------------------------------------------------ 7. 歩行者の移動（判断の間引きと移動の分離）

func _sidewalk_edge(min_len: float) -> int:
	var best: int = -1
	var best_len: float = 0.0
	for i in range(dt.ped_net.edges.size()):
		var e: Dictionary = dt.ped_net.edges[i]
		if int(e["flag"]) == PedestrianNetwork.FLAG_SIDEWALK and float(e["length"]) > maxf(min_len, best_len):
			best_len = float(e["length"])
			best = i
	return best


## 歩行者を辺 a→b 上に置き、b へ向かわせる。
func _spawn_ped_on_edge(ei: int, t: float, toward_b: bool) -> PedestrianNPC:
	var e: Dictionary = dt.ped_net.edges[ei]
	var a: Vector3 = dt.ped_net.nodes[int(e["a"])]
	var b: Vector3 = dt.ped_net.nodes[int(e["b"])]
	var npc: PedestrianNPC = spawn_ped(a.lerp(b, t), int(e["b"]) if toward_b else int(e["a"]))
	npc.current_node = int(e["a"]) if toward_b else int(e["b"])
	npc.path = [int(e["b"]) if toward_b else int(e["a"])]
	npc.state = PedestrianNPC.State.WALK
	return npc


func _measure_walk(npc: PedestrianNPC, n_frames: int) -> Dictionary:
	var prev: Vector3 = npc.global_position
	var start: Vector3 = prev
	var zero_frames: int = 0
	var max_step: float = 0.0
	var walked_frames: int = 0
	for _i in range(n_frames):
		await physics_frame
		var p: Vector3 = npc.global_position
		var step: float = Vector2(p.x - prev.x, p.z - prev.z).length()
		if npc.state == PedestrianNPC.State.WALK:
			walked_frames += 1
			if step < 0.002:
				zero_frames += 1
			max_step = maxf(max_step, step)
		prev = p
	var dist: float = Vector2(prev.x - start.x, prev.z - start.z).length()
	return {"speed": dist / (float(n_frames) / 60.0), "zero_frames": zero_frames, "max_step": max_step, "walked": walked_frames}


func test_pedestrian_motion() -> void:
	await clear_traffic()
	var ei: int = _sidewalk_edge(30.0)
	check(ei >= 0, "Pedestrian network has a long sidewalk edge")
	if ei < 0:
		return
	var e: Dictionary = dt.ped_net.edges[ei]
	var mid: Vector3 = (dt.ped_net.nodes[int(e["a"])] + dt.ped_net.nodes[int(e["b"])]) * 0.5
	# 近距離（毎フレーム判断）
	teleport_car(Vector3(mid.x + 12.0, 0.35, mid.z), Vector3(0, 0, 1))
	await frames(30)
	var near: PedestrianNPC = _spawn_ped_on_edge(ei, 0.15, true)
	await frames(10)
	var mn: Dictionary = await _measure_walk(near, 240)
	var expect_n: float = PedestrianNPC.WALK_SPEED_MPS * near.speed_factor
	check(absf(float(mn["speed"]) - expect_n) < expect_n * 0.12, "Near pedestrian walks at its walking speed", "v=%.2f expected=%.2f" % [mn["speed"], expect_n])
	check(int(mn["zero_frames"]) == 0, "Near pedestrian moves every physics frame (no stutter)", "zero=%d/%d max_step=%.3f" % [mn["zero_frames"], mn["walked"], mn["max_step"]])
	clear_peds()
	await frames(3)
	# 遠距離（判断は 4 フレームに 1 回、移動は毎フレーム）
	teleport_car(Vector3(mid.x + 160.0, 0.35, mid.z + 60.0), Vector3(0, 0, 1))
	await frames(30)
	var far: PedestrianNPC = _spawn_ped_on_edge(ei, 0.15, true)
	await frames(10)
	var dist_far: float = far.global_position.distance_to(vehicle.body.global_position)
	var mf: Dictionary = await _measure_walk(far, 240)
	var expect_f: float = PedestrianNPC.WALK_SPEED_MPS * far.speed_factor
	check(dist_far > 120.0, "Far pedestrian is in the decimated-update band (>120 m)", "d=%.0f" % dist_far)
	check(absf(float(mf["speed"]) - expect_f) < expect_f * 0.12, "Far pedestrian keeps walking speed with decimated decisions", "v=%.2f expected=%.2f" % [mf["speed"], expect_f])
	check(int(mf["zero_frames"]) == 0 and float(mf["max_step"]) < expect_f / 60.0 * 1.6, "Far pedestrian moves every frame without jumps", "zero=%d max_step=%.4f" % [mf["zero_frames"], mf["max_step"]])
	clear_peds()
	await frames(3)
	# 向かい合った 2 人がすれ違う（詰まらない・重ならない）。自車は歩道から離して置く
	teleport_car(Vector3(mid.x, 0.35, mid.z - 9.0), Vector3(1, 0, 0))
	await frames(10)
	var p1: PedestrianNPC = _spawn_ped_on_edge(ei, 0.35, true)
	var p2: PedestrianNPC = _spawn_ped_on_edge(ei, 0.65, false)
	var a: Vector3 = dt.ped_net.nodes[int(e["a"])]
	var ab: Vector3 = (dt.ped_net.nodes[int(e["b"])] - a).normalized()
	var min_d: float = INF
	for _i in range(60 * 14):
		await physics_frame
		if false and _i % 120 == 0:
			print("  facing t=%d p1=%s %s path=%s cur=%d / p2=%s %s" % [_i / 60, p1.global_position, p1.get_state_name(), p1.path, p1.current_node, p2.global_position, p2.get_state_name()])
		min_d = minf(min_d, Vector2(p1.global_position.x - p2.global_position.x, p1.global_position.z - p2.global_position.z).length())
	var s1: float = (p1.global_position - a).dot(ab)
	var s2: float = (p2.global_position - a).dot(ab)
	if false:
		print("  facing: len=%.1f p1=%s path=%s state=%s / p2=%s path=%s state=%s" % [float(e["length"]), p1.global_position, p1.path, p1.get_state_name(), p2.global_position, p2.path, p2.get_state_name()])
	check(s1 > s2 + 1.0, "Two facing pedestrians pass each other (no deadlock)", "s1=%.1f s2=%.1f" % [s1, s2])
	check(min_d > 0.45, "Facing pedestrians do not overlap", "min_d=%.2f" % min_d)
	clear_peds()
	await frames(3)
	# 歩道上に停めた車にふさがれた歩行者は、止まり続けずに引き返す
	var block_pt: Vector3 = a + ab * float(e["length"]) * 0.5
	await park_car()
	teleport_car(block_pt + Vector3(0.0, 0.35, 0.0), ab)
	await frames(60)
	var pb: PedestrianNPC = _spawn_ped_on_edge(ei, 0.38, true)
	var start_s: float = (pb.global_position - a).dot(ab)
	var max_s: float = start_s
	for _i in range(60 * 12):
		await physics_frame
		max_s = maxf(max_s, (pb.global_position - a).dot(ab))
		if false and _i % 60 == 0:
			print("  blocked-ped t=%d s=%.2f state=%s bt=%.2f horiz=%s path=%s" % [_i / 60, (pb.global_position - a).dot(ab), pb.get_state_name(), pb._blocked_time, pb._last_horiz, pb.path])
	var end_s: float = (pb.global_position - a).dot(ab)
	check(pb.blocked_reroutes >= 1 and end_s < max_s - 3.0, "Pedestrian blocked by a car on the sidewalk turns back instead of waiting forever", "reroutes=%d start=%.1f max=%.1f end=%.1f" % [pb.blocked_reroutes, start_s, max_s, end_s])
	clear_peds()
	await frames(3)


# ------------------------------------------------------------------ 8. 横断判断・歩行者との接触

func test_pedestrian_crossing_and_hits() -> void:
	await clear_traffic()
	# 横断判断（近づく車両があれば待つ・遠ざかる車両や遠い車両なら渡る）
	var ei: int = _sidewalk_edge(5.0)
	var npc: PedestrianNPC = _spawn_ped_on_edge(ei, 0.5, true)
	var a := Vector3(0.0, 0.0, 0.0)
	var b := Vector3(10.0, 0.0, 0.0)
	var mid: Vector3 = (a + b) * 0.5
	npc.path = [1]
	var none: Array = []
	var approaching: Array = [{"id": "ai_x", "kind": "ai", "pos": mid + Vector3(0, 0, -20.0), "vel": Vector3(0, 0, 10.0)}]
	var close_stopped: Array = [{"id": "ai_y", "kind": "ai", "pos": mid + Vector3(0, 0, -5.0), "vel": Vector3.ZERO}]
	var leaving: Array = [{"id": "ai_z", "kind": "ai", "pos": mid + Vector3(0, 0, 15.0), "vel": Vector3(0, 0, 10.0)}]
	var far_fast: Array = [{"id": "ai_w", "kind": "ai", "pos": mid + Vector3(0, 0, -40.0), "vel": Vector3(0, 0, 14.0)}]
	var saved_signals: TrafficSignalProvider = npc.signals
	npc.signals = null
	check(npc._crossing_is_safe(none, a, b), "Crossing: no vehicles -> cross")
	check(not npc._crossing_is_safe(approaching, a, b), "Crossing: vehicle 20 m away closing at 10 m/s -> wait")
	check(not npc._crossing_is_safe(close_stopped, a, b), "Crossing: vehicle within 7 m -> wait")
	check(npc._crossing_is_safe(leaving, a, b), "Crossing: vehicle moving away -> cross")
	check(npc._crossing_is_safe(far_fast, a, b), "Crossing: vehicle beyond the check distance -> cross")
	npc.signals = saved_signals
	clear_peds()
	await frames(3)
	# 自車が歩行者に低速で触れる（事故にしない・押されてよける）
	await reset_health_and_damage()
	await car_engine_on()
	await coast_ready()
	var road_pt := Vector3(2.5, 0.0, 20.0)
	var ped: PedestrianNPC = spawn_ped(road_pt + Vector3.UP * 0.05, 0)
	ped.path.clear()
	ped.state = PedestrianNPC.State.IDLE
	ped.idle_timer = 1000.0
	await frames(20)
	var n0: int = acc.get_total_event_count()
	teleport_car(road_pt + Vector3(0.0, 0.35, -4.2), Vector3(0, 0, 1), 0.9)
	vehicle.set_external_input(0.0, 0.0, 0.0)
	await frames(90)
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(30)
	check(events_since(n0).is_empty() and ped.health.hp == 100, "Creeping into a pedestrian (<2.5 m/s) is not an accident", "events=%d hp=%d" % [acc.get_total_event_count() - n0, ped.health.hp])
	# 自車が歩行者をはねる（双方へ反映・1 回だけ計上）
	ped.velocity = Vector3.ZERO
	ped.global_position = road_pt + Vector3(0.0, 0.05, 0.0)
	ped.state = PedestrianNPC.State.IDLE
	ped.idle_timer = 1000.0
	await frames(20)
	var n1: int = acc.get_total_event_count()
	teleport_car(road_pt + Vector3(0.0, 0.35, -12.0), Vector3(0, 0, 1), 8.0)
	vehicle.set_external_input(0.0, 0.0, 0.0)
	await frames(60)
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(90)
	var evs: Array[Dictionary] = events_since(n1)
	var hits: int = 0
	var hit_closing: float = 0.0
	for e in evs:
		if String(e.get("kind", "")) == "pedestrian_hit":
			hits += 1
			hit_closing = float(e.get("closing_speed_mps", 0.0))
	check(hits == 1, "Hitting a pedestrian at ~29 km/h creates exactly one pedestrian_hit event", "kinds=%s" % str(evs.map(func(x): return x.get("kind"))))
	var expect_hp: int = 100 - HumanHealth.compute_pedestrian_damage(hit_closing)
	check(hit_closing > 4.0 and ped.health.hp < 100 and absi(ped.health.hp - expect_hp) <= 1, "Pedestrian is injured according to impact speed", "closing=%.2f hp=%d expected=%d stage=%s" % [hit_closing, ped.health.hp, expect_hp, HumanHealth.stage_name(ped.health.get_stage())])
	check(ped.state == PedestrianNPC.State.KNOCKED or ped.state == PedestrianNPC.State.DOWN or ped.state == PedestrianNPC.State.YIELD, "Pedestrian reacts (knocked back)", ped.get_state_name())
	check(acc.get_last_event() != null and acc.get_last_event().owned_vehicle_involved, "Event is attributed to the owned vehicle")
	clear_peds()
	await park_car()
	await reset_health_and_damage()


# ------------------------------------------------------------------ 9. 交差点の予約

func test_intersection_controller() -> void:
	var ic: IntersectionController = dt.traffic.ic
	var jid: String = ""
	var conns: Array[int] = []
	for j_id in dt.lanes.junctions.keys():
		var j: Dictionary = dt.lanes.junctions[j_id]
		if bool(j.get("is_dead_end", false)):
			continue
		var cs: Array[int] = []
		for lane in dt.lanes.lanes:
			if bool(lane["is_connector"]) and String(lane["junction_id"]) == String(j_id):
				cs.append(int(lane["id"]))
		if cs.size() >= 4:
			jid = String(j_id)
			conns = cs
			break
	check(jid != "", "A multi-way junction exists for reservation tests", jid)
	if jid == "":
		return
	# 衝突する 2 本の接続車線
	var c1: int = -1
	var c2: int = -1
	for x in conns:
		for y in conns:
			if x != y and dt.lanes.connectors_conflict(x, y):
				c1 = x
				c2 = y
				break
		if c1 >= 0:
			break
	check(c1 >= 0, "Conflicting connector pair found")
	var now: float = 1000.0
	ic.exit_blocked_cb = Callable()
	check(ic.request("t_a", c1, now), "First vehicle is granted the connector")
	check(not ic.request("t_b", c2, now + 0.1), "Conflicting connector is refused while occupied")
	ic.release("t_a")
	check(ic.request("t_b", c2, now + 0.2), "Released reservation lets the waiting vehicle in")
	ic.release("t_b")
	# 予約が解放されない異常（削除漏れ・スタック）もタイムアウトで解放される
	check(ic.request("t_c", c1, now + 1.0), "Grant for timeout test")
	ic.update(now + 1.0 + IntersectionController.GRANT_TIMEOUT_SEC + 0.1)
	check(ic.holds("t_c") == -1 and ic.request("t_d", c2, now + 30.0), "Stale reservation is released by timeout (no permanent block)")
	ic.forget_vehicle("t_d")
	ic.forget_vehicle("t_c")
	# 優先規則で待たされ続けても PATIENCE 経過後は通れる
	ic.update_approach("t_major", c1, 1.0, false, now + 40.0)
	ic.update_approach("t_wait", c2, 0.0, true, now + 40.0)
	var blocked_by_rule: bool = not ic.request("t_wait", c2, now + 40.0)
	ic.update_approach("t_major", c1, 1.0, false, now + 40.0 + IntersectionController.PATIENCE_RELAX_SEC + 0.5)
	ic.update_approach("t_wait", c2, 0.0, true, now + 40.0 + IntersectionController.PATIENCE_RELAX_SEC + 0.5)
	var after_patience: bool = ic.request("t_wait", c2, now + 40.0 + IntersectionController.PATIENCE_RELAX_SEC + 0.5)
	check(after_patience, "Waiting vehicle is eventually granted (patience relax)", "blocked_by_rule_initially=%s" % blocked_by_rule)
	ic.forget_vehicle("t_wait")
	ic.forget_vehicle("t_major")
	ic.exit_blocked_cb = dt.traffic._exit_blocked


# ------------------------------------------------------------------ 10. 事故車の回避（対向車・歩行者との安全）

func test_overtake_safety() -> void:
	await clear_traffic()
	dt.settings.ai_enabled = true
	# 自車は遠ざけておく
	teleport_car(Vector3(-100.0, 0.35, -140.0), Vector3(0, 0, 1))
	await frames(20)
	var lid: int = longest_lane()
	var opp: int = opposite_lane(lid)
	var lane: Dictionary = dt.lanes.get_lane(lid)
	var length: float = float(lane["length"])
	check(opp >= 0 and length > 90.0, "Straight lane with an opposite lane for overtaking tests", "%s len=%.0f opp=%d" % [lane["name"], length, opp])
	if opp < 0:
		return
	var s_wreck: float = length * 0.55
	var wreck: AIVehicle = spawn_ai(lid, s_wreck)
	await frames(5)
	dt.traffic.get_driver(wreck.vehicle_id).on_accident("moderate")
	var follower: AIVehicle = spawn_ai(lid, s_wreck - 30.0)
	var fdrv: AIDriver = dt.traffic.get_driver(follower.vehicle_id)
	# 対向車を障害物の先から走らせる
	var opp_len: float = float(dt.lanes.get_lane(opp)["length"])
	var s_opp_wreck: float = dt.lanes.project(opp, wreck.global_position)
	var oncoming: AIVehicle = spawn_ai(opp, clampf(s_opp_wreck - 75.0, 5.0, opp_len - 5.0))
	var odrv: AIDriver = dt.traffic.get_driver(oncoming.vehicle_id)
	var n0: int = acc.get_total_event_count()
	var started_while_oncoming_close: bool = false
	var min_gap_fo: float = INF
	var passed_wreck: bool = false
	var t_pass: float = -1.0
	var max_offset: float = 0.0
	var removed: String = ""
	if false:
		print("  overtake start valid: wreck=%s follower=%s oncoming=%s count=%d" % [is_instance_valid(wreck), is_instance_valid(follower), is_instance_valid(oncoming), dt.traffic.get_vehicle_count()])
	for f in range(60 * 70):
		await physics_frame
		if not (is_instance_valid(follower) and is_instance_valid(oncoming) and is_instance_valid(wreck)):
			removed = "follower" if not is_instance_valid(follower) else ("oncoming" if not is_instance_valid(oncoming) else "wreck")
			break
		if false and f % 300 == 0:
			var fd: Dictionary = fdrv.get_debug_state()
			print("  overtake t=%d follower=%s lane=%s s=%.1f reason=%s off=%.1f v=%.1f pos=%s wreck=%s / oncoming=%s v=%.1f gap=%.1f" % [f / 60, fdrv.get_state_name(), fd["lane"], fd["s"], fd["reason"], fdrv.overtake_offset_m, follower.get_speed_kmh(), follower.global_position, wreck.global_position, odrv.get_state_name(), oncoming.get_speed_kmh(), follower.global_position.distance_to(oncoming.global_position)])
		var fo: float = follower.global_position.distance_to(oncoming.global_position)
		min_gap_fo = minf(min_gap_fo, fo)
		var onc_ahead: float = (oncoming.global_position - follower.global_position).dot(follower.get_forward())
		if fdrv.overtake_offset_m > 0.3 and onc_ahead > 0.0 and onc_ahead < 25.0 and oncoming.get_forward().dot(follower.get_forward()) < -0.5:
			started_while_oncoming_close = true
		max_offset = maxf(max_offset, fdrv.overtake_offset_m)
		if not passed_wreck and (follower.global_position - wreck.global_position).dot(dt.lanes.tangent_at(lid, s_wreck)) > 8.0:
			passed_wreck = true
			t_pass = float(f) / 60.0
		if passed_wreck and fdrv.overtake_offset_m < 0.05 and f > 60 * 5:
			break
	check(removed == "", "Vehicles in the overtaking scenario are not recycled as stuck", removed)
	var evs: Array[Dictionary] = events_since(n0)
	check(evs.is_empty(), "No collision while avoiding a wreck with oncoming traffic", str(evs.map(func(x): return [x.get("kind"), x.get("involved")])))
	check(not started_while_oncoming_close, "Follower does not swing out while an oncoming car is close ahead")
	check(min_gap_fo > 2.5, "Follower and oncoming car keep clearance", "min=%.1f m" % min_gap_fo)
	check(passed_wreck, "Follower eventually passes the wreck (no permanent stop)", "t=%.1f s max_offset=%.1f state=%s" % [t_pass, max_offset, fdrv.get_state_name()])
	if removed != "":
		await clear_traffic()
		return
	check(fdrv.overtake_offset_m < 0.5, "Follower returns to its lane after passing", "offset=%.2f" % fdrv.overtake_offset_m)
	check(not odrv.is_crashed() and not fdrv.is_crashed(), "Neither the oncoming car nor the follower crashes")
	# 追い越し経路上の歩行者には止まる
	await clear_traffic()
	var wreck2: AIVehicle = spawn_ai(lid, s_wreck)
	await frames(5)
	dt.traffic.get_driver(wreck2.vehicle_id).on_accident("moderate")
	var f2: AIVehicle = spawn_ai(lid, s_wreck - 30.0)
	var f2drv: AIDriver = dt.traffic.get_driver(f2.vehicle_id)
	# 追い越しが始まるまで待つ
	for _i in range(60 * 15):
		await physics_frame
		if f2drv.overtake_offset_m > 1.0:
			break
	check(f2drv.overtake_offset_m > 1.0, "Follower starts overtaking when the opposite lane is clear", "offset=%.2f" % f2drv.overtake_offset_m)
	var side: Vector3 = dt.lanes.tangent_at(lid, s_wreck).cross(Vector3.UP) * AIDriver.OVERTAKE_OFFSET_M
	var ped_pos: Vector3 = dt.lanes.position_at(lid, s_wreck - 6.0) + side
	var ped: PedestrianNPC = spawn_ped(ped_pos + Vector3.UP * 0.05, 0)
	ped.path.clear()
	ped.state = PedestrianNPC.State.IDLE
	ped.idle_timer = 1000.0
	var n2: int = acc.get_total_event_count()
	var min_gap_ped: float = INF
	for _i in range(60 * 8):
		await physics_frame
		min_gap_ped = minf(min_gap_ped, Vector2(f2.global_position.x - ped.global_position.x, f2.global_position.z - ped.global_position.z).length())
	check(events_since(n2).is_empty(), "Overtaking car does not hit a pedestrian standing in its path", "min_gap=%.1f" % min_gap_ped)
	check(min_gap_ped > 2.0, "Overtaking car stops short of the pedestrian", "min_gap=%.1f m state=%s" % [min_gap_ped, f2drv.get_state_name()])
	await clear_traffic()


# ------------------------------------------------------------------ 11. 静止継続接触の集約

func test_resting_contact_aggregation() -> void:
	await clear_traffic()
	dt.settings.ai_enabled = false
	var lid: int = longest_lane()
	var a1: AIVehicle = spawn_ai(lid, 40.0)
	await frames(30)
	var t: Vector3 = dt.lanes.tangent_at(lid, 40.0)
	# 2 台目を 1 台目の後部へ接触させたまま停める
	var a2: AIVehicle = spawn_ai(lid, 20.0)
	await frames(10)
	a2.global_transform = Transform3D(a1.global_transform.basis, a1.global_position - t * 3.68 + Vector3.UP * 0.02)
	PhysicsServer3D.body_set_state(a2.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, a2.global_transform)
	dt.traffic.get_driver(a2.vehicle_id).state = AIDriver.State.PAUSED
	a2.set_command(0.6, 0.0, false)
	await frames(60)
	var minor0: int = acc.get_rejected_minor_count()
	var rest0: int = int(acc.get_debug_state()["resting_windows"])
	var n0: int = acc.get_total_event_count()
	await frames(300)
	var minor_growth: int = acc.get_rejected_minor_count() - minor0
	var rest_growth: int = int(acc.get_debug_state()["resting_windows"]) - rest0
	var entry: Dictionary = {}
	for e in acc.get_minor_contact_summary(16):
		if (String(e["a"]) == a1.vehicle_id and String(e["b"]) == a2.vehicle_id) or (String(e["a"]) == a2.vehicle_id and String(e["b"]) == a1.vehicle_id):
			entry = e
	check(acc.get_total_event_count() == n0, "Pushing against a stopped car is not an accident")
	check(minor_growth <= 4, "Continuous resting contact does not grow per-window reports", "rejected_minor +%d in 5 s" % minor_growth)
	check(rest_growth > 0 and not entry.is_empty() and int(entry.get("max_streak_frames", 0)) >= 240, "Resting contact is aggregated with IDs, duration and class", "rest+=%d entry=%s" % [rest_growth, str({"class": entry.get("class"), "streak": entry.get("max_streak_frames"), "imp": entry.get("max_impulse")})])
	check(String(entry.get("class", "")) == "vehicle_vehicle", "Aggregated contact is classified as vehicle_vehicle")
	await clear_traffic()
	dt.settings.ai_enabled = true


# ------------------------------------------------------------------ 12. 交通（8 台・12 人・駐車 6 台）の短時間走行

func test_traffic_run_no_permanent_stop() -> void:
	await clear_traffic()
	teleport_car(Vector3(2.5, 0.35, -60.0), Vector3(0, 0, 1))
	await park_car()
	var profile := load(DamageTrafficCoordinator.LIGHT_PROFILE_PATH) as VehicleLightProfile
	dt.parked.spawn(6, profile, acc, [vehicle.body.get_rid()] as Array[RID])
	dt.settings.moving_vehicles = 8
	dt.settings.pedestrians = 12
	var grants0: int = dt.traffic.ic.grants_total
	var minor0: int = acc.get_rejected_minor_count()
	var wait_time: Dictionary = {}
	var max_wait: float = 0.0
	var nan_found: bool = false
	var seconds: int = 120
	for sec in range(seconds):
		await frames(60)
		for v in dt.traffic.vehicles:
			var body: AIVehicle = v["body"]
			if not is_instance_valid(body):
				continue
			if not (body.global_position.is_finite() and body.linear_velocity.is_finite()):
				nan_found = true
			var drv: AIDriver = v["driver"]
			var id: String = String(v["id"])
			if drv.state == AIDriver.State.WAIT_JUNCTION:
				wait_time[id] = float(wait_time.get(id, 0.0)) + 1.0
				max_wait = maxf(max_wait, float(wait_time[id]))
			else:
				wait_time[id] = 0.0
		for p in dt.pedestrians.pedestrians:
			var npc: PedestrianNPC = p["npc"]
			if is_instance_valid(npc) and not npc.global_position.is_finite():
				nan_found = true
	var d: Dictionary = dt.get_debug_state()
	var grants: int = dt.traffic.ic.grants_total - grants0
	check(dt.traffic.get_vehicle_count() == 8 and dt.pedestrians.get_count() == 12, "Traffic reaches 8 vehicles / 12 pedestrians", "%d/%d" % [dt.traffic.get_vehicle_count(), dt.pedestrians.get_count()])
	check(grants >= 6, "AI vehicles keep passing intersections", "grants=%d in %d s" % [grants, seconds])
	check(max_wait < 45.0, "No vehicle waits at a junction indefinitely", "max_wait=%.0f s" % max_wait)
	check(not nan_found, "No NaN / INF positions in vehicles or pedestrians")
	var minor_rate: float = float(acc.get_rejected_minor_count() - minor0) / float(seconds)
	check(minor_rate < 2.0, "Sub-threshold contact reports stay low in normal traffic", "%.2f /s, events=%s" % [minor_rate, str(d["accidents"]["by_kind"])])
	await clear_traffic()
