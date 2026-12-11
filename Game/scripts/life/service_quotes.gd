class_name ServiceQuotes
extends RefCounted
## 治療・救急搬送・レッカー・修理・宿泊・緊急給油の見積り（Phase 9-F）。状態を変えない純粋な計算だけを置く。
## 料金・時間は life_balance.json（暫定値）から読む。実行（決済・時間経過・回復）は FacilityServices。

const REPAIR_PARTS: Array[String] = ["body", "engine", "drivetrain", "steering", "suspension", "brakes", "tire_fl", "tire_fr", "tire_rl", "tire_rr", "lamps"]


## 通常治療（病院受診）。HP が 100 なら cost = 0（受診不要）
static func treatment_quote(hp: int) -> Dictionary:
	var missing: int = clampi(100 - hp, 0, 100)
	if missing <= 0:
		return {"needed": false, "cost_yen": 0, "hours": 0.0, "missing_hp": 0}
	var cost: int = LifeData.integer("hospital.normal_base_yen", 500) + missing * LifeData.integer("hospital.normal_per_hp_yen", 60)
	var hours: float = LifeData.num("hospital.normal_base_hours", 0.5) + float(missing) * LifeData.num("hospital.normal_per_hp_hours", 0.025)
	return {"needed": true, "cost_yen": cost, "hours": hours, "missing_hp": missing}


static func tow_cost_yen(distance_m: float) -> int:
	var d: float = maxf(distance_m, 0.0) if is_finite(distance_m) else 0.0
	var base: int = LifeData.integer("roadside.tow_base_yen", 2500)
	var per_m: int = LifeData.integer("roadside.tow_per_m_yen", 15)
	var cap: int = LifeData.integer("roadside.tow_max_yen", 10000)
	return mini(base + int(round(d * float(per_m))), cap)


## HP0 の救急搬送。vehicle_distance_m < 0 は「車両搬送なし」
static func rescue_quote(vehicle_distance_m: float) -> Dictionary:
	var transport: int = LifeData.integer("hospital.rescue_transport_yen", 3000)
	var treatment: int = LifeData.integer("hospital.rescue_treatment_yen", 5000)
	var tow: int = 0
	if vehicle_distance_m >= 0.0:
		tow = mini(LifeData.integer("hospital.vehicle_tow_base_yen", 2500) + int(round(vehicle_distance_m * float(LifeData.integer("hospital.vehicle_tow_per_m_yen", 15)))), LifeData.integer("hospital.vehicle_tow_max_yen", 10000))
	var hours: float = LifeData.num("hospital.rescue_transport_hours", 2.0) + LifeData.num("hospital.rescue_treatment_hours", 4.0)
	return {"transport_yen": transport, "treatment_yen": treatment, "tow_yen": tow, "total_yen": transport + treatment + tow, "hours": hours}


## 1 部位の見積り {part, health, cost_yen, minutes}。損傷なしは cost 0
static func part_quote(state: VehicleDamageState, part: String) -> Dictionary:
	var cfg_key: String = "tire" if part.begins_with("tire_") else part
	var cfg: Dictionary = LifeData.dict("repair.parts." + cfg_key)
	var base_cost: float = float(cfg.get("base_cost", 0))
	var base_min: float = float(cfg.get("base_minutes", 0))
	var min_cost: int = LifeData.integer("repair.min_cost", 100)
	var min_min: int = LifeData.integer("repair.min_minutes", 10)
	if part == "lamps":
		var cost: int = 0
		var minutes: int = 0
		for k in state.get_lamp_keys():
			var h: float = float(state.lights_health.get(k, 100.0))
			if h < 100.0:
				cost += maxi(min_cost, int(round(base_cost * (100.0 - h) / 100.0)))
				minutes += maxi(min_min, int(round(base_min * (100.0 - h) / 100.0)))
		cost = mini(cost, LifeData.integer("repair.lamps_all_cap_yen", 8000))
		return {"part": part, "health": _lamps_health(state), "cost_yen": cost, "minutes": minutes}
	var health: float = state.get_part_health(part)
	if health >= 99.99 and not _is_punctured(state, part) and not (part == "steering" and absf(state.steering_pull_bias) > 0.0001):
		return {"part": part, "health": health, "cost_yen": 0, "minutes": 0}
	var dmg: float = clampf(100.0 - health, 0.0, 100.0)
	var c: int = maxi(min_cost, int(round(base_cost * dmg / 100.0)))
	var m: int = maxi(min_min, int(round(base_min * dmg / 100.0)))
	if _is_punctured(state, part):
		c = maxi(c, LifeData.integer("repair.puncture_min_cost", 1500))
		m = maxi(m, LifeData.integer("repair.puncture_min_minutes", 20))
	return {"part": part, "health": health, "cost_yen": c, "minutes": m}


