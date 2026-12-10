extends SceneTree
## Phase 9-E 最終補修の自動検証（統合物理と --legacy-physics の両方で実行する）。
##   A. 道路復帰（R）の交通安全検査: 停車中・接近中の AI 車両、駐車車両、事故車、歩行者、
##      最寄り候補が塞がれたときの代替、最後の安全地点・初期スポーンが塞がれたとき、全滅時の拒否、
##      復帰で事故・HP・損傷・燃料・所持金・走行距離が変わらないこと、復帰後の通常衝突は判定されること
##   B. 描画レイヤー: NPC 頭部・他車ガラスはどのカメラでも描画、自分の頭部は徒歩一人称だけ、自車ガラスは運転席だけ隠す
## ヘッドレスでは実描画を確認できないため、B はノードの可視性と layers / cull_mask の整合で検証する（実描画は Windows 実機で確認）。

const WORLD_SCENE := preload("res://scenes/world/main_test_world.tscn")
const OFF_ROAD := Vector3(14.0, 0.5, -130.0)
const FAR_AWAY := Vector3(3000.0, 0.5, 3000.0)

var passed: int = 0
var failed: int = 0
var legacy: bool = false
var world: WorldManager
var vehicle: PlayableVehicle
var dt: DamageTrafficCoordinator
var acc: AccidentManager
var owned_id: String = ""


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

func place_body(body: RigidBody3D, xf: Transform3D, vel: Vector3 = Vector3.ZERO) -> void:
	body.linear_velocity = vel
	body.angular_velocity = Vector3.ZERO
	body.global_transform = xf
	PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
	PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, vel)
	PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)


func place_car_at(pos: Vector3) -> void:
	place_body(vehicle.body, Transform3D(Basis(), pos))


func clear_traffic() -> void:
	dt.settings.moving_vehicles = 0
	dt.settings.pedestrians = 0
	dt.traffic.clear_all()
	dt.pedestrians.clear_all()
	dt.parked.clear()
	await frames(3)


func spawn_ai_at(xf: Transform3D, vel: Vector3 = Vector3.ZERO) -> AIVehicle:
	var lid: int = int(dt.lanes.lanes[0]["id"])
	var car: AIVehicle = dt.traffic.spawn_at(lid, 5.0)
	dt.settings.moving_vehicles = dt.traffic.get_vehicle_count()
	place_body(car, xf, vel)
	return car


func rd() -> Dictionary:
	return vehicle.get_road_recovery_debug_state()


func snapshot() -> Dictionary:
	var st: VehicleDamageState = dt.owned_damage.get_state()
	var dmg: float = st.body_health + st.engine_health + st.drivetrain_health + st.steering_health + st.suspension_health + st.brakes_health
	for t in st.tire_health:
		dmg += t
	return {
		"events": acc.get_total_event_count(),
		"hp": dt.health.get_hp(),
		"damage": snappedf(dmg, 0.001),
		"fuel": snappedf(vehicle.get_fuel_system().get_fuel_l(), 0.0001),
		"money": world.get_economy_system().get_balance_yen(),
		"odo": snappedf(float(vehicle.body.call("get_odometer_m")), 0.001),
	}


func detector_suppressed() -> bool:
	var info: Dictionary = acc.get_vehicle_info(owned_id)
	var det: AccidentDetector = info.get("detector") as AccidentDetector
	return det != null and det.is_suppressed()


## 自車と AI 車両の車体が重なっているか（中心距離ではなく実際の箱で判定）
func overlaps_traffic(pos: Vector3) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.69, 0.8, 3.95)
	q.shape = box
	q.transform = Transform3D(vehicle.body.global_transform.basis, pos + Vector3.UP * 0.75)
	q.collision_mask = 2 | 16
	q.exclude = [vehicle.body.get_rid()]
	return not vehicle.body.get_world_3d().direct_space_state.intersect_shape(q, 4).is_empty()


## 道路外から R。基準の復帰先を求める
func baseline_target() -> Transform3D:
	place_car_at(OFF_ROAD)
	await frames(20)
	world.reset_player_vehicle()
	var xf: Transform3D = vehicle.body.global_transform
	await frames(5)
	place_car_at(OFF_ROAD)
	await frames(20)
	return xf


