class_name LifeViewModels
extends RefCounted
## ServicePanel に渡す view model の組み立て（Phase 9-F）。状態を読むだけで変更しない。
## 見た目の参考: 買い物（3 列カード）・インベントリ（4 列スロット）・病院 / 宿泊 / 整備工場 / 配送バイト管理。

const OK_COLOR := Color(0.4, 0.78, 0.52)
const WARN_COLOR := Color(0.93, 0.72, 0.25)
const BAD_COLOR := Color(0.9, 0.3, 0.27)
const INFO_COLOR := Color(0.62, 0.74, 0.9)


static func T(key: String) -> String:
	return TranslationServer.translate(key)


static func yen(n: int) -> String:
	var s: String = str(absi(n))
	var out: String = ""
	var cnt: int = 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		cnt += 1
		if cnt % 3 == 0 and i > 0:
			out = "," + out
	return ("-¥" if n < 0 else "¥") + out


static func effect_text(item_id: String) -> String:
	var e: Dictionary = LifeData.item_effects(item_id)
	var parts: Array[String] = []
	if float(e.get("satiety", 0.0)) != 0.0:
		parts.append(T("EFFECT_SATIETY") % int(e["satiety"]))
	if float(e.get("hydration", 0.0)) != 0.0:
		parts.append(T("EFFECT_HYDRATION") % int(e["hydration"]))
	if float(e.get("fatigue", 0.0)) != 0.0:
		parts.append(T("EFFECT_FATIGUE") % int(e["fatigue"]))
	return " / ".join(parts)


static func build(c: LifeCoordinator, kind: String, fid: String) -> Dictionary:
	var vm: Dictionary = {"title": "", "subtitle": "", "right_text": "", "sections": []}
	var def: FacilityDefinition = c.registry.get_by_id(fid) if fid != "" else null
	vm["right_text"] = yen(c.economy.get_balance_yen())
	match kind:
		"shop":
			_shop(c, vm, def)
		"inventory":
			_inventory(c, vm)
		"home":
			_home(c, vm, def)
		"bed_home", "bed_lodging":
			_bed(c, vm, def, kind == "bed_lodging")
		"hospital":
			_hospital(c, vm, def)
		"lodging":
			_lodging(c, vm, def)
		"repair":
			_repair(c, vm, def)
		"depot":
			_depot(c, vm, def)
		"cargo":
			_cargo(c, vm)
		"roadside":
			_roadside(c, vm)
		"rescue_result":
			_rescue_result(c, vm)
		"result":
			_result(c, vm)
	if c.economy.is_in_debt():
		vm["subtitle"] = (str(vm["subtitle"]) + "  " if str(vm["subtitle"]) != "" else "") + T("ECON_DEBT_NOTE") % yen(c.economy.get_debt_yen())
	return vm


static func _sec(vm: Dictionary, s: Dictionary) -> void:
	(vm["sections"] as Array).append(s)


static func _facility_name(c: LifeCoordinator, fid: String) -> String:
	var d: FacilityDefinition = c.registry.get_by_id(fid)
	return T(d.display_name_key) if d != null else fid


static func _delivery_section(c: LifeCoordinator, vm: Dictionary, fid: String) -> void:
	var p: Dictionary = c.jobs.get_carried_parcel()
	if p.is_empty() or str(p.get("dest_facility_id", "")) != fid:
		return
	_sec(vm, {"kind": "sep"})
	_sec(vm, {"kind": "text", "text": T("JOB_CARRYING_HERE") % [T(str(p["content_key"])), yen(int(p["reward_yen"]))], "color": WARN_COLOR})
	_sec(vm, {"kind": "buttons", "buttons": [{"id": "deliver", "label": T("JOB_DELIVER")}]})


