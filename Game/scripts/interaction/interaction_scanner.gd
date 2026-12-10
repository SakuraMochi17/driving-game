class_name InteractionScanner
extends RefCounted
## 徒歩中のインタラクション対象選定（Phase 9-D）
## - 距離（水平・高低差）、視線方向、遮蔽物（壁越し不可）、利用可能状態、priority から最適 1 件を選ぶ。
## - 表示のちらつきを防ぐため、選定にヒステリシス（保持時の距離・角度の余裕、切替の点差・継続時間）を持たせる。
## - 操作実行時（try_interact）は保持条件で再検証し、範囲外・壁越しの操作を拒否する。

const MAX_HEIGHT_DIFF_M := 2.0
## 選定開始の視野（カメラ前方から ±75°）・保持の視野（±85°）
const ENTER_MIN_DOT := 0.26
const KEEP_MIN_DOT := 0.09
## 至近距離では視線方向を問わない
const CLOSE_RANGE_M := 1.0
## 保持時の距離余裕（境界での点滅防止）
const KEEP_DISTANCE_MARGIN_M := 0.35
## 別対象へ切り替える条件：スコア差と継続時間
const SWITCH_SCORE_MARGIN := 0.5
const SWITCH_DELAY_SEC := 0.15
const OCCLUSION_MASK := 3

var _focused: InteractableTarget = null
var _pending: InteractableTarget = null
var _pending_time: float = 0.0
var _focus_change_count: int = 0


func get_focused_target() -> InteractableTarget:
	if _focused != null and not is_instance_valid(_focused):
		_focused = null
	return _focused


func get_focus_change_count() -> int:
	return _focus_change_count


func clear_focus() -> void:
	if _focused != null:
		_focus_change_count += 1
	_focused = null
	_pending = null
	_pending_time = 0.0


## actor: 徒歩プレイヤー（足元位置）、eye_pos: 視点高さ、view_forward: カメラ前方
func update(delta: float, actor: Node3D, eye_pos: Vector3, view_forward: Vector3, exclude: Array[RID] = []) -> InteractableTarget:
	if actor == null or not actor.is_inside_tree():
		clear_focus()
		return null
	var space: PhysicsDirectSpaceState3D = actor.get_world_3d().direct_space_state
	var best: InteractableTarget = null
	var best_score: float = INF
	for node in actor.get_tree().get_nodes_in_group(InteractableTarget.GROUP_NAME):
		var target := node as InteractableTarget
		if target == null or not target.is_inside_tree():
			continue
		var ev: Dictionary = evaluate(target, actor, eye_pos, view_forward, space, exclude, false)
		if bool(ev["valid"]) and float(ev["score"]) < best_score:
			best_score = float(ev["score"])
			best = target

	var current: InteractableTarget = get_focused_target()
	if current != null:
		var cur_ev: Dictionary = evaluate(current, actor, eye_pos, view_forward, space, exclude, true)
		if not bool(cur_ev["valid"]):
			_set_focus(best)
		elif best != null and best != current and best_score < float(cur_ev["score"]) - SWITCH_SCORE_MARGIN:
			if _pending == best:
				_pending_time += maxf(delta, 0.0)
			else:
				_pending = best
				_pending_time = maxf(delta, 0.0)
			if _pending_time >= SWITCH_DELAY_SEC:
				_set_focus(best)
		else:
			_pending = null
			_pending_time = 0.0
	else:
		_set_focus(best)
	return _focused


## 押下時の最終検証（保持条件）。範囲外・遮蔽・利用不可なら ok=false。
func validate_focused(actor: Node3D, eye_pos: Vector3, view_forward: Vector3, exclude: Array[RID] = []) -> Dictionary:
	var target: InteractableTarget = get_focused_target()
	if target == null or actor == null or not actor.is_inside_tree():
		return {"ok": false, "reason": "no_target"}
	var space: PhysicsDirectSpaceState3D = actor.get_world_3d().direct_space_state
	var ev: Dictionary = evaluate(target, actor, eye_pos, view_forward, space, exclude, true)
	if not bool(ev["valid"]):
		return {"ok": false, "reason": str(ev["reason"]), "target": target}
	return {"ok": true, "target": target}


## {"valid": bool, "score": float, "distance_m": float, "reason": String}
func evaluate(
	target: InteractableTarget,
	actor: Node3D,
	eye_pos: Vector3,
	view_forward: Vector3,
	space: PhysicsDirectSpaceState3D,
	exclude: Array[RID],
	keep: bool
) -> Dictionary:
	if target == null or not is_instance_valid(target) or not target.is_inside_tree():
		return {"valid": false, "score": INF, "distance_m": INF, "reason": "missing"}
	if not target.enabled:
		return {"valid": false, "score": INF, "distance_m": INF, "reason": "disabled"}
	var tpos: Vector3 = target.global_position
	var apos: Vector3 = actor.global_position
	if absf(tpos.y - apos.y) > MAX_HEIGHT_DIFF_M:
		return {"valid": false, "score": INF, "distance_m": INF, "reason": "height"}
	var to_t := Vector3(tpos.x - apos.x, 0.0, tpos.z - apos.z)
	var dist: float = to_t.length()
	var limit: float = target.max_distance_m + (KEEP_DISTANCE_MARGIN_M if keep else 0.0)
	if dist > limit:
		return {"valid": false, "score": INF, "distance_m": dist, "reason": "out_of_range"}
	var fwd := Vector3(view_forward.x, 0.0, view_forward.z)
	var dot: float = 1.0
	if dist > CLOSE_RANGE_M and fwd.length() > 0.001:
		dot = fwd.normalized().dot(to_t / dist)
		if dot < (KEEP_MIN_DOT if keep else ENTER_MIN_DOT):
			return {"valid": false, "score": INF, "distance_m": dist, "reason": "not_facing"}
	if target.requires_line_of_sight and space != null:
		var ray := PhysicsRayQueryParameters3D.create(eye_pos, target.get_aim_position())
		ray.collision_mask = OCCLUSION_MASK
		ray.exclude = exclude
		var hit: Dictionary = space.intersect_ray(ray)
		if not hit.is_empty() and not target.owns_collider(hit.get("collider")):
			return {"valid": false, "score": INF, "distance_m": dist, "reason": "occluded"}
	var score: float = dist + (1.0 - dot) * 1.5 - float(target.priority) * 0.75
	return {"valid": true, "score": score, "distance_m": dist, "reason": ""}


func _set_focus(target: InteractableTarget) -> void:
	if target != _focused:
		_focus_change_count += 1
	_focused = target
	_pending = null
	_pending_time = 0.0
