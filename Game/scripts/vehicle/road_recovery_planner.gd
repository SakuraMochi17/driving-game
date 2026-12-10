class_name RoadRecoveryPlanner
extends RefCounted
## 道路復帰（R）の復帰先を決める（統合物理・旧物理の両コントローラ共通、Phase 9-D 最終補修）
##
## 優先順位:
##   1. 現在地付近の道路区間上の候補（車両中心に最も近い区間上の点＋その前後の近傍点）を距離順に検査
##   2. 近隣に安全な候補が無い場合は最後の安全地点（走行中に記録したチェックポイント）
##   3. それも無効な場合のみ初期スポーン
## 各候補は既存の車線整列（左側通行・進行方向）・接地計算・車体干渉検査をそのまま使って検証する。
## 道路検索は TestWorldBuilder の空間グリッドで半径内の区間だけを対象にする（全道路の走査はしない）。

## 探索半径: 現行 500 m 四方マップで南北道路・東西幹線・東ループ・坂道コースに囲まれた区画の最大離隔は約 50 m
const SEARCH_RADIUS_M := 60.0
## 検査する候補の上限（1 候補 = 下向きレイ 5 本＋箱クエリ 1 回）
const MAX_CANDIDATES_CHECKED := 12
## 区間上の最寄り点に加えて試す前後の近傍点（最寄り点が塞がれている場合の周辺候補）
const ALONG_ROAD_OFFSETS_M: Array[float] = [0.0, 8.0, -8.0, 16.0, -16.0]
## 車両と道路の高低差の上限（坂道の上段/下段・将来の立体交差への誤復帰防止）
const MAX_HEIGHT_DIFF_M := 3.0
## 復帰先として許す道路の勾配（現行の坂道コースは約 5.7°）
const MAX_ROAD_SLOPE_DEG := 10.0
## 接地計算後の高さが道路面から離れすぎた候補（別の構造物上など）は除外
const MAX_GROUND_MISMATCH_M := 0.6


## build_lane(road_center, road_forward, road_y, preferred_forward, lane_count, road_width) -> Transform3D
## make_safe(base_xform) -> Transform3D（接地・水平化）、is_clear(xform) -> bool（車体と障害物の重複なし）
static func plan(
	world_builder: Object,
	vehicle_pos: Vector3,
	vehicle_forward: Vector3,
	has_checkpoint: bool,
	checkpoint_xform: Transform3D,
	spawn_xform: Transform3D,
	build_lane: Callable,
	make_safe: Callable,
	is_clear: Callable
) -> Dictionary:
	var result: Dictionary = {
		"xform": Transform3D.IDENTITY,
		"source": "spawn",
		"reason_key": "FEEDBACK_SPAWN_RESET_DONE",
		"message": "Reset to initial spawn",
		"distance_m": 0.0,
		"segment_name": "",
		"candidates_found": 0,
		"candidates_checked": 0,
		"rejected": [],
	}
	var rejected: Array[String] = []
	if world_builder != null and world_builder.has_method("find_recovery_candidates"):
		var cands: Array = world_builder.call("find_recovery_candidates", vehicle_pos, vehicle_forward, SEARCH_RADIUS_M, MAX_HEIGHT_DIFF_M, ALONG_ROAD_OFFSETS_M)
		result["candidates_found"] = cands.size()
		var checked: int = 0
		for c in cands:
			if checked >= MAX_CANDIDATES_CHECKED:
				break
			checked += 1
			var cand: Dictionary = c
			var seg_name: String = str(cand.get("segment_name", ""))
			if float(cand.get("slope_deg", 0.0)) > MAX_ROAD_SLOPE_DEG:
				rejected.append("%s:steep" % seg_name)
				continue
			var base: Transform3D = build_lane.call(
				cand["road_center"], cand["road_forward"], float(cand["road_y"]), vehicle_forward,
				int(cand.get("lane_count", 2)), float(cand.get("road_width", 10.0)))
			var xform: Transform3D = make_safe.call(base)
			if not bool(world_builder.call("is_on_road", xform.origin)):
				rejected.append("%s:off_road" % seg_name)
				continue
			if absf(xform.origin.y - float(cand["road_y"])) > MAX_GROUND_MISMATCH_M:
				rejected.append("%s:ground_mismatch" % seg_name)
				continue
			if not bool(is_clear.call(xform)):
				rejected.append("%s:blocked" % seg_name)
				continue
			result["xform"] = xform
			result["source"] = "nearest"
			result["reason_key"] = "FEEDBACK_ROAD_RECOVERY_FALLBACK_NEAREST"
			result["message"] = "Recovered to nearest safe road"
			result["segment_name"] = seg_name
			result["candidates_checked"] = checked
			result["rejected"] = rejected
			result["distance_m"] = Vector2(xform.origin.x - vehicle_pos.x, xform.origin.z - vehicle_pos.z).length()
			return result
		result["candidates_checked"] = checked

	if has_checkpoint:
		var cp: Transform3D = make_safe.call(checkpoint_xform)
		var cp_on_road: bool = world_builder == null or bool(world_builder.call("is_on_road", cp.origin))
		if cp_on_road and bool(is_clear.call(cp)):
			result["xform"] = cp
			result["source"] = "checkpoint"
			result["reason_key"] = "FEEDBACK_ROAD_RECOVERY_DONE"
			result["message"] = "Recovered to safe road"
			result["rejected"] = rejected
			result["distance_m"] = Vector2(cp.origin.x - vehicle_pos.x, cp.origin.z - vehicle_pos.z).length()
			return result
		rejected.append("checkpoint:%s" % ("blocked" if cp_on_road else "off_road"))

	var sp: Transform3D = make_safe.call(spawn_xform)
	result["xform"] = sp
	result["rejected"] = rejected
	result["distance_m"] = Vector2(sp.origin.x - vehicle_pos.x, sp.origin.z - vehicle_pos.z).length()
	return result