static func _shop(c: LifeCoordinator, vm: Dictionary, def: FacilityDefinition) -> void:
	vm["title"] = T(def.display_name_key) if def != null else T("SHOP_TITLE")
	vm["subtitle"] = T("SHOP_HINT_REGISTER") if c.at_register else T("SHOP_HINT_SHELF")
	var cards: Array = []
	for id in LifeData.shop_stock(def.facility_id if def != null else ""):
		cards.append({"id": "cart_add", "arg": id, "title": T(str(LifeData.item(id).get("name_key", id))), "line1": yen(LifeData.item_price(id)), "line2": effect_text(id)})
	_sec(vm, {"kind": "grid", "columns": 3, "cards": cards})
	_sec(vm, {"kind": "sep"})
	var rows: Array = []
	var total: int = 0
	for id in c.cart.keys():
		var n: int = int(c.cart[id])
		if n <= 0:
			continue
		var price: int = LifeData.item_price(str(id)) * n
		total += price
		rows.append({"title": "%s × %d" % [T(str(LifeData.item(str(id)).get("name_key", id))), n], "right": yen(price), "button": {"id": "cart_sub", "arg": id, "label": "－"}})
	if rows.is_empty():
		_sec(vm, {"kind": "text", "text": T("SHOP_CART_EMPTY")})
	else:
		_sec(vm, {"kind": "list", "rows": rows})
	_sec(vm, {"kind": "total", "label": T("SHOP_CART"), "value": yen(total)})
	_sec(vm, {"kind": "buttons", "buttons": [
		{"id": "checkout", "label": T("SHOP_CHECKOUT"), "dim": not c.at_register},
		{"id": "cart_clear", "label": T("SHOP_CART_CLEAR")},
	]})
	_delivery_section(c, vm, def.facility_id if def != null else "")


static func _inventory(c: LifeCoordinator, vm: Dictionary) -> void:
	vm["title"] = T("INV_TITLE")
	vm["right_text"] = "%.2f / %.1f kg" % [c.inventory.get_total_weight_kg(), c.inventory.get_max_weight_kg()]
	vm["subtitle"] = T("INV_SEPARATE_NOTE")
	var ratio: float = c.inventory.get_total_weight_kg() / maxf(c.inventory.get_max_weight_kg(), 0.001)
	_sec(vm, {"kind": "bar", "label": T("INV_WEIGHT"), "value": ratio, "text": "%d%%" % int(round(ratio * 100.0)), "color": OK_COLOR if ratio < 0.8 else WARN_COLOR})
	var cards: Array = []
	for id in c.inventory.get_item_ids():
		cards.append({"id": "inv_select", "arg": id, "title": T(str(LifeData.item(id).get("name_key", id))), "line1": "× %d" % c.inventory.get_count(id), "dim": id != c.inv_selected})
	for _i in range(c.inventory.get_slot_count() - cards.size()):
		cards.append({"id": "noop", "arg": null, "title": "+", "dim": true})
	_sec(vm, {"kind": "grid", "columns": 4, "cards": cards})
	_sec(vm, {"kind": "sep"})
	if c.inv_selected != "" and c.inventory.get_count(c.inv_selected) > 0:
		var id: String = c.inv_selected
		_sec(vm, {"kind": "text", "text": T(str(LifeData.item(id).get("name_key", id)))})
		_sec(vm, {"kind": "text", "text": effect_text(id), "color": INFO_COLOR})
		_sec(vm, {"kind": "buttons", "buttons": [
			{"id": "inv_use", "label": T("INV_USE"), "dim": not c.is_on_foot()},
			{"id": "inv_discard", "label": T("INV_DISCARD")},
		]})
		if not c.is_on_foot():
			_sec(vm, {"kind": "text", "text": T("INV_NO_USE_DRIVING"), "color": WARN_COLOR})
	else:
		_sec(vm, {"kind": "text", "text": T("INV_SELECT_HINT")})
	_stat_bars(c, vm)


static func _stat_bars(c: LifeCoordinator, vm: Dictionary) -> void:
	_sec(vm, {"kind": "sep"})
	var s: LifeStats = c.life.stats
	for row in [[T("HUD_LIFE_SATIETY"), s.satiety, false], [T("HUD_LIFE_HYDRATION"), s.hydration, false], [T("HUD_LIFE_FATIGUE"), s.fatigue, true]]:
		var v: float = float(row[1])
		var lvl: int = LifeStats.level_for(100.0 - v if bool(row[2]) else v)
		_sec(vm, {"kind": "bar", "label": str(row[0]), "value": v / 100.0, "text": "%d%%" % int(round(v)), "color": [OK_COLOR, WARN_COLOR, BAD_COLOR][lvl]})