static func _is_punctured(state: VehicleDamageState, part: String) -> bool:
	if not part.begins_with("tire_"):
		return false
	var idx: int = VehicleDamageState.TIRE_NAMES.find(part.substr(5).to_upper())
	return idx >= 0 and state.tire_punctured[idx]


static func _lamps_health(state: VehicleDamageState) -> float:
	var keys: Array[String] = state.get_lamp_keys()
	if keys.is_empty():
		return 100.0
	var sum: float = 0.0
	for k in keys:
		sum += float(state.lights_health.get(k, 100.0))
	return sum / float(keys.size())


## 修理見積り。parts が空なら全部位。items は損傷のある部位だけ。
## 全修理の所要時間は「最長 + 並行係数 × 残りの合計」で上限あり（何日も掛からない）。
static func repair_quote(state: VehicleDamageState, parts: Array = []) -> Dictionary:
	var targets: Array = parts if not parts.is_empty() else REPAIR_PARTS
	var items: Array[Dictionary] = []
	var total_cost: int = 0
	var total_min: int = 0
	var max_min: int = 0
	for part in targets:
		var q: Dictionary = part_quote(state, str(part))
		if int(q["cost_yen"]) <= 0:
			continue
		items.append(q)
		total_cost += int(q["cost_yen"])
		total_min += int(q["minutes"])
		max_min = maxi(max_min, int(q["minutes"]))
	var minutes: float = float(total_min)
	if items.size() > 1:
		minutes = float(max_min) + LifeData.num("repair.all_parallel_factor", 0.35) * float(total_min - max_min)
	minutes = minf(minutes, LifeData.num("repair.all_max_hours", 8.0) * 60.0)
	return {"items": items, "total_cost_yen": total_cost, "minutes": int(round(minutes)), "hours": minutes / 60.0, "needs_repair": not items.is_empty()}


## 宿泊料金（時間比例）
static func lodging_cost_yen(hours: float) -> int:
	return int(round(maxf(hours, 0.0) * float(LifeData.integer("rest.lodging_price_per_hour_yen", 600))))


## 現在時刻から次の wake_hour 時までの睡眠時間（最低 min_hours を保証し、足りなければ翌日の起床時刻まで）
static func hours_until_wake(time_of_day_hours: float, wake_hour: int, min_hours: float = 1.0) -> float:
	var h: float = float(wake_hour) - time_of_day_hours
	while h < min_hours:
		h += 24.0
	return h


## 休息による HP 回復量（上限は rest.hp_cap_by_rest。現在 HP が上限以上なら減らさず 0）
static func rest_hp_gain(hp: int, hours: float) -> int:
	var cap: int = LifeData.integer("rest.hp_cap_by_rest", 50)
	if hp >= cap or hp <= 0:
		return 0
	return mini(int(floor(LifeData.num("rest.hp_per_hour", 15.0) * maxf(hours, 0.0))), cap - hp)


## 緊急給油の可否。fuel_l < トリガー かつ 通常給油で買える量 < 下限
static func emergency_fuel_eligible(fuel_l: float, max_affordable_l: float, tank_missing_l: float) -> Dictionary:
	if fuel_l >= LifeData.num("roadside.emergency_fuel_trigger_l", 2.0):
		return {"ok": false, "reason_key": "RS_ERR_FUEL_ENOUGH"}
	if max_affordable_l >= LifeData.num("roadside.emergency_fuel_unaffordable_l", 1.0):
		return {"ok": false, "reason_key": "RS_ERR_CAN_BUY_NORMALLY"}
	if tank_missing_l < 0.5:
		return {"ok": false, "reason_key": "RS_ERR_TANK_FULL"}
	return {"ok": true, "reason_key": ""}


static func emergency_fuel_cost_yen() -> int:
	return int(round(LifeData.num("roadside.emergency_fuel_l", 5.0) * float(LifeData.integer("roadside.emergency_fuel_price_per_l_yen", 200))))
