## 開発用プローブ（自動テストではない）。Phase 9-E の交通 AI・歩行者の挙動を一定間隔で表示する。
## 実行: Game で `godot --headless --path . --fixed-fps 60 --script res://tests/dev_probe_traffic.gd -- --traffic=8,12,6 --seconds=90 --every=10`
## --contacts を付けると閾値未満接触の集約表（相手 ID・種類・位置・相対速度・力積・継続フレーム）を表示する。
extends SceneTree


func _init() -> void:
	var seconds: int = 90
	var every: int = 10
	var show_contacts: bool = false
	var show_lines: bool = true
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seconds="):
			seconds = int(a.get_slice("=", 1))
		elif a.begins_with("--every="):
			every = maxi(int(a.get_slice("=", 1)), 1)
		elif a == "--contacts":
			show_contacts = true
		elif a == "--quiet":
			show_lines = false
	var scene: PackedScene = load("res://scenes/world/main_test_world.tscn")
	var w = scene.instantiate()
	get_root().add_child(w)
	await process_frame
	var dt: DamageTrafficCoordinator = w.get_damage_traffic()
	print("settings=", dt.settings.to_dictionary(), " build_usec=", dt._build_usec, " parked=", dt.parked.get_debug_state()["count"], " rejected=", dt.parked.rejected_slots)
	for sec in range(1, seconds + 1):
		for i in range(60):
			await physics_frame
		if sec % every != 0:
			continue
		var d: Dictionary = dt.get_debug_state()
		var tr_d: Dictionary = d["traffic"]
		print("t=", sec, " n=", tr_d["count"], " ped=", d["pedestrians"]["count"], " ai_ms=%.2f" % (tr_d["ai_usec_avg"] / 1000.0), " acc=", d["accidents"])
		if show_lines:
			for v in tr_d["vehicles"]:
				print("   %s %s %s %.0f gap%.0f err%.1f st%.0f" % [v["id"], v["state"], v["lane"], v["speed_kmh"], v["leader_gap_m"], v["lateral_error_m"], v["stuck_sec"]])
			var ps := []
			for p in d["pedestrians"]["pedestrians"]:
				ps.append("%s:%s(%.0f,%.0f)hp%d" % [p["id"], p["state"], p["position"].x, p["position"].z, p["hp"]])
			print("   peds ", ps)
		if show_contacts:
			print("   minor by class ", dt.accidents.get_minor_contact_counts_by_class())
			for e in dt.accidents.get_minor_contact_summary(8, 600):
				var pt: Vector3 = e.get("last_point", Vector3.ZERO)
				var nm: Vector3 = e.get("last_normal", Vector3.ZERO)
				print("   C %s(%s)~%s(%s,%s) %s rep=%d rest=%d frames=%d streak=%d close=%.2f imp=%.0f dv=%.2f rel=%.2f self=%.2f p=(%.1f,%.2f,%.1f) n=(%.2f,%.2f,%.2f)" % [
					e["a"], e["a_cat"], e["b"], e["b_cat"], e["b_kind"], e["class"], e["reports"], e.get("resting_windows", 0), e["frames_contact"], e["max_streak_frames"],
					e["max_closing"], e["max_impulse"], e["max_dv"], e.get("rel_speed", 0.0), e.get("self_speed", 0.0), pt.x, pt.y, pt.z, nm.x, nm.y, nm.z])
	print("intersections=", dt.traffic.ic.get_debug_state())
	quit()
