## 開発用の性能測定・長時間交通シミュレーション（自動テストではない。結果は Docs/TRAFFIC_SYSTEM.md に記録）。
## 実行: Game で `godot --headless --path . --fixed-fps 60 --script res://tests/dev_perf_traffic.gd -- --traffic=8,12,6 --seconds=600`
## - 値はヘッドレス（描画なし）の処理時間。Windows 実機の描画 FPS とは別物
## - 自車は初期位置に P・PB で停車（プレイヤー近傍＝毎フレーム更新の帯もあるようにする）
## - 止まっている車両を「事故車（正当な通行不能）」「事故車・駐車車両の後ろ」「交差点待ち」「歩行者待ち」「理由なし」に分類する
extends SceneTree

const STOP_KMH: float = 1.0


func _init() -> void:
	var seconds: int = 120
	var every: int = 60
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seconds="):
			seconds = int(a.get_slice("=", 1))
		elif a.begins_with("--every="):
			every = maxi(int(a.get_slice("=", 1)), 1)
	var w = (load("res://scenes/world/main_test_world.tscn") as PackedScene).instantiate()
	get_root().add_child(w)
	for i in range(30):
		await physics_frame
	var dt: DamageTrafficCoordinator = w.get_damage_traffic()
	var acc: AccidentManager = dt.accidents
	var nodes0: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	print("PERF start settings=%s parked=%d nodes=%d mem_static_mb=%.1f" % [dt.settings.to_dictionary(), dt.parked.vehicles.size(), nodes0, Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0])
	var frame_us: Array[float] = []
	var ai_us: Array[float] = []
	var ped_us: Array[float] = []
	var junction_wait: Dictionary = {}
	var stopped_for: Dictionary = {}
	var max_junction_wait: float = 0.0
	var max_unexplained_stop: float = 0.0
	var unexplained_ids: Dictionary = {}
	var nan_count: int = 0
	var max_nodes: int = 0
	var max_objects: int = 0
	var max_occupied: int = 0
	var max_pair_history: int = 0
	var stop_class_totals: Dictionary = {}
	var minor0: int = acc.get_rejected_minor_count()
	for sec in range(1, seconds + 1):
		var t0: int = Time.get_ticks_usec()
		var ai_sum: float = 0.0
		var ped_sum: float = 0.0
		for i in range(60):
			await physics_frame
			ai_sum += float(dt.traffic.ai_time_usec_last)
			ped_sum += float(dt.pedestrians.ped_time_usec_last)
		frame_us.append(float(Time.get_ticks_usec() - t0) / 60.0)
		ai_us.append(ai_sum / 60.0)
		ped_us.append(ped_sum / 60.0)
		max_nodes = maxi(max_nodes, int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)))
		max_objects = maxi(max_objects, int(Performance.get_monitor(Performance.OBJECT_COUNT)))
		max_occupied = maxi(max_occupied, dt.traffic.ic.get_occupied_count())
		max_pair_history = maxi(max_pair_history, int(acc.get_debug_state()["pair_history"]))
		# 車両ごとの停止分類
		var crashed_ids: Dictionary = {}
		for v in dt.traffic.vehicles:
			if (v["driver"] as AIDriver).is_crashed():
				crashed_ids[String(v["id"])] = true
		for v in dt.traffic.vehicles:
			var body: AIVehicle = v["body"]
			if not is_instance_valid(body):
				continue
			var id: String = String(v["id"])
			if not (body.global_position.is_finite() and body.linear_velocity.is_finite()):
				nan_count += 1
			var drv: AIDriver = v["driver"]
			if drv.state == AIDriver.State.WAIT_JUNCTION:
				junction_wait[id] = float(junction_wait.get(id, 0.0)) + 1.0
				max_junction_wait = maxf(max_junction_wait, float(junction_wait[id]))
			else:
				junction_wait[id] = 0.0
			var cls: String = ""
			if body.get_speed_kmh() < STOP_KMH:
				if drv.is_crashed():
					cls = "crashed"
				elif drv.state == AIDriver.State.ACCIDENT_STOP:
					cls = "accident_stop"
				elif drv.state == AIDriver.State.WAIT_JUNCTION or drv.last_reason == "junction":
					cls = "junction"
				elif drv.last_reason == "pedestrian":
					cls = "pedestrian"
				elif drv.last_reason == "leader" and (crashed_ids.has(drv.leader_id) or drv.leader_id.begins_with("parked")):
					cls = "behind_obstacle"
				elif drv.last_reason == "leader":
					cls = "queue"
				else:
					cls = "unexplained"
				stop_class_totals[cls] = int(stop_class_totals.get(cls, 0)) + 1
				stopped_for[id] = float(stopped_for.get(id, 0.0)) + 1.0
				if cls == "unexplained" or cls == "queue":
					if float(stopped_for[id]) > max_unexplained_stop:
						max_unexplained_stop = float(stopped_for[id])
						unexplained_ids[id] = "%s %s lane=%s" % [cls, drv.get_state_name(), drv.get_debug_state()["lane"]]
			else:
				stopped_for[id] = 0.0
		for p in dt.pedestrians.pedestrians:
			var npc: PedestrianNPC = p["npc"]
			if is_instance_valid(npc) and not (npc.global_position.is_finite() and npc.velocity.is_finite()):
				nan_count += 1
		if sec % every == 0 or sec == seconds:
			var d: Dictionary = dt.get_debug_state()
			print("PERF t=%d frame_us=%.0f ai_us=%.0f ped_us=%.0f nodes=%d objects=%d mem_static_mb=%.1f veh=%d ped=%d parked=%d acc=%s minor=%d resting=%d minor_pairs=%d crashed=%d recycled=%d removed=%d junction_wait_max=%.0f stops=%s" % [
				sec, frame_us[frame_us.size() - 1], ai_us[ai_us.size() - 1], ped_us[ped_us.size() - 1],
				int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_COUNT)),
				Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
				dt.traffic.get_vehicle_count(), dt.pedestrians.get_count(), dt.parked.vehicles.size(),
				str(d["accidents"]["by_kind"]), acc.get_rejected_minor_count() - minor0, int(d["accidents"]["resting_windows"]), int(d["accidents"]["minor_pairs"]),
				crashed_ids.size(), dt.traffic.recycled_total, dt.traffic.removed_total, max_junction_wait, str(stop_class_totals)])
	var ic_d: Dictionary = dt.traffic.ic.get_debug_state()
	print("PERF summary traffic=%s seconds=%d frame_us avg=%.0f p95=%.0f max=%.0f | ai_us avg=%.0f max=%.0f | ped_us avg=%.0f max=%.0f | nodes start=%d max=%d end=%d | objects_max=%d | mem_static_mb end=%.1f" % [
		str(dt.settings.to_dictionary()), seconds, _avg(frame_us), _pct(frame_us, 0.95), _max(frame_us), _avg(ai_us), _max(ai_us), _avg(ped_us), _max(ped_us),
		nodes0, max_nodes, int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), max_objects, Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0])
	print("PERF summary2 accidents=%s events=%d rejected_minor=%d resting_windows=%d pair_history_max=%d | intersections grants=%d releases=%d timeouts=%d occupied_max=%d junction_wait_max=%.0f s | spawned=%d removed=%d recycled_stuck=%d | max_queue_or_unexplained_stop=%.0f s %s | unexplained_stop_samples=%d | nan=%d" % [
		str(acc.get_debug_state()["by_kind"]), acc.get_total_event_count(), acc.get_rejected_minor_count() - minor0, int(acc.get_debug_state()["resting_windows"]), max_pair_history,
		int(ic_d["grants"]), int(ic_d["releases"]), int(ic_d["timeouts"]), max_occupied, max_junction_wait,
		dt.traffic.spawned_total, dt.traffic.removed_total, dt.traffic.recycled_total, max_unexplained_stop, str(unexplained_ids), int(stop_class_totals.get("unexplained", 0)), nan_count])
	quit()


func _avg(a: Array[float]) -> float:
	if a.is_empty():
		return 0.0
	var s: float = 0.0
	for x in a:
		s += x
	return s / float(a.size())


func _max(a: Array[float]) -> float:
	var m: float = 0.0
	for x in a:
		m = maxf(m, x)
	return m


func _pct(a: Array[float], q: float) -> float:
	if a.is_empty():
		return 0.0
	var b: Array[float] = a.duplicate()
	b.sort()
	return b[clampi(int(float(b.size() - 1) * q), 0, b.size() - 1)]