static func _home(c: LifeCoordinator, vm: Dictionary, def: FacilityDefinition) -> void:
	vm["title"] = T(def.display_name_key) if def != null else T("HOME_TITLE")
	vm["subtitle"] = T("HOME_TABLE_NOTE")
	_stat_bars(c, vm)
	_sec(vm, {"kind": "buttons", "buttons": [
		{"id": "home_water", "label": T("HOME_DRINK_WATER")},
		{"id": "home_ration", "label": T("HOME_DAILY_RATION")},
		{"id": "open_inventory", "label": T("INV_TITLE")},
	]})


static func _bed(c: LifeCoordinator, vm: Dictionary, def: FacilityDefinition, lodging: bool) -> void:
	vm["title"] = T("BED_TITLE_LODGING") if lodging else T("BED_TITLE_HOME")
	var hours: float = float(c.sleep_choice)
	var kind: String = "lodging" if lodging else "home"
	var q: Dictionary = c.services.sleep_quote(kind, hours)
	vm["subtitle"] = T("BED_NOTE_LODGING") if lodging else T("BED_NOTE_HOME")
	var options: Array = LifeData.get_path_value("rest.sleep_hours_options", [4, 6, 8, 10]) as Array
	var btns: Array = []
	for h in options:
		btns.append({"id": "sleep_pick", "arg": int(h), "label": T("BED_HOURS") % int(h), "dim": int(h) != c.sleep_choice})
	var wake_h: int = LifeData.integer("rest.wake_hour", 7)
	var until_wake: float = ServiceQuotes.hours_until_wake(c.clock.get_time_of_day_hours(), wake_h, 1.0)
	btns.append({"id": "sleep_pick", "arg": -1, "label": T("BED_UNTIL_MORNING") % wake_h, "dim": c.sleep_choice != -1})
	_sec(vm, {"kind": "buttons", "buttons": btns})
	if c.sleep_choice == -1:
		hours = minf(until_wake, 12.0)
		q = c.services.sleep_quote(kind, hours)
	var wake: float = float(q["wake_hour"])
	_sec(vm, {"kind": "kv", "rows": [
		[T("BED_NOW"), c.clock.get_formatted_time()],
		[T("BED_SLEEP_HOURS"), "%.1f h" % hours],
		[T("BED_WAKE"), "%02d:%02d" % [int(wake), int((wake - floor(wake)) * 60.0)]],
		[T("BED_FATIGUE"), "%d%% → %d%%" % [int(round(float(q["fatigue_before"]))), int(round(float(q["fatigue_after"])))]],
		[T("BED_PRICE"), T("BED_FREE") if int(q["cost_yen"]) == 0 else yen(int(q["cost_yen"]))],
	]})
	_sec(vm, {"kind": "text", "text": T("BED_HP_NOTE") % LifeData.integer("rest.hp_cap_by_rest", 50), "color": INFO_COLOR})
	_sec(vm, {"kind": "buttons", "buttons": [{"id": "sleep_do", "arg": hours, "label": T("BED_SLEEP")}]})


static func _hospital(c: LifeCoordinator, vm: Dictionary, def: FacilityDefinition) -> void:
	vm["title"] = T(def.display_name_key) if def != null else T("HOSP_TITLE")
	var hp: int = c.dt.health.get_hp()
	var q: Dictionary = ServiceQuotes.treatment_quote(hp)
	var lvl: int = c.dt.health.get_stage()
	_sec(vm, {"kind": "bar", "label": T("HOSP_CURRENT_HP"), "value": float(hp) / 100.0, "text": "HP %d / 100" % hp, "color": OK_COLOR if hp >= 70 else (WARN_COLOR if hp >= 30 else BAD_COLOR)})
	_sec(vm, {"kind": "kv", "rows": [[T("HOSP_STAGE"), T(HumanHealth.stage_label_key(lvl))]]})
	if bool(q["needed"]):
		_sec(vm, {"kind": "kv", "rows": [[T("HOSP_COST"), yen(int(q["cost_yen"]))], [T("HOSP_TIME"), T("HOSP_HOURS") % snappedf(float(q["hours"]), 0.1)]]})
		_sec(vm, {"kind": "text", "text": T("HOSP_DEBT_OK"), "color": INFO_COLOR})
		_sec(vm, {"kind": "buttons", "buttons": [{"id": "treat", "label": T("HOSP_TREAT")}]})
	else:
		_sec(vm, {"kind": "text", "text": T("HOSP_HEALTHY")})
	_delivery_section(c, vm, def.facility_id if def != null else "")


