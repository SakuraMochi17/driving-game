class_name RenderLayers
extends RefCounted
## 描画レイヤー（VisualInstance3D.layers / Camera3D.cull_mask）の用途を一元管理する（Phase 9-E 最終補修）。
## 用途は Docs/TECHNICAL_DESIGN.md「描画レイヤー」に記録している。
##
##   レイヤー 1 (値 1) COMMON          : すべてのカメラで描画する（世界・他車・NPC・自車の車体と内装など）
##   レイヤー 2 (値 2) OWN_CABIN_HIDDEN: 自車のうち運転席カメラから隠す部品（自車のガラス）
##   レイヤー 3 (値 4) OWN_HEAD_HIDDEN : 自分（プレイヤー）のうち徒歩一人称カメラから隠す部品（頭部）
##
## 「自分を隠す」仕組みは、所有者が自分の部品だけを 2 / 3 へ移すことで実現する。
## モデル側は隠したい部品にメタデータ SELF_HIDDEN_META = true を付けるだけでよく（Blender 製モデルも同様）、
## 既定ではすべて COMMON に置くため、同じモデルを使う他の個体（歩行者 NPC・AI 車両）は常に描画される。

const COMMON: int = 1
const OWN_CABIN_HIDDEN: int = 2
const OWN_HEAD_HIDDEN: int = 4

const LAYER_NUM_COMMON: int = 1
const LAYER_NUM_OWN_CABIN_HIDDEN: int = 2
const LAYER_NUM_OWN_HEAD_HIDDEN: int = 3

const SELF_HIDDEN_META: StringName = &"render_self_hidden"


## 部品に「所有者の視点で隠す」印を付ける
static func mark_self_hidden(node: Node) -> void:
	if node != null:
		node.set_meta(SELF_HIDDEN_META, true)


## root 以下の印付き部品を、enabled なら hidden_layer、そうでなければ COMMON に置く。移した部品数を返す
static func apply_self_hidden(root: Node, enabled: bool, hidden_layer: int) -> int:
	if root == null:
		return 0
	var n: int = 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is VisualInstance3D and bool(cur.get_meta(SELF_HIDDEN_META, false)):
			(cur as VisualInstance3D).layers = hidden_layer if enabled else COMMON
			n += 1
		for c in cur.get_children():
			stack.append(c)
	return n


## 各カメラの描画マスク
static func configure_driver_camera(cam: Camera3D) -> void:
	_apply_mask(cam, true, false, true)


static func configure_walk_first_person_camera(cam: Camera3D) -> void:
	_apply_mask(cam, true, true, false)


static func configure_full_camera(cam: Camera3D) -> void:
	_apply_mask(cam, true, true, true)


static func _apply_mask(cam: Camera3D, common: bool, cabin: bool, head: bool) -> void:
	if cam == null:
		return
	cam.set_cull_mask_value(LAYER_NUM_COMMON, common)
	cam.set_cull_mask_value(LAYER_NUM_OWN_CABIN_HIDDEN, cabin)
	cam.set_cull_mask_value(LAYER_NUM_OWN_HEAD_HIDDEN, head)
