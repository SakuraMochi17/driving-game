class_name VehicleConditionSummary
extends RefCounted
## 車両の「総合状態」（HUD ゲージ用、Phase 9-E 実機フィードバック補修）。
## 部位別損傷（VehicleDamageState）を唯一の正本とし、ここでは毎回そこから導出するだけで値を保持しない（独立した車両 HP は持たない）。
## 算出方法（DAMAGE_SYSTEM.md §6）:
##   1. 部位の重み付き平均: エンジン 20 / 駆動系 15 / ボディ 15 / ブレーキ 12 / タイヤ 12（4 輪平均、パンク輪は 0）
##      / ステアリング 10 / サスペンション 10 / 灯火 6（全灯火の平均）
##   2. 走行不能（エンジン・駆動系停止、ボディ大破、2 輪以上パンク）なら上限 20%
##   3. 段階: 良好 ≥85 / 軽損 ≥60 / 損傷 ≥30 / 重損 <30 / 走行不能
## 総合値が高くても、パンク・重大部位故障・灯火故障は warnings として別に出す（平均で隠れないように）。

const WEIGHTS: Dictionary = {
	"engine": 0.20, "drivetrain": 0.15, "body": 0.15, "brakes": 0.12,
	"tires": 0.12, "steering": 0.10, "suspension": 0.10, "lights": 0.06,
}
const UNDRIVABLE_CAP_PCT: float = 20.0
const GOOD_MIN: float = 85.0
const MINOR_MIN: float = 60.0
const DAMAGED_MIN: float = 30.0
## この値未満の主要部位は「重大故障」として個別警告する
const CRITICAL_PART_BELOW: float = 40.0
const MAJOR_PARTS: Array[String] = ["engine", "drivetrain", "brakes", "steering", "suspension", "body"]

enum Grade { GOOD, MINOR, DAMAGED, SEVERE, UNDRIVABLE }


static func tire_average(st: VehicleDamageState) -> float:
	var sum: float = 0.0
	for i in range(VehicleDamageState.TIRE_COUNT):
		sum += 0.0 if st.tire_punctured[i] else clampf(st.tire_health[i], 0.0, 100.0)
	return sum / float(VehicleDamageState.TIRE_COUNT)


static func lights_average(st: VehicleDamageState) -> float:
	var keys: Array[String] = st.get_lamp_keys()
	if keys.is_empty():
		return 100.0
	var sum: float = 0.0
	for k in keys:
		sum += clampf(float(st.lights_health.get(k, 100.0)), 0.0, 100.0)
	return sum / float(keys.size())


static func compute(st: VehicleDamageState) -> Dictionary:
	if st == null:
		return {"percent": 100.0, "grade": Grade.GOOD, "warnings": [], "drivable": true}
	var parts: Dictionary = {
		"engine": st.engine_health, "drivetrain": st.drivetrain_health, "body": st.body_health,
		"brakes": st.brakes_health, "steering": st.steering_health, "suspension": st.suspension_health,
		"tires": tire_average(st), "lights": lights_average(st),
	}
	var total: float = 0.0
	for k in WEIGHTS.keys():
		total += float(WEIGHTS[k]) * clampf(float(parts[k]), 0.0, 100.0)
	var drivable: bool = st.is_drivable()
	if not drivable:
		total = minf(total, UNDRIVABLE_CAP_PCT)
	var grade: int = Grade.UNDRIVABLE
	if drivable:
		if total >= GOOD_MIN:
			grade = Grade.GOOD
		elif total >= MINOR_MIN:
			grade = Grade.MINOR
		elif total >= DAMAGED_MIN:
			grade = Grade.DAMAGED
		else:
			grade = Grade.SEVERE
	return {"percent": total, "grade": grade, "warnings": warnings(st), "drivable": drivable, "parts": parts}


## 個別警告（並び順 = 重要度順）。各要素 { key, arg, critical }
static func warnings(st: VehicleDamageState) -> Array:
	var out: Array = []
	if not st.is_drivable():
		out.append({"key": "HUD_VEHICLE_WARN_UNDRIVABLE", "arg": "", "critical": true})
	var flats: Array[int] = st.get_punctured_tires()
	for i in flats:
		out.append({"key": "HUD_VEHICLE_WARN_PUNCTURE", "arg": ["TIRE_FL", "TIRE_FR", "TIRE_RL", "TIRE_RR"][i], "critical": true})
	for part in MAJOR_PARTS:
		if st.get_part_health(part) < CRITICAL_PART_BELOW:
			out.append({"key": "HUD_VEHICLE_WARN_PART", "arg": "VEHICLE_PART_" + part.to_upper(), "critical": true})
	var broken: int = st.get_broken_lamps().size()
	if broken > 0:
		out.append({"key": "HUD_VEHICLE_WARN_LIGHTS", "arg": broken, "critical": false})
	return out


static func grade_label_key(grade: int) -> String:
	return ["VEHICLE_GRADE_GOOD", "VEHICLE_GRADE_MINOR", "VEHICLE_GRADE_DAMAGED", "VEHICLE_GRADE_SEVERE", "VEHICLE_GRADE_UNDRIVABLE"][clampi(grade, 0, 4)]


static func grade_color(grade: int) -> Color:
	match grade:
		Grade.GOOD:
			return Color(0.40, 0.78, 0.52)
		Grade.MINOR:
			return Color(0.86, 0.80, 0.36)
		Grade.DAMAGED:
			return Color(0.92, 0.58, 0.25)
		Grade.SEVERE:
			return Color(0.90, 0.30, 0.26)
	return Color(0.62, 0.20, 0.22)


## 人体 HP の段階色（健康 緑 / 軽傷 黄緑 / 中等傷 橙 / 重傷 赤 / 行動不能 暗赤）
static func injury_color(stage: int) -> Color:
	match stage:
		HumanHealth.InjuryStage.HEALTHY:
			return Color(0.40, 0.78, 0.52)
		HumanHealth.InjuryStage.LIGHT:
			return Color(0.74, 0.80, 0.34)
		HumanHealth.InjuryStage.MODERATE:
			return Color(0.92, 0.58, 0.25)
		HumanHealth.InjuryStage.SEVERE:
			return Color(0.90, 0.30, 0.26)
	return Color(0.55, 0.16, 0.20)