static func _lodging(c: LifeCoordinator, vm: Dictionary, def: FacilityDefinition) -> void:
	vm["title"] = T(def.display_name_key) if def != null else T("LODGE_TITLE")
	_sec(vm, {"kind": "kv", "rows": [[T("LODGE_PRICE_HOUR"), yen(LifeData.integer("rest.lodging_price_per_hour_yen", 600))], [T("LODGE_MIN_HOURS"), "%d h" % LifeData.integer("rest.lodging_min_hours", 4)]]})
	_sec(vm, {"kind": "text", "text": T("LODGE_GUIDE")})
	_delivery_section(c, vm, def.facility_id if def != null else "")


static func _repair(c: LifeCoordinator, vm: Dictionary, def: FacilityDefinition) -> void:
	vm["title"] = T(def.display_name_key) if def != null else T("REPAIR_TITLE")
	var st: VehicleDamageState = c.dt.owned_damage.state
	var q: Dictionary = ServiceQuotes.repair_quote(st)
	if not c.services.near_facility(def.facility_id):
		_sec(vm, {"kind": "text", "text": T("REPAIR_VEHICLE_FAR"), "color": WARN_COLOR})
	if not bool(q["needs_repair"]):
		_sec(vm, {"kind": "text", "text": T("REPAIR_NO_DAMAGE")})
	else:
		var rows: Array = []
		for it in q["items"] as Array:
			var d: Dictionary = it as Dictionary
			var h: float = float(d["health"])
			rows.append({"title": T("REPAIR_PART_" + str(d["part"]).to_upper()), "sub": T("REPAIR_MINUTES") % int(d["minutes"]), "right": yen(int(d["cost_yen"])),
				"bar": h / 100.0, "bar_color": OK_COLOR if h >= 70.0 else (WARN_COLOR if h >= 40.0 else BAD_COLOR),
				"button": {"id": "repair_part", "arg": str(d["part"]), "label": T("REPAIR_ONE")}})
		_sec(vm, {"kind": "list", "rows": rows})
		_sec(vm, {"kind": "sep"})
		_sec(vm, {"kind": "total", "label": T("REPAIR_TOTAL"), "value": yen(int(q["total_cost_yen"]))})
		_sec(vm, {"kind": "kv", "rows": [[T("REPAIR_TOTAL_TIME"), T("HOSP_HOURS") % snappedf(float(q["hours"]), 0.1)]]})
		_sec(vm, {"kind": "text", "text": T("HOSP_DEBT_OK"), "color": INFO_COLOR})
		_sec(vm, {"kind": "buttons", "buttons": [{"id": "repair_all", "label": T("REPAIR_ALL")}]})
	_delivery_section(c, vm, def.facility_id if def != null else "")


static func _status_text(status: String) -> String:
	match status:
		DeliveryJobSystem.STATUS_DELIVERED:
			return T("JOB_STATUS_DELIVERED")
		DeliveryJobSystem.STATUS_CARRIED:
			return T("JOB_STATUS_CARRIED")
		DeliveryJobSystem.STATUS_CARGO:
			return T("JOB_STATUS_CARGO")
	return T("JOB_STATUS_STAGED")


