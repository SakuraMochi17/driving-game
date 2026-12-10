## 開発用プローブ（自動テストではない）。Phase 9-E の交通 AI・歩行者の挙動を 10 秒ごとに表示する。
## 実行: Game で `godot --headless --path . --script res://tests/dev_probe_traffic.gd -- --traffic=8,12,6`（約 90 秒分のシミュレーション）
extends SceneTree
func _init() -> void:
	var scene: PackedScene = load("res://scenes/world/main_test_world.tscn")
	var w = scene.instantiate()
	get_root().add_child(w)
	await process_frame
	var dt: DamageTrafficCoordinator = w.get_damage_traffic()
	print("settings=", dt.settings.to_dictionary(), " build_usec=", dt._build_usec, " parked=", dt.parked.get_debug_state()["count"], " rejected=", dt.parked.rejected_slots)
	for sec in range(1, 91):
		for i in range(60):
			await physics_frame
		if sec % 10 == 0:
			var d: Dictionary = dt.get_debug_state()
			var tr_d: Dictionary = d["traffic"]
			var lines := []
			for v in tr_d["vehicles"]:
				lines.append("%s %s %s %.0f gap%.0f err%.1f st%.0f" % [v["id"], v["state"], v["lane"], v["speed_kmh"], v["leader_gap_m"], v["lateral_error_m"], v["stuck_sec"]])
			print("t=", sec, " n=", tr_d["count"], " ped=", d["pedestrians"]["count"], " ai_ms=%.2f" % (tr_d["ai_usec_avg"]/1000.0), " acc=", d["accidents"])
			for l in lines: print("   ", l)
			var ps := []
			for p in d["pedestrians"]["pedestrians"]:
				ps.append("%s:%s(%.0f,%.0f)hp%d" % [p["id"], p["state"], p["position"].x, p["position"].z, p["hp"]])
			print("   peds ", ps)
	print("intersections=", dt.traffic.ic.get_debug_state())
	quit()
