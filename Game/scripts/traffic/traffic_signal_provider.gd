class_name TrafficSignalProvider
extends RefCounted
## 信号状態の共通インターフェース（TRAFFIC_SYSTEM.md §5.3）。
## 既定は「信号なし」。将来の信号機・時間帯制御はこのクラスを継承して get_state() を差し替える。
## AIDriver / IntersectionController / 歩行者 NPC は信号機の実装を知らずにこの状態だけを見る。

enum State { NONE, GREEN, YELLOW, RED }


## junction_id の交差点へ from_lane_id から進入する車両に対する現在の灯火。
func get_state(_junction_id: String, _from_lane_id: int) -> int:
	return State.NONE


## 歩行者が crosswalk_edge（歩行経路エッジ番号）を渡ってよいか。信号なしなら常に true（安全確認は歩行者側）。
func pedestrian_may_cross(_crosswalk_edge: int) -> bool:
	return true


static func state_name(s: int) -> String:
	match s:
		State.GREEN:
			return "GREEN"
		State.YELLOW:
			return "YELLOW"
		State.RED:
			return "RED"
	return "NONE"