func reset_from_off_road() -> Dictionary:
	place_car_at(OFF_ROAD)
	await frames(10)
	var before: Dictionary = snapshot()
	world.reset_player_vehicle()
	var after: Dictionary = snapshot()
	return {"before": before, "after": after, "pos": vehicle.body.global_position, "applied": vehicle.was_last_reset_applied()}


# ------------------------------------------------------------------ 本体

func run() -> void:
	legacy = "--legacy-physics" in OS.get_cmdline_user_args()
	world = WORLD_SCENE.instantiate()
	root.add_child(world)
	await frames(90)
	vehicle = world.vehicle
	dt = world.get_damage_traffic()
	acc = dt.accidents
	owned_id = acc.get_vehicle_id_for_body(vehicle.body)
	dt.traffic.set_ai_enabled(false)
	await clear_traffic()

	await test_recovery()
	await test_render()

	var label := "legacy" if legacy else "integrated"
	print("Phase 9-E recovery/render (%s): PASS=%d FAIL=%d" % [label, passed, failed])
	quit(0 if failed == 0 else 1)


func test_recovery() -> void:
	var target: Transform3D = await baseline_target()
	var tpos: Vector3 = target.origin
	check(rd()["last_reset_source"] == "nearest", "Baseline: off-road R picks the nearest road spot", str(tpos))

	# 1. 最寄り地点に AI 車両が停車している → 代替候補へ（AI は動かさない）
	var car: AIVehicle = spawn_ai_at(target)
	await frames(5)
	var car_pos0: Vector3 = car.global_position
	var r: Dictionary = await reset_from_off_road()
	var rej: Array = rd()["last_reset_rejected"]
	check(bool(r["applied"]) and r["pos"].distance_to(tpos) > 3.0 and not overlaps_traffic(r["pos"]),
		"Stopped AI car at the nearest spot -> recovers to another safe spot", "pos=%s rejected=%s" % [r["pos"], rej])
	check(str(rej).contains("occupied") or str(rej).contains("blocked"), "The blocked nearest candidate is rejected (blocked/occupied)", str(rej))
	check(car.global_position.distance_to(car_pos0) < 0.2, "The AI car is not moved or removed by the recovery")
	var n0: int = acc.get_total_event_count()
	await frames(120)
	check(acc.get_total_event_count() == n0, "No accident after recovering next to a stopped AI car")
	await clear_traffic()

	# 2. 最寄り地点へ AI 車両が接近している（同じ車線を後方 8 m から 8.7 m/s）
	var lane_dir: Vector3 = target.basis.z.normalized()
	if legacy:
		lane_dir = -lane_dir if vehicle.get_forward_direction().dot(lane_dir) < 0.0 else lane_dir
	lane_dir = vehicle.get_forward_direction().normalized() if vehicle.get_forward_direction().length() > 0.5 else lane_dir
	var approach_xf := Transform3D(Basis(Vector3.UP, atan2(lane_dir.x, lane_dir.z)), tpos - lane_dir * 8.0)
	place_car_at(OFF_ROAD)
	await frames(5)
	car = spawn_ai_at(approach_xf, lane_dir * 8.7)
	await frames(1)
	var r2: Dictionary = await reset_from_off_road()
	var rej2: Array = rd()["last_reset_rejected"]
	check(bool(r2["applied"]) and r2["pos"].distance_to(tpos) > 3.0, "AI car approaching the nearest spot -> not chosen", "pos=%s rejected=%s" % [r2["pos"], rej2])
	check(str(rej2).contains("approaching") or str(rej2).contains("occupied"), "The approached candidate is rejected (approaching)", str(rej2))
	n0 = acc.get_total_event_count()
	await frames(240)
	check(acc.get_total_event_count() == n0, "No accident with the approaching AI car after recovery")
	await clear_traffic()

	# 3. 駐車車両・事故車・歩行者
	var parked := AIVehicle.new()
	parked.configure("test_parked", Color(0.6, 0.6, 0.6), null, true, 1050.0)
	dt.parked.add_child(parked)
	dt.parked.vehicles.append(parked)
	place_body(parked, target)
	await frames(5)
	var r3: Dictionary = await reset_from_off_road()
	check(bool(r3["applied"]) and r3["pos"].distance_to(tpos) > 3.0 and not overlaps_traffic(r3["pos"]), "Parked car at the nearest spot -> avoided", str(r3["pos"]))
	await clear_traffic()

	car = spawn_ai_at(target)
	car.call("_set_disabled", true)
	await frames(5)
	check(car.is_disabled(), "Test setup: AI car is an accident (disabled) car")
	var r4: Dictionary = await reset_from_off_road()
	check(bool(r4["applied"]) and r4["pos"].distance_to(tpos) > 3.0 and not overlaps_traffic(r4["pos"]), "Accident car at the nearest spot -> avoided", str(r4["pos"]))
	await clear_traffic()

	var ped: PedestrianNPC = dt.pedestrians.spawn_at(tpos + Vector3.UP * 0.05, -1)
	dt.settings.pedestrians = dt.pedestrians.get_count()
	await frames(3)
	if ped != null:
		ped.set_physics_process(false)
		ped.global_position = tpos + Vector3.UP * 0.05
	await frames(2)
	var r5: Dictionary = await reset_from_off_road()
	check(ped != null and bool(r5["applied"]) and r5["pos"].distance_to(tpos) > 3.0 and r5["pos"].distance_to(ped.global_position) > 2.5,
		"Pedestrian at the nearest spot -> avoided", "ped=%s pos=%s" % [ped.global_position if ped != null else Vector3.ZERO, r5["pos"]])
	await clear_traffic()

	# 4. 候補なし（遠方）→ 最後の安全地点 / 初期スポーン。どちらも塞がれていれば拒否
	place_car_at(FAR_AWAY)
	await frames(2)
	world.reset_player_vehicle()
	var src_free: String = rd()["last_reset_source"]
	check(vehicle.was_last_reset_applied() and (src_free == "checkpoint" or src_free == "spawn"), "No nearby road: falls back to checkpoint/spawn", src_free)
	await frames(30)

	var body: Node = vehicle.body
	var has_cp: bool = bool(body.get("_has_safe_road_checkpoint"))
	var cp_xf: Transform3D = body.get("_last_safe_road_transform")
	var sp_xf: Transform3D = body.get("_spawn_transform")
	var blockers: Array[AIVehicle] = []
	if has_cp:
		blockers.append(spawn_ai_at(cp_xf))
		await frames(3)
		place_car_at(FAR_AWAY)
		await frames(2)
		world.reset_player_vehicle()
		check(vehicle.was_last_reset_applied() and rd()["last_reset_source"] == "spawn" and str(rd()["last_reset_rejected"]).contains("checkpoint:occupied"),
			"Checkpoint blocked by a car -> initial spawn is used", "src=%s rej=%s" % [rd()["last_reset_source"], rd()["last_reset_rejected"]])
		await frames(30)
	else:
		check(true, "Checkpoint not set in this run (spawn-only path)")
	blockers.append(spawn_ai_at(sp_xf))
	await frames(45)
	place_car_at(FAR_AWAY)
	# テスト自身のテレポートで検出器が自動抑止（0.6 s）されるため、それが切れるまで待つ
	await frames(45)
	check(not detector_suppressed(), "Test setup: detector not suppressed before the refused recovery")
	var fwd0: Vector3 = vehicle.get_forward_direction()
	var shift0: String = str(body.call("get_shift_position_name"))
	var pb0: bool = vehicle.is_parking_brake_engaged()
	var before: Dictionary = snapshot()
	var pos_before: Vector3 = vehicle.body.global_position
	world.reset_player_vehicle()
	var after: Dictionary = snapshot()
	check(not vehicle.was_last_reset_applied() and rd()["last_reset_source"] == "none", "All candidates blocked -> recovery is refused (no teleport)", "src=%s rej=%s has_cp=%s sp=%s" % [rd()["last_reset_source"], rd()["last_reset_rejected"], has_cp, sp_xf.origin])
	check(vehicle.body.global_position.distance_to(pos_before) < 0.01 and vehicle.get_forward_direction().dot(fwd0) > 0.999,
		"Refused recovery leaves position/heading unchanged")
	check(str(body.call("get_shift_position_name")) == shift0 and vehicle.is_parking_brake_engaged() == pb0, "Refused recovery leaves shift/parking brake unchanged")
	check(vehicle.get_shift_feedback_key() == "FEEDBACK_ROAD_RECOVERY_NO_SAFE_SPOT" and tr("FEEDBACK_ROAD_RECOVERY_NO_SAFE_SPOT") != "FEEDBACK_ROAD_RECOVERY_NO_SAFE_SPOT",
		"Refusal reason is shown to the player", tr("FEEDBACK_ROAD_RECOVERY_NO_SAFE_SPOT"))
	check(not detector_suppressed(), "Refused recovery does not suppress accident detection")
	check(before == after, "Refused recovery changes no events/HP/damage/fuel/money/odometer", "%s -> %s" % [before, after])
	await clear_traffic()

	# 5. 成功した復帰でも事故件数・HP・損傷・燃料・所持金・走行距離は変わらない／抑止は短時間だけ
	var r6: Dictionary = await reset_from_off_road()
	check(bool(r6["applied"]) and r6["before"] == r6["after"], "Successful recovery changes no events/HP/damage/fuel/money/odometer", "%s -> %s" % [r6["before"], r6["after"]])
	check(detector_suppressed(), "Successful recovery suppresses detection briefly (teleport itself)")
	await frames(45)
	check(not detector_suppressed(), "Suppression ends within 0.75 s (not a long disable)")

	# 6. 復帰後の通常衝突は事故として判定される（自車の前方 9 m の停車車両へ 8 m/s で追突）
	await frames(30)
	var fwd: Vector3 = vehicle.get_forward_direction()
	var front_xf := Transform3D(vehicle.body.global_transform.basis, vehicle.body.global_position + fwd * 9.0)
	car = spawn_ai_at(front_xf)
	await frames(5)
	vehicle.set_external_input(0.0, 1.0, 0.0)
	await frames(3)
	vehicle.body.call("request_shift_position", TransmissionBase.ShiftPosition.N)
	vehicle.set_parking_brake_engaged(false)
	vehicle.set_external_input(0.0, 0.0, 0.0)
	await frames(5)
	n0 = acc.get_total_event_count()
	place_body(vehicle.body, vehicle.body.global_transform, fwd * 8.0)
	var got: bool = false
	for _i in range(180):
		await physics_frame
		if acc.get_total_event_count() > n0:
			got = true
			break
	var last: Dictionary = acc.get_event_log().back() if got else {}
	check(got and bool(last.get("owned_vehicle_involved", false)), "A real collision after recovery is still detected as an accident", "%s gap=%.2f v=%.2f" % [last.get("collider_category", ""), vehicle.body.global_position.distance_to(car.global_position), vehicle.body.linear_velocity.length()])
	vehicle.set_parking_brake_engaged(true)
	# 接触を解いて（自車を離して）衝突ウィンドウを閉じてから車両を消す
	place_car_at(OFF_ROAD)
	await frames(10)
	await clear_traffic()


