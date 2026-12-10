class_name HumanHealth
extends RefCounted
## 人体の HP（0〜100）と負傷段階。プレイヤーと歩行者 NPC で共通に使う。
## HP と段階は常に stage_for_hp() で導出し、別々に保持しない（矛盾防止）。
## ダメージ式は DAMAGE_SYSTEM.md §2.4 の暫定パラメータ。

signal health_changed(hp: int, stage: int, prev_hp: int, prev_stage: int, reason: String)
signal became_incapacitated(cause: Dictionary)

enum InjuryStage { HEALTHY, LIGHT, MODERATE, SEVERE, INCAPACITATED }

const MAX_HP: int = 100
const LIGHT_MIN_HP: int = 70
const MODERATE_MIN_HP: int = 30
const SEVERE_MIN_HP: int = 1
## 軽傷の自然回復: ゲーム内 15 分（900 ゲーム秒）で 1 HP。
const REGEN_GAME_SEC_PER_HP: float = 900.0

## 乗車中衝突: v_eff = max(Δv, 0.7·v_close) [m/s]、シートベルト着用扱いの安全閾値 4.2 m/s。
const MOUNT_SAFE_MPS: float = 4.2
const MOUNT_MAX_DAMAGE: int = 85
## 徒歩・歩行者と車両の接触: 相対接近速度 2.5 m/s 以上で負傷。
const PEDESTRIAN_SAFE_MPS: float = 2.5
## 落下: 着地直前の下向き速度 5.0 m/s 以上で負傷（0.40 m ジャンプの着地は約 2.8 m/s）。
const FALL_SAFE_MPS: float = 5.0

var hp: int = MAX_HP
var regen_accumulator_game_sec: float = 0.0
var last_damage_cause: Dictionary = {}
var incapacitated_cause: Dictionary = {}


static func stage_for_hp(value: int) -> int:
	if value >= MAX_HP:
		return InjuryStage.HEALTHY
	if value >= LIGHT_MIN_HP:
		return InjuryStage.LIGHT
	if value >= MODERATE_MIN_HP:
		return InjuryStage.MODERATE
	if value >= SEVERE_MIN_HP:
		return InjuryStage.SEVERE
	return InjuryStage.INCAPACITATED


static func stage_name(stage: int) -> String:
	match stage:
		InjuryStage.HEALTHY:
			return "HEALTHY"
		InjuryStage.LIGHT:
			return "LIGHT"
		InjuryStage.MODERATE:
			return "MODERATE"
		InjuryStage.SEVERE:
			return "SEVERE"
	return "INCAPACITATED"


static func stage_label_key(stage: int) -> String:
	return "INJURY_STAGE_" + stage_name(stage)


static func compute_mount_damage(v_eff_mps: float) -> int:
	if not is_finite(v_eff_mps) or v_eff_mps <= MOUNT_SAFE_MPS:
		return 0
	return roundi(clampf(pow(v_eff_mps - MOUNT_SAFE_MPS, 1.45) * 1.9, 0.0, float(MOUNT_MAX_DAMAGE)))


static func compute_rollover_damage(speed_mps: float) -> int:
	var extra: float = clampf((speed_mps if is_finite(speed_mps) else 0.0) * 1.6, 0.0, 23.0)
	return 12 + roundi(extra)


static func compute_pedestrian_damage(v_rel_mps: float) -> int:
	if not is_finite(v_rel_mps) or v_rel_mps < PEDESTRIAN_SAFE_MPS:
		return 0
	return roundi(clampf(pow(v_rel_mps - PEDESTRIAN_SAFE_MPS, 1.35) * 4.2, 2.0, 100.0))


static func compute_fall_damage(v_fall_mps: float) -> int:
	if not is_finite(v_fall_mps) or v_fall_mps < FALL_SAFE_MPS:
		return 0
	return roundi(clampf(pow(v_fall_mps - FALL_SAFE_MPS, 1.5) * 3.5, 1.0, 100.0))


func get_stage() -> int:
	return stage_for_hp(hp)


func is_incapacitated() -> bool:
	return hp <= 0


func apply_damage(amount: int, cause: Dictionary = {}) -> int:
	if amount <= 0 or hp <= 0:
		return 0
	var prev_hp: int = hp
	var prev_stage: int = get_stage()
	hp = clampi(hp - amount, 0, MAX_HP)
	last_damage_cause = cause.duplicate()
	if get_stage() != InjuryStage.LIGHT:
		regen_accumulator_game_sec = 0.0
	health_changed.emit(hp, get_stage(), prev_hp, prev_stage, String(cause.get("reason", "damage")))
	if hp <= 0 and prev_hp > 0:
		incapacitated_cause = cause.duplicate()
		became_incapacitated.emit(incapacitated_cause)
	return prev_hp - hp


## 回復は理由付きでのみ行う（通常プレイの無料回復は Phase 9-F の治療・休息と自然回復だけ）。
func set_hp(value: int, reason: String) -> void:
	var prev_hp: int = hp
	var prev_stage: int = get_stage()
	hp = clampi(value, 0, MAX_HP)
	if hp > 0:
		incapacitated_cause = {}
	if get_stage() != InjuryStage.LIGHT:
		regen_accumulator_game_sec = 0.0
	if hp != prev_hp:
		health_changed.emit(hp, get_stage(), prev_hp, prev_stage, reason)
	if hp <= 0 and prev_hp > 0:
		incapacitated_cause = {"reason": reason}
		became_incapacitated.emit(incapacitated_cause)


## ゲーム内経過秒による自然回復（軽傷のみ）。中傷・重傷・行動不能は回復しない。
func advance_natural_regen(game_sec: float) -> int:
	if not is_finite(game_sec) or game_sec <= 0.0:
		return 0
	if get_stage() != InjuryStage.LIGHT:
		regen_accumulator_game_sec = 0.0
		return 0
	regen_accumulator_game_sec += game_sec
	var gained: int = 0
	while regen_accumulator_game_sec >= REGEN_GAME_SEC_PER_HP and hp < MAX_HP and get_stage() == InjuryStage.LIGHT:
		regen_accumulator_game_sec -= REGEN_GAME_SEC_PER_HP
		gained += 1
		var prev_hp: int = hp
		var prev_stage: int = get_stage()
		hp += 1
		health_changed.emit(hp, get_stage(), prev_hp, prev_stage, "natural_regen")
	if hp >= MAX_HP:
		regen_accumulator_game_sec = 0.0
	return gained


## Phase 9-G のスキーマ v2 で保存するための状態（今回は保存しない）。
func export_state() -> Dictionary:
	return {"hp": hp, "regen_accumulator_game_sec": regen_accumulator_game_sec}


func restore_state(data: Dictionary) -> void:
	hp = clampi(int(data.get("hp", MAX_HP)), 0, MAX_HP)
	var acc: float = float(data.get("regen_accumulator_game_sec", 0.0))
	regen_accumulator_game_sec = clampf(acc if is_finite(acc) else 0.0, 0.0, REGEN_GAME_SEC_PER_HP)
	if get_stage() != InjuryStage.LIGHT:
		regen_accumulator_game_sec = 0.0
