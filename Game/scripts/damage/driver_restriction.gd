class_name DriverRestriction
extends RefCounted
## 運転者の負傷による運転制限（DAMAGE_SYSTEM.md §2.2 / §2.3）。新旧物理の両コントローラで共通に使う。
## SAFE_STOP: 走行中に重傷化 → 操舵・ブレーキ・PB は有効、アクセルは 10 km/h 超で 0・以下で最大 0.20
## LOCKED:    重傷で停車済み → 発進・P 解除・エンジン始動を禁止（操舵・ブレーキは有効）
## INCAPACITATED: HP 0 → 通常操作を停止し、自動でフルブレーキ・舵中立にして安全に停止させる

const NONE: int = 0
const SAFE_STOP: int = 1
const LOCKED: int = 2
const INCAPACITATED: int = 3

const SAFE_STOP_FULL_CUT_KMH: float = 10.0
const SAFE_STOP_MAX_THROTTLE: float = 0.20


static func level_name(level: int) -> String:
	match level:
		SAFE_STOP:
			return "SAFE_STOP"
		LOCKED:
			return "LOCKED"
		INCAPACITATED:
			return "INCAPACITATED"
	return "NONE"


static func apply_to_input(input_state: VehicleInputState, level: int, speed_kmh: float) -> void:
	if input_state == null or level <= NONE:
		return
	match level:
		SAFE_STOP:
			if speed_kmh > SAFE_STOP_FULL_CUT_KMH:
				input_state.throttle = 0.0
			else:
				input_state.throttle = minf(input_state.throttle, SAFE_STOP_MAX_THROTTLE)
		LOCKED:
			input_state.throttle = 0.0
		INCAPACITATED:
			input_state.throttle = 0.0
			input_state.foot_brake = 1.0
			input_state.steer = 0.0


static func blocks_engine_start(level: int) -> bool:
	return level >= LOCKED


static func blocks_leaving_park(level: int) -> bool:
	return level >= LOCKED