static func _depot(c: LifeCoordinator, vm: Dictionary, def: FacilityDefinition) -> void:
	vm["title"] = T("JOB_TITLE")
	if not c.jobs.has_active():
		vm["subtitle"] = T("JOB_NO_FEE_NOTE")
		var rows: Array = []
		for jid in LifeData.job_ids():
			var tpl: Dictionary = LifeData.job(jid)
			var total: int = 0
			var weight: float = 0.0
			var parcels: Array = tpl.get("parcels", []) as Array
			for p in parcels:
				total += int((p as Dictionary).get("reward_yen", 0))
				weight += float((p as Dictionary).get("weight_kg", 0.0))
			rows.append({"title": T(str(tpl.get("name_key", jid))), "sub": T("JOB_SUMMARY") % [parcels.size(), "%.0f" % weight], "right": yen(total),
				"button": {"id": "job_accept", "arg": jid, "label": T("JOB_ACCEPT")}})
		_sec(vm, {"kind": "list", "rows": rows})
		return
	var prog: Dictionary = c.jobs.get_progress()
	vm["subtitle"] = T(str(c.jobs.get_job().get("name_key", "")))
	_sec(vm, {"kind": "kv", "rows": [
		[T("JOB_PROGRESS"), "%d / %d" % [int(prog["delivered"]), int(prog["total"])]],
		[T("JOB_EARNED"), yen(int(prog["earned_yen"]))],
	]})
	_sec(vm, {"kind": "bar", "label": "", "value": float(prog["delivered"]) / maxf(float(prog["total"]), 1.0), "text": "", "color": OK_COLOR})
	var prows: Array = []
	for p in c.jobs.get_parcels():
		var dn: String = _facility_name(c, str(p["dest_facility_id"]))
		prows.append({"title": dn, "sub": "%s · %s" % [T(str(p["content_key"])), yen(int(p["reward_yen"]))], "right": _status_text(str(p["status"]))})
	_sec(vm, {"kind": "list", "rows": prows})
	_sec(vm, {"kind": "kv", "rows": [
		[T("JOB_CARGO_WEIGHT"), "%.0f / %.0f kg" % [c.cargo.get_weight_kg() + _staged_weight(c), c.cargo.get_max_weight_kg()]],
		[T("JOB_TOTAL_REWARD"), yen(int(prog["total_reward_yen"]))],
	]})
	var btns: Array = []
	if not c.jobs.get_staged_parcels().is_empty():
		btns.append({"id": "job_load", "label": T("JOB_LOAD")})
	btns.append({"id": "job_map", "label": T("JOB_SHOW_MAP")})
	btns.append({"id": "job_cancel", "label": T("JOB_CANCEL")})
	_sec(vm, {"kind": "buttons", "buttons": btns})


static func _staged_weight(c: LifeCoordinator) -> float:
	var w: float = 0.0
	for p in c.jobs.get_staged_parcels():
		w += float((p as Dictionary).get("weight_kg", 0.0))
	return w


static func _cargo(c: LifeCoordinator, vm: Dictionary) -> void:
	vm["title"] = T("CARGO_TITLE")
	vm["subtitle"] = T("CARGO_NOTE")
	vm["right_text"] = "%.0f / %.0f kg" % [c.cargo.get_weight_kg(), c.cargo.get_max_weight_kg()]
	_sec(vm, {"kind": "bar", "label": T("CARGO_WEIGHT"), "value": c.cargo.get_weight_kg() / maxf(c.cargo.get_max_weight_kg(), 0.001), "text": "%.0f / %.0f kg" % [c.cargo.get_weight_kg(), c.cargo.get_max_weight_kg()], "color": OK_COLOR})
	_sec(vm, {"kind": "bar", "label": T("CARGO_VOLUME"), "value": c.cargo.get_volume_m3() / maxf(c.cargo.get_max_volume_m3(), 0.001), "text": "%.2f / %.2f m³" % [c.cargo.get_volume_m3(), c.cargo.get_max_volume_m3()], "color": INFO_COLOR})
	var rows: Array = []
	for pid in c.cargo.get_parcel_ids():
		var p: Dictionary = c.cargo.get_parcel(pid)
		rows.append({"title": "%s → %s" % [T(str(p["content_key"])), _facility_name(c, str(p["dest_facility_id"]))], "sub": "%.0f kg · %.2f m³" % [float(p["weight_kg"]), float(p["volume_m3"])], "right": yen(int(p["reward_yen"])),
			"button": {"id": "take_out", "arg": pid, "label": T("CARGO_TAKE_OUT")}})
	if rows.is_empty():
		_sec(vm, {"kind": "text", "text": T("CARGO_EMPTY")})
	else:
		_sec(vm, {"kind": "list", "rows": rows})
	var carried: Dictionary = c.jobs.get_carried_parcel()
	if not carried.is_empty():
		_sec(vm, {"kind": "text", "text": T("JOB_CARRYING_NOW") % T(str(carried["content_key"])), "color": WARN_COLOR})
		_sec(vm, {"kind": "buttons", "buttons": [{"id": "stow", "label": T("CARGO_STOW")}]})