# ------------------------------------------------------------------ B. 描画

func head_of(v: PlayerVisuals) -> MeshInstance3D:
	return v.get_node_or_null("BodyPivot/HeadPivot/Head") as MeshInstance3D


func glass_of(v: VehicleVisuals) -> MeshInstance3D:
	return v.get_node_or_null("WindshieldFront") as MeshInstance3D


func sees(cam: Camera3D, vi: VisualInstance3D) -> bool:
	return cam != null and vi != null and (cam.cull_mask & vi.layers) != 0


func all_head_parts_visible(cam: Camera3D, v: PlayerVisuals) -> bool:
	for n in ["BodyPivot/HeadPivot/Head", "BodyPivot/HeadPivot/Neck", "BodyPivot/HeadPivot/HairCap", "BodyPivot/HeadPivot/FaceVisor"]:
		if not sees(cam, v.get_node_or_null(n) as VisualInstance3D):
			return false
	return true


func render_checks(tag: String, ped: PedestrianNPC, ai: AIVehicle) -> void:
	var fc: FollowCamera = world.follow_camera
	var pc: PlayerController = world.player
	var own_glass: MeshInstance3D = glass_of(vehicle.body.get("_visuals") as VehicleVisuals)
	var ai_glass: MeshInstance3D = glass_of(ai.visuals)
	var npc_head: MeshInstance3D = head_of(ped.visuals)
	var own_head: MeshInstance3D = head_of(pc.get_visuals())
	var drv: Camera3D = vehicle.get_driver_camera()
	check(npc_head != null and npc_head.is_visible_in_tree() and sees(drv, npc_head) and all_head_parts_visible(drv, ped.visuals),
		"[%s] Driver camera renders NPC head" % tag, "mask=%d layers=%d" % [drv.cull_mask if drv else -1, npc_head.layers if npc_head else -1])
	check(not sees(drv, own_glass), "[%s] Driver camera still hides own windshield (forward view)" % tag)
	check(sees(drv, ai_glass) and sees(drv, ai.visuals.get_node_or_null("LowerBody") as VisualInstance3D), "[%s] Driver camera renders other cars' body and glass" % tag)
	check(sees(fc, npc_head) and sees(fc, own_glass) and sees(fc, ai_glass), "[%s] Chase camera renders NPC head and all glass" % tag)
	var fp: Camera3D = pc.get_node_or_null("CameraPivot/FirstPersonCamera") as Camera3D
	var tp: Camera3D = pc.get_node_or_null("CameraPivot/SpringArm3D/ThirdPersonCamera") as Camera3D
	check(fp != null and not sees(fp, own_head) and pc.get_visuals().is_self_view_hidden(), "[%s] Walking first-person hides only own head" % tag)
	check(sees(fp, npc_head) and all_head_parts_visible(fp, ped.visuals) and sees(fp, own_glass) and sees(fp, ai_glass), "[%s] Walking first-person renders NPC head and car glass" % tag)
	check(sees(tp, own_head) and sees(tp, npc_head), "[%s] Third-person renders own head and NPC head" % tag)
	check(not ped.visuals.is_self_view_hidden() and not ai.visuals.is_owner_view_hidden(), "[%s] NPC / AI models are never marked as self-hidden" % tag)


