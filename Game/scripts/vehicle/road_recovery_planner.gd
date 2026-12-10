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
##
## Phase 9-E 最終補修（実機: 復帰地点に他車がいて衝突）: 静的な干渉検査（車体寸法ちょうど）に加え、
## すべての候補（最寄り・代替・最後の安全地点・初期スポーン）で「交通の安全検査」を行う。
##   - 占有: 走行車両・駐車車両・事故車（AIVehicle、レイヤー 2）と歩行者（レイヤー 5）が、
##     自車の最大寸法＋前後 1.0 m・左右 0.5 m の余裕の範囲にいないこと
##   - 接近: 動いている車両・歩行者を等速で 3.0 秒先まで予測し、その間に復帰位置の余裕範囲へ入らないこと（進行方向を考慮）
## どの候補も安全でなければテレポートせず ok = false（理由を通知）。候補の探索半径・候補数は変えていない。
## 計画（物理クエリ）とテレポートは同じ関数呼び出し内で行うため、選択から移動までの時間差はない。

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

## 交通の安全検査の対象グループ（AIVehicle・PedestrianNPC が登録する）
const HAZARD_GROUP := "recovery_hazards"
## 占有検査のマスク: レイヤー 2 VehicleBody（AI 車両・駐車車両・事故車）/ レイヤー 5 歩行者。
## 徒歩プレイヤー（レイヤー 3）は含めない（R は運転中だけ有効で、そのとき徒歩の体は衝突しない。
## 徒歩で車の横に立っている状態を「占有」とみなすと、自車が不要に遠くへ移る）
const DYNAMIC_MASK: int = 2 | 16
## 自車の最大寸法（旧物理の車体 1.68 × 3.95、統合物理 1.69 × 3.70 の大きい方）＋余裕
const BODY_HALF_WIDTH_M := 0.85
const BODY_HALF_LENGTH_M := 1.98
const SIDE_MARGIN_M := 0.5
const END_MARGIN_M := 1.0
## 占有検査の高さ: 路面 +0.15〜+1.75 m（路面・縁石は含めず、AI 車体の下端 0.30 m と歩行者を含む）
const OCCUPANCY_BOTTOM_M := 0.15
const OCCUPANCY_TOP_M := 1.75
## 接近予測: 等速 3.0 秒先まで 0.25 秒刻み（AI は 3 秒あれば通常の減速で止まれる）
const APPROACH_HORIZON_SEC := 3.0
const APPROACH_STEP_SEC := 0.25
const APPROACH_MIN_SPEED_MPS := 0.5
## 相手車の半幅・半長（AI 車体 1.69 × 3.7）を足した予測時の範囲
const APPROACH_HALF_WIDTH_M := BODY_HALF_WIDTH_M + 0.85 + SIDE_MARGIN_M
const APPROACH_HALF_LENGTH_M := BODY_HALF_LENGTH_M + 1.85 + END_MARGIN_M
## これより遠い移動体は予測しない（3 秒 × 約 20 m/s）
const APPROACH_SCAN_RADIUS_M := 70.0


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
	is_clear: Callable,
	traffic_reason: Callable = Callable()
) -> Dictionary:
	var result: Dictionary = {
		"ok": true,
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
			var tr_reason: String = _traffic_reason(traffic_reason, xform)
			if tr_reason != "":
				rejected.append("%s:%s" % [seg_name, tr_reason])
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
		var cp_traffic: String = _traffic_reason(traffic_reason, cp) if cp_on_road else ""
		if cp_on_road and bool(is_clear.call(cp)) and cp_traffic == "":
			result["xform"] = cp
			result["source"] = "checkpoint"
			result["reason_key"] = "FEEDBACK_ROAD_RECOVERY_DONE"
			result["message"] = "Recovered to safe road"
			result["rejected"] = rejected
			result["distance_m"] = Vector2(cp.origin.x - vehicle_pos.x, cp.origin.z - vehicle_pos.z).length()
			return result
		rejected.append("checkpoint:%s" % ("off_road" if not cp_on_road else (cp_traffic if cp_traffic != "" else "blocked")))

	# 最終フォールバック（初期スポーン）でも安全検査を省略しない
	var sp: Transform3D = make_safe.call(spawn_xform)
	var sp_reason: String = "" if bool(is_clear.call(sp)) else "blocked"
	if sp_reason == "":
		sp_reason = _traffic_reason(traffic_reason, sp)
	result["rejected"] = rejected
	if sp_reason != "":
		rejected.append("spawn:%s" % sp_reason)
		result["ok"] = false
		result["source"] = "none"
		result["reason_key"] = "FEEDBACK_ROAD_RECOVERY_NO_SAFE_SPOT"
		result["message"] = "No safe recovery spot (traffic in the way)"
		return result
	result["xform"] = sp
	result["distance_m"] = Vector2(sp.origin.x - vehicle_pos.x, sp.origin.z - vehicle_pos.z).length()
	return result


static func _traffic_reason(cb: Callable, xform: Transform3D) -> String:
	return str(cb.call(xform)) if cb.is_valid() else ""


## 交通の安全検査。空文字 = 安全、"occupied" = 余裕範囲に車両・人がいる、"approaching" = 3 秒以内に入ってくる
static func traffic_block_reason(space_state: PhysicsDirectSpaceState3D, xform: Transform3D, exclude: Array[RID], movers: Array) -> String:
	if space_state == null:
		return ""
	var shape := BoxShape3D.new()
	shape.size = Vector3((BODY_HALF_WIDTH_M + SIDE_MARGIN_M) * 2.0, OCCUPANCY_TOP_M - OCCUPANCY_BOTTOM_M, (BODY_HALF_LENGTH_M + END_MARGIN_M) * 2.0)
	var level := Basis(Vector3.UP, atan2(xform.basis.z.x, xform.basis.z.z))
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = DYNAMIC_MASK
	query.transform = Transform3D(level, xform.origin + Vector3.UP * (OCCUPANCY_BOTTOM_M + OCCUPANCY_TOP_M) * 0.5)
	query.exclude = exclude
	if not space_state.intersect_shape(query, 1).is_empty():
		return "occupied"
	var inv: Transform3D = Transform3D(level, xform.origin).affine_inverse()
	for m in movers:
		var body := m as CollisionObject3D
		if body == null or not is_instance_valid(body) or not body.is_inside_tree() or body.get_rid() in exclude:
			continue
		var v: Vector3 = Vector3.ZERO
		if body is RigidBody3D:
			v = (body as RigidBody3D).linear_velocity
		elif body is CharacterBody3D:
			v = (body as CharacterBody3D).velocity
		v.y = 0.0
		if v.length() < APPROACH_MIN_SPEED_MPS:
			continue
		var p: Vector3 = body.global_position
		if Vector2(p.x - xform.origin.x, p.z - xform.origin.z).length() > APPROACH_SCAN_RADIUS_M:
			continue
		var t: float = 0.0
		while t <= APPROACH_HORIZON_SEC + 0.001:
			var q: Vector3 = inv * (p + v * t)
			if absf(q.x) < APPROACH_HALF_WIDTH_M and absf(q.z) < APPROACH_HALF_LENGTH_M:
				return "approaching"
			t += APPROACH_STEP_SEC
	return ""