static func _roadside(c: LifeCoordinator, vm: Dictionary) -> void:
	vm["title"] = T("RS_TITLE")
	vm["subtitle"] = T("RS_NOTE")
	var fs: FuelSystem = c.vehicle.get_fuel_system() if c.vehicle != null else null
	var st: VehicleDamageState = c.dt.owned_damage.state if c.dt != null and c.dt.owned_damage != null else null
	var kv: Array = []
	if fs != null:
		kv.append([T("RS_FUEL"), "%.1f / %.0f L" % [fs.get_fuel_l(), fs.get_tank_capacity_l()]])
	if st != null:
		kv.append([T("RS_DRIVABLE"), T("RS_YES") if st.is_drivable() else T("RS_NO")])
	_sec(vm, {"kind": "kv", "rows": kv})
	var rows: Array = []
	for to_shop in [true, false]:
		var q: Dictionary = c.services.tow_quote(to_shop)
		if not bool(q.get("ok", false)):
			continue
		rows.append({"title": T("RS_TOW_TO_SHOP") if to_shop else T("RS_TOW_TO_HOME"),
			"sub": T("RS_TOW_SUB") % [int(round(float(q["distance_m"]))), snappedf(float(q["hours"]), 0.1)], "right": yen(int(q["cost_yen"])),
			"button": {"id": "tow", "arg": to_shop, "label": T("RS_CALL")}})
	_sec(vm, {"kind": "list", "rows": rows})
	_sec(vm, {"kind": "sep"})
	var chk: Dictionary = c.services.emergency_fuel_check()
	_sec(vm, {"kind": "list", "rows": [{"title": T("RS_EMERGENCY_FUEL"), "sub": T("RS_EMERGENCY_FUEL_SUB") % [LifeData.num("roadside.emergency_fuel_l", 5.0)] if bool(chk["ok"]) else T(str(chk["reason_key"])),
		"right": yen(ServiceQuotes.emergency_fuel_cost_yen()), "button": {"id": "emergency_fuel", "label": T("RS_CALL"), "dim": not bool(chk["ok"])}}]})
	_sec(vm, {"kind": "text", "text": T("RS_ENGINE_OFF_NOTE"), "color": INFO_COLOR})


static func _rescue_result(c: LifeCoordinator, vm: Dictionary) -> void:
	var r: Dictionary = c.last_result
	vm["title"] = T("RESCUE_TITLE")
	vm["subtitle"] = T("RESCUE_SUB")
	_sec(vm, {"kind": "kv", "rows": [
		[T("RESCUE_TRANSPORT"), yen(int(r.get("transport_yen", 0)))],
		[T("RESCUE_TREATMENT"), yen(int(r.get("treatment_yen", 0)))],
		[T("RESCUE_VEHICLE_TOW"), yen(int(r.get("tow_yen", 0))) if bool(r.get("vehicle_moved", false)) else T("RESCUE_NO_TOW")],
		[T("RESCUE_TIME"), T("HOSP_HOURS") % snappedf(float(r.get("hours", 0.0)), 0.1)],
		[T("RESCUE_BALANCE"), yen(c.economy.get_balance_yen())],
	]})
	if bool(r.get("vehicle_moved", false)):
		var dest_key: String = "RESCUE_VEHICLE_AT_SHOP" if bool(r.get("vehicle_to_repair_shop", false)) else "RESCUE_VEHICLE_AT_HOME"
		_sec(vm, {"kind": "text", "text": T(dest_key), "color": INFO_COLOR})
	_sec(vm, {"kind": "text", "text": T("RESCUE_DAMAGE_NOTE"), "color": WARN_COLOR})
	_sec(vm, {"kind": "buttons", "buttons": [{"id": "close", "label": T("COMMON_OK")}]})


static func _result(c: LifeCoordinator, vm: Dictionary) -> void:
	var r: Dictionary = c.last_result
	vm["title"] = T(str(r.get("title_key", "RESULT_TITLE")))
	var rows: Array = []
	for line in r.get("lines", []) as Array:
		rows.append(line)
	_sec(vm, {"kind": "kv", "rows": rows})
	_sec(vm, {"kind": "buttons", "buttons": [{"id": "close", "label": T("COMMON_OK")}]})