func test_render() -> void:
	await clear_traffic()
	var fc: FollowCamera = world.follow_camera
	var base: Vector3 = vehicle.body.global_position
	var fwd: Vector3 = vehicle.get_forward_direction()
	var ped: PedestrianNPC = dt.pedestrians.spawn_at(base + fwd * 6.0 + Vector3(3.0, 0.0, 0.0), -1)
	dt.settings.pedestrians = dt.pedestrians.get_count()
	var ai: AIVehicle = spawn_ai_at(Transform3D(Basis(), base + fwd * 15.0 + Vector3(4.0, 0.0, 0.0)))
	await frames(5)
	fc.set_mode(FollowCamera.CameraMode.DRIVER)
	await frames(3)
	check(fc.get_mode_name() != "Chase" and fc.get_active_camera() == vehicle.get_driver_camera(), "Driver camera active")
	render_checks("initial", ped, ai)

	# カメラ切替・乗降・NPC 再生成を繰り返す
	for i in range(3):
		fc.toggle_mode()
		await frames(2)
		fc.toggle_mode()
		await frames(2)
		var ex: Dictionary = world.try_exit_vehicle()
		await frames(20)
		if bool(ex.get("ok", false)):
			world.player.toggle_camera_view_mode()
			await frames(2)
			world.player.toggle_camera_view_mode()
			await frames(2)
			world.try_board_vehicle()
			await frames(20)
		dt.pedestrians.clear_all()
		await frames(2)
		ped = dt.pedestrians.spawn_at(base + fwd * 6.0 + Vector3(3.0, 0.0, 0.0), -1)
		await frames(3)
	check(not world.is_on_foot(), "Back in the vehicle after exit/board cycles")
	fc.set_mode(FollowCamera.CameraMode.DRIVER)
	await frames(3)
	render_checks("after cycles", ped, ai)

	# 昼夜で描画マスクは変わらない
	world.get_game_clock().skip_to_time_of_day(22, 0, "test")
	await frames(10)
	check(world.get_game_clock().get_hour() == 22, "Night time set")
	render_checks("night", ped, ai)
	await clear_traffic()
