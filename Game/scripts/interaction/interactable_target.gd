class_name InteractableTarget
extends Node3D
## 汎用インタラクション対象（Phase 9-D）
## - 施設・設備など「徒歩で近づいて F / Pad A で操作する」もの共通のコンポーネント。
## - ノード位置がインタラクション位置（地面高さ）。視線・遮蔽判定は aim_height_m の高さを狙う。
## - 実際の処理は interacted シグナルまたは execute_interact() の戻り値で呼出側（WorldManager）が行う。

const GROUP_NAME := "interactable"

signal interacted(target: InteractableTarget, actor: Node)

@export var target_id: String = ""
@export var target_type: String = ""
@export var display_name_key: String = ""
## プロンプトの動作ラベル（例: INTERACT_ACTION_INFO = 「調べる」）
@export var action_key: String = "INTERACT_ACTION_INFO"
@export var priority: int = 0
@export var max_distance_m: float = 3.0
@export var requires_line_of_sight: bool = true
@export var aim_height_m: float = 1.1
@export var enabled: bool = true

## 呼出側が自由に使う付帯情報（例: {"facility_id": "..."}）
var payload: Dictionary = {}
## 利用可否を返す Callable（actor: Node -> Dictionary{"ok": bool, "reason_key": String}）。未設定なら常に可。
var availability_checker: Callable = Callable()
## 遮蔽判定で無視するコリジョン（施設自身の建物など）
var _owned_collider_ids: Array[int] = []


func _ready() -> void:
	add_to_group(GROUP_NAME)


func add_owned_collider(body: CollisionObject3D) -> void:
	if body != null:
		_owned_collider_ids.append(body.get_instance_id())


func owns_collider(collider: Object) -> bool:
	return collider != null and _owned_collider_ids.has(collider.get_instance_id())


func get_aim_position() -> Vector3:
	return global_position + Vector3.UP * aim_height_m


func can_interact(actor: Node) -> Dictionary:
	if not enabled:
		return {"ok": false, "reason_key": "INTERACT_REASON_DISABLED"}
	if availability_checker.is_valid():
		var res: Variant = availability_checker.call(actor)
		if res is Dictionary:
			return res
	return {"ok": true, "reason_key": ""}


func get_prompt_info(actor: Node) -> Dictionary:
	var avail: Dictionary = can_interact(actor)
	return {
		"target_id": target_id,
		"title_key": display_name_key,
		"action_key": action_key,
		"available": bool(avail.get("ok", false)),
		"reason_key": str(avail.get("reason_key", "")),
	}


func execute_interact(actor: Node) -> Dictionary:
	var avail: Dictionary = can_interact(actor)
	if not bool(avail.get("ok", false)):
		return {"ok": false, "target_id": target_id, "reason_key": str(avail.get("reason_key", ""))}
	interacted.emit(self, actor)
	return {"ok": true, "target_id": target_id, "target_type": target_type, "payload": payload}
