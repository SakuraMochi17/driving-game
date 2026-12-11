class_name LifeActions
extends RefCounted
## ServicePanel のボタン操作（Phase 9-F）。サービス実行は FacilityServices に任せ、ここは結果の通知と画面更新だけ行う。

static func T(key: String) -> String:
	return TranslationServer.translate(key)


static func _fail(c: LifeCoordinator, res: Dictionary) -> void:
	var key: String = str(res.get("reason_key", ""))
	if key != "":
		c.notify(T(key), true)


static func handle(c: LifeCoordinator, id: String, arg: Variant) -> void:
	match id:
		"noop":
			pass
		"close":
			c.panel.close_panel()
		"cart_add":
			var item_id: String = str(arg)
			c.cart[item_id] = int(c.cart.get(item_id, 0)) + 1
			var sim := ItemInventory.new()
			sim.restore_state(c.inventory.export_state())
			var ok_all: bool = true
			for k in c.cart.keys():
				var r: Dictionary = sim.add(str(k), int(c.cart[k]))
				if not bool(r["ok"]):
					ok_all = false
					c.cart[item_id] = int(c.cart[item_id]) - 1
					c.notify(T(str(r["reason_key"])), true)
					break
			if ok_all:
				pass
			c._refresh_open_panel()
		"cart_sub":
			var k2: String = str(arg)
			c.cart[k2] = int(c.cart.get(k2, 0)) - 1
			if int(c.cart[k2]) <= 0:
				c.cart.erase(k2)
			c._refresh_open_panel()
		"cart_clear":
			c.cart.clear()
			c._refresh_open_panel()
		"checkout":
			if not c.at_register:
				c.notify(T("SHOP_GO_REGISTER"), true)
				return
			var res: Dictionary = c.services.buy(c.panel_facility_id, c.cart)
			if bool(res["ok"]):
				c.cart.clear()
				c.notify(T("SHOP_BOUGHT") % LifeViewModels.yen(int(res["total_yen"])), false)
				c._refresh_open_panel()
			else:
				_fail(c, res)
		"inv_select":
			c.inv_selected = str(arg)
			c._refresh_open_panel()
		"inv_use":
			var ur: Dictionary = c.services.use_item(c.inv_selected, c.is_on_foot())
			if bool(ur["ok"]):
				c.notify(T("INV_USED") % T(str(LifeData.item(c.inv_selected).get("name_key", c.inv_selected))), false)
				if c.inventory.get_count(c.inv_selected) <= 0:
					c.inv_selected = ""
				c._refresh_open_panel()
			else:
				_fail(c, ur)
		"inv_discard":
			var dr: Dictionary = c.inventory.discard(c.inv_selected, 1)
			if bool(dr["ok"]):
				if c.inventory.get_count(c.inv_selected) <= 0:
					c.inv_selected = ""
				c.notify(T("INV_DISCARDED"), false)
			else:
				_fail(c, dr)
		"open_inventory":
			c.switch_panel("inventory")
		"home_water":
			var wr: Dictionary = c.services.home_drink_water()
			if bool(wr["ok"]):
				c.notify(T("HOME_DRANK"), false)
				c._refresh_open_panel()
			else:
				_fail(c, wr)
		"home_ration":
			var rr: Dictionary = c.services.home_daily_ration()
			if bool(rr["ok"]):
				c.notify(T("HOME_ATE_RATION"), false)
				c._refresh_open_panel()
			else:
				_fail(c, rr)
		"sleep_pick":
			c.sleep_choice = int(arg)
			c._refresh_open_panel()
		"sleep_do":
			var kind: String = "lodging" if c.panel_kind == "bed_lodging" else "home"
			var hours: float = float(arg)
			var sr: Dictionary = c.services.sleep_at(c.panel_facility_id, kind, hours)
			if bool(sr["ok"]):
				c.result_dialog("result", {"title_key": "BED_RESULT_TITLE", "lines": [
					[T("BED_SLEEP_HOURS"), "%.1f h" % float(sr["hours"])],
					[T("BED_FATIGUE"), "%d%% → %d%%" % [int(round(float(sr["fatigue_before"]))), int(round(float(sr["fatigue_after"])))]],
					["HP", "%d → %d" % [int(sr["hp_before"]), int(sr["hp_after"])]],
					[T("BED_PRICE"), T("BED_FREE") if int(sr["cost_yen"]) == 0 else LifeViewModels.yen(int(sr["cost_yen"]))],
					[T("BED_NOW"), c.clock.get_formatted_time()],
				]})
				c.world.call("perform_autosave")
			else:
				_fail(c, sr)
		"treat":
			var tr_res: Dictionary = c.services.treat_normal(c.panel_facility_id)
			if bool(tr_res["ok"]):
				c.result_dialog("result", {"title_key": "HOSP_RESULT_TITLE", "lines": [
					["HP", "%d → %d" % [int(tr_res["hp_before"]), int(tr_res["hp_after"])]],
					[T("HOSP_COST"), LifeViewModels.yen(int(tr_res["cost_yen"]))],
					[T("HOSP_TIME"), T("HOSP_HOURS") % snappedf(float(tr_res["hours"]), 0.1)],
					[T("RESCUE_BALANCE"), LifeViewModels.yen(c.economy.get_balance_yen())],
				]})
				c.world.call("perform_autosave")
			else:
				_fail(c, tr_res)
		"repair_part", "repair_all":
			var parts: Array = [str(arg)] if id == "repair_part" else []
			var rp: Dictionary = c.services.repair(c.panel_facility_id, parts)
			if bool(rp["ok"]):
				c.notify(T("REPAIR_DONE") % [LifeViewModels.yen(int(rp["cost_yen"]))], false)
				c._refresh_open_panel()
				c.world.call("perform_autosave")
			else:
				_fail(c, rp)
		"job_accept":
			var ar: Dictionary = c.jobs.accept(str(arg), c._resolve_dest_type, c.cargo)
			if bool(ar["ok"]):
				c.notify(T("JOB_ACCEPTED"), false)
				c._refresh_open_panel()
			else:
				_fail(c, ar)
		"job_load":
			if not c.vehicle_near_player(LifeData.num("delivery.load_range_m", 40.0)):
				c.notify(T("JOB_ERR_VEHICLE_FAR"), true)
				return
			var lr: Dictionary = c.jobs.load_into_cargo(c.cargo)
			if bool(lr["ok"]):
				c.notify(T("JOB_LOADED") % int(lr["loaded"]), false)
				c._refresh_open_panel()
			else:
				_fail(c, lr)
		"job_cancel":
			var cr: Dictionary = c.jobs.cancel(c.cargo)
			if bool(cr["ok"]):
				c.notify(T("JOB_CANCELLED") % int(cr["returned"]), false)
				c._refresh_open_panel()
			else:
				_fail(c, cr)
		"job_map":
			c.panel.close_panel()
			c.open_map()
		"take_out":
			var to: Dictionary = c.jobs.take_out(str(arg), c.cargo)
			if bool(to["ok"]):
				c.notify(T("JOB_TOOK_OUT"), false)
				c._refresh_open_panel()
			else:
				_fail(c, to)
		"stow":
			var sw: Dictionary = c.jobs.return_carried(c.cargo)
			if bool(sw["ok"]):
				c._refresh_open_panel()
			else:
				_fail(c, sw)
		"deliver":
			var dv: Dictionary = c.services.deliver(c.panel_facility_id)
			if bool(dv["ok"]):
				c.notify(T("JOB_DELIVERED") % LifeViewModels.yen(int(dv["reward_yen"])), false)
				if bool(dv["completed"]):
					c.notify(T("JOB_COMPLETED"), false)
				c._refresh_open_panel()
				c.world.call("perform_autosave")
			else:
				_fail(c, dv)
		"tow":
			var tw: Dictionary = c.services.tow_vehicle(bool(arg), not c.is_on_foot())
			if bool(tw["ok"]):
				c.notify(T("RS_TOWED") % LifeViewModels.yen(int(tw["cost_yen"])), false)
				c._refresh_open_panel()
				var cam: Object = c.world.get("follow_camera")
				if cam != null:
					cam.call("snap_to_target")
				c.world.call("perform_autosave")
			else:
				_fail(c, tw)
		"emergency_fuel":
			var ef: Dictionary = c.services.emergency_fuel()
			if bool(ef["ok"]):
				c.notify(T("RS_FUEL_ADDED") % [float(ef["added_l"]), LifeViewModels.yen(int(ef["cost_yen"]))], false)
				c._refresh_open_panel()
				c.world.call("perform_autosave")
			else:
				_fail(c, ef)
