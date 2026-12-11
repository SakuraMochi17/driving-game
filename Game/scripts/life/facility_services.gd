class_name FacilityServices
extends RefCounted
## 施設サービスの実行（Phase 9-F）: 買い物・睡眠・治療・救急搬送・修理・レッカー・緊急給油・納品。
## 決済・時間経過・状態変更を 1 つの関数内で「検証 → 決済 → 反映」の順に原子的に行う。
## - 通常の買い物・宿泊は負債を作れない（record_expense）。治療・修理・搬送・レッカー・緊急給油だけ負債可（record_rescue_expense）。
## - 取引 ID（tx_id）は連番で一意。begin_pending が false なら何もしない（二重決済・二重時間経過の防止）。
## - 時間経過は GameClock.skip_game_hours だけで行う。生活ステータス・自然回復の扱いは time_skipped の reason で決まる。
## - 依存は注入（ノード階層に依存しない）。ワールド操作（徒歩配置・昼夜更新）は Callable で受ける。

const RESCUE_ALREADY_PARKED_RADIUS_FALLBACK_M: float = 6.0
const NEAR_FACILITY_M: float = 40.0

var economy: EconomySystem
var clock: GameClock
var stats: LifeStats
var inventory: ItemInventory
var cargo: CargoHold
var jobs: DeliveryJobSystem
var health: PlayerHealthSystem
var damage: VehicleDamageController
var vehicle: PlayableVehicle
var registry: FacilityRegistry
var home: HomeService
var spawn_transform: Transform3D = Transform3D.IDENTITY
## Callable(Transform3D) 徒歩のプレイヤーをその地点へ置く（運転中なら降りた状態にする）
var place_player_on_foot: Callable = Callable()
## Callable() 昼夜サイクルなどを時計へ合わせ直す
var after_time_skip: Callable = Callable()
## Callable() -> float 通常給油の単価（円/L）
var fuel_price_provider: Callable = Callable()

var tx_seq: int = 0
var daily_ration_day: int = -1
var _last_rescue_event: String = ""


func _dt() -> Dictionary:
	return clock.get_datetime_dict() if clock != null else {}


func _next_tx(prefix: String) -> String:
	tx_seq += 1
	return "%s_%d" % [prefix, tx_seq]


func _fail(reason_key: String, extra: Dictionary = {}) -> Dictionary:
	var d: Dictionary = {"ok": false, "reason_key": reason_key}
	d.merge(extra)
	return d


func _skip(hours: float, reason: String) -> void:
	if clock != null and hours > 0.0:
		clock.skip_game_hours(hours, reason)
	if after_time_skip.is_valid():
		after_time_skip.call()


func engine_off_check() -> Dictionary:
	if vehicle != null and vehicle.is_engine_running():
		return _fail("SVC_ERR_ENGINE_ON")
	return {"ok": true, "reason_key": ""}


# ------------------------------------------------------------------ 買い物・使用

## cart: {item_id: 個数}。在庫外の商品・容量超過・残高不足は何も買わない。通常の買い物なので負債不可。
func buy(facility_id: String, cart: Dictionary) -> Dictionary:
	var stock: Array[String] = LifeData.shop_stock(facility_id)
	var total: int = 0
	var sim := ItemInventory.new()
	sim.restore_state(inventory.export_state())
	var lines: Array = []
	for id in cart.keys():
		var n: int = int(cart[id])
		if n <= 0:
			continue
		if not stock.has(str(id)):
			return _fail("SHOP_ERR_NOT_IN_STOCK")
		var added: Dictionary = sim.add(str(id), n)
		if not bool(added["ok"]):
			return _fail(str(added["reason_key"]))
		total += LifeData.item_price(str(id)) * n
		lines.append("%s x%d" % [id, n])
	if lines.is_empty():
		return _fail("SHOP_ERR_EMPTY_CART")
	if not economy.can_afford(total):
		return _fail("SHOP_ERR_FUNDS", {"total_yen": total})
	var tx_id: String = _next_tx("shop")
	var r: Dictionary = economy.record_expense(total, "shop_purchase", facility_id, ", ".join(lines), tx_id, _dt())
	if not bool(r.get("ok", false)):
		return _fail("SHOP_ERR_FUNDS", {"total_yen": total})
	for id in cart.keys():
		if int(cart[id]) > 0:
			inventory.add(str(id), int(cart[id]))
	return {"ok": true, "reason_key": "", "total_yen": total, "tx_id": tx_id}


func use_item(item_id: String, on_foot: bool) -> Dictionary:
	if not on_foot:
		return _fail("INV_ERR_DRIVING")
	return inventory.use(item_id, stats)


## HOME の無料の水（何度でも。item は作らず水分だけ満たす＝複製・持ち出し不可）
func home_drink_water() -> Dictionary:
	if stats.hydration >= LifeStats.MAX_VALUE:
		return _fail("INV_ERR_ALREADY_FULL")
	stats.apply_effects({"hydration": LifeData.num("home.free_water_hydration", 40.0)})
	return {"ok": true, "reason_key": ""}


## HOME の非常食（ゲーム内 1 日に 1 回だけ。資金不足でも食べ物がなくならない救済）
func home_daily_ration() -> Dictionary:
	var day: int = floori(clock.get_total_elapsed_game_seconds() / float(GameClock.SECONDS_PER_DAY)) if clock != null else 0
	if day == daily_ration_day:
		return _fail("HOME_ERR_RATION_USED")
	if stats.satiety >= LifeStats.MAX_VALUE:
		return _fail("INV_ERR_ALREADY_FULL")
	daily_ration_day = day
	stats.apply_effects({"satiety": LifeData.num("home.daily_ration.item_satiety", 35.0)})
	return {"ok": true, "reason_key": ""}


# ------------------------------------------------------------------ 睡眠

func sleep_quote(kind: String, hours: float) -> Dictionary:
	var cost: int = ServiceQuotes.lodging_cost_yen(hours) if kind == "lodging" else 0
	var now_h: float = clock.get_time_of_day_hours() if clock != null else 0.0
	var wake: float = fposmod(now_h + hours, 24.0)
	return {"cost_yen": cost, "hours": hours, "wake_hour": wake, "fatigue_before": stats.fatigue,
		"fatigue_after": maxf(stats.fatigue + LifeData.num("life.per_game_hour.fatigue_gain", 3.6) * float(LifeData.dict("life.activity_multiplier.sleep").get("fatigue", -3.4)) * hours, 0.0)}


## kind: "home"（無料）/ "lodging"（有料・負債不可）
func sleep_at(facility_id: String, kind: String, hours: float) -> Dictionary:
	var def: FacilityDefinition = registry.get_by_id(facility_id) if registry != null else null
	if def == null:
		return _fail("SVC_ERR_NO_FACILITY")
	if (kind == "home" and def.facility_type != FacilityDefinition.TYPE_HOME) or (kind == "lodging" and def.facility_type != FacilityDefinition.TYPE_LODGING):
		return _fail("SVC_ERR_WRONG_FACILITY")
	if not is_finite(hours) or hours < 1.0 or hours > 12.0:
		return _fail("SLEEP_ERR_BAD_HOURS")
	if kind == "lodging" and hours < LifeData.num("rest.lodging_min_hours", 4.0) - 0.001:
		return _fail("SLEEP_ERR_BAD_HOURS")
	var eng: Dictionary = engine_off_check()
	if not bool(eng["ok"]):
		return eng
	var cost: int = ServiceQuotes.lodging_cost_yen(hours) if kind == "lodging" else 0
	if cost > 0 and not economy.can_afford(cost):
		return _fail("LODGE_ERR_FUNDS", {"cost_yen": cost})
	var tx_id: String = _next_tx("sleep")
	if not economy.begin_pending(tx_id, {"kind": "sleep", "facility_id": facility_id, "hours": hours}):
		return _fail("SVC_ERR_DUPLICATE")
	if cost > 0:
		var r: Dictionary = economy.record_expense(cost, "lodging", facility_id, "sleep %.1fh" % hours, tx_id, _dt())
		if not bool(r.get("ok", false)):
			economy.complete_pending(tx_id)
			return _fail("LODGE_ERR_FUNDS", {"cost_yen": cost})
	var hp_before: int = health.get_hp()
	var fat_before: float = stats.fatigue
	_skip(hours, "sleep")
	# 負傷回復: 軽傷は自然回復、それ以外は休息の上限（HP 50）まで。現在 HP が上限以上なら減らさない
	if health.get_stage() == HumanHealth.InjuryStage.LIGHT:
		health.health.advance_natural_regen(hours * 3600.0)
	else:
		var gain: int = ServiceQuotes.rest_hp_gain(health.get_hp(), hours)
		if gain > 0:
			health.health.set_hp(health.get_hp() + gain, "rest")
	economy.complete_pending(tx_id)
	return {"ok": true, "reason_key": "", "cost_yen": cost, "hours": hours, "hp_before": hp_before, "hp_after": health.get_hp(),
		"fatigue_before": fat_before, "fatigue_after": stats.fatigue, "tx_id": tx_id}


# ------------------------------------------------------------------ 治療

func treat_normal(facility_id: String) -> Dictionary:
	var def: FacilityDefinition = registry.get_by_id(facility_id) if registry != null else null
	if def == null or def.facility_type != FacilityDefinition.TYPE_HOSPITAL:
		return _fail("SVC_ERR_WRONG_FACILITY")
	var q: Dictionary = ServiceQuotes.treatment_quote(health.get_hp())
	if not bool(q["needed"]):
		return _fail("HOSP_ERR_HEALTHY")
	var eng: Dictionary = engine_off_check()
	if not bool(eng["ok"]):
		return eng
	var tx_id: String = _next_tx("treat")
	if not economy.begin_pending(tx_id, {"kind": "treatment", "facility_id": facility_id}):
		return _fail("SVC_ERR_DUPLICATE")
	var r: Dictionary = economy.record_rescue_expense(int(q["cost_yen"]), "hospital_treatment", facility_id, "treatment", tx_id, _dt())
	if not bool(r.get("ok", false)):
		economy.complete_pending(tx_id)
		return _fail("SVC_ERR_PAYMENT")
	var hp_before: int = health.get_hp()
	_skip(float(q["hours"]), "hospital")
	health.restore_full_by_treatment()
	stats.ensure_minimums(LifeData.num("life.discharge_min_satiety", 40.0), LifeData.num("life.discharge_min_hydration", 40.0))
	economy.complete_pending(tx_id)
	return {"ok": true, "reason_key": "", "cost_yen": int(q["cost_yen"]), "hours": float(q["hours"]), "hp_before": hp_before, "hp_after": health.get_hp(), "tx_id": tx_id}


# ------------------------------------------------------------------ 搬送先の車両移動

func _horizontal_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## 車両の搬送先候補（優先順）: [{facility_id, xform}]。最後は初期スポーン
func vehicle_destinations(prefer_repair_shop: bool) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var types: Array[String] = []
	if prefer_repair_shop:
		types.append_array([FacilityDefinition.TYPE_REPAIR_SHOP, FacilityDefinition.TYPE_HOME])
	else:
		types.append_array([FacilityDefinition.TYPE_HOME, FacilityDefinition.TYPE_REPAIR_SHOP])
	for t in types:
		if t == FacilityDefinition.TYPE_HOME:
			if home != null and home.has_valid_home():
				var hd: FacilityDefinition = home.get_home()
				out.append({"facility_id": hd.facility_id, "xform": hd.get_vehicle_park_transform()})
		else:
			for d in registry.get_by_type(t):
				if d.has_vehicle_parking:
					out.append({"facility_id": d.facility_id, "xform": d.get_vehicle_park_transform()})
					break
	out.append({"facility_id": "", "xform": spawn_transform})
	return out


## 駐車枠の横にずらした候補を順に試して安全に置く（全滅したら移動しない）
func relocate_vehicle_to(base: Transform3D) -> Dictionary:
	if vehicle == null:
		return _fail("SVC_ERR_NO_VEHICLE")
	var offsets: Array[float] = [0.0, 3.0, -3.0, 6.0, -6.0]
	for off in offsets:
		var t := Transform3D(base.basis, base.origin + base.basis.x * off)
		var res: Dictionary = vehicle.service_relocate(t, true)
		if bool(res.get("ok", false)):
			return res
	return _fail("SVC_ERR_NO_SAFE_SPOT")


## 車両を搬送先のどこかへ運ぶ。すでに 6 m 以内なら動かさず moved=false（課金しない）
func move_vehicle_to_destination(prefer_repair_shop: bool) -> Dictionary:
	if vehicle == null or vehicle.body == null:
		return {"ok": false, "moved": false, "reason_key": "SVC_ERR_NO_VEHICLE"}
	var radius: float = LifeData.num("hospital.already_parked_radius_m", RESCUE_ALREADY_PARKED_RADIUS_FALLBACK_M)
	var cur: Vector3 = vehicle.body.global_position
	for dest in vehicle_destinations(prefer_repair_shop):
		var xf: Transform3D = dest["xform"]
		if _horizontal_distance(cur, xf.origin) <= radius:
			# すでに搬送先にある: 動かさず、エンジンだけ止める
			vehicle.service_relocate(vehicle.body.global_transform, true)
			return {"ok": true, "moved": false, "distance_m": 0.0, "facility_id": str(dest["facility_id"])}
		var dist: float = _horizontal_distance(cur, xf.origin)
		var res: Dictionary = relocate_vehicle_to(xf)
		if bool(res.get("ok", false)):
			return {"ok": true, "moved": true, "distance_m": dist, "facility_id": str(dest["facility_id"])}
	return {"ok": false, "moved": false, "reason_key": "SVC_ERR_NO_SAFE_SPOT"}


# ------------------------------------------------------------------ 救急搬送（HP0）

## info: PlayerHealthSystem.get_incapacitation_info()。HP0 の 1 回につき 1 回だけ実行する。
func perform_rescue(info: Dictionary) -> Dictionary:
	var event_id: String = str(info.get("event_id", ""))
	# 搬送は HP 0 のときだけ。退院後の再実行・同一イベントの二重請求を防ぐ
	if health.get_hp() > 0 or (event_id != "" and event_id == _last_rescue_event and health.is_incapacitated() == false):
		return _fail("SVC_ERR_DUPLICATE")
	var hospitals: Array[FacilityDefinition] = []
	if registry != null:
		hospitals = registry.get_by_type(FacilityDefinition.TYPE_HOSPITAL)
	if hospitals.is_empty():
		return _fail("SVC_ERR_NO_FACILITY")
	var hospital: FacilityDefinition = hospitals[0]
	var base: String = _next_tx("rescue")
	if not economy.begin_pending(base, {"kind": "rescue", "event_id": event_id}):
		return _fail("SVC_ERR_DUPLICATE")
	_last_rescue_event = event_id
	var involved: bool = bool(info.get("owned_vehicle_involved", false))
	# 搬送（車両）: 事故に関与していれば整備工場、していなければ HOME。損傷は回復しない
	var moved: Dictionary = move_vehicle_to_destination(involved)
	var tow_dist: float = float(moved.get("distance_m", 0.0)) if bool(moved.get("moved", false)) else -1.0
	var q: Dictionary = ServiceQuotes.rescue_quote(tow_dist)
	var dt: Dictionary = _dt()
	var charged: int = 0
	var r1: Dictionary = economy.record_rescue_expense(int(q["transport_yen"]), "rescue_transport", hospital.facility_id, "rescue transport", base + "_transport", dt)
	if bool(r1.get("ok", false)):
		charged += int(q["transport_yen"])
	var r2: Dictionary = economy.record_rescue_expense(int(q["treatment_yen"]), "hospital_treatment", hospital.facility_id, "emergency treatment", base + "_treatment", dt)
	if bool(r2.get("ok", false)):
		charged += int(q["treatment_yen"])
	var tow_charged: int = 0
	if tow_dist >= 0.0 and int(q["tow_yen"]) > 0:
		var r3: Dictionary = economy.record_rescue_expense(int(q["tow_yen"]), "roadside_tow", str(moved.get("facility_id", "")), "vehicle transfer", base + "_tow", dt)
		if bool(r3.get("ok", false)):
			tow_charged = int(q["tow_yen"])
			charged += tow_charged
	# 手元の荷物は車両へ戻す（事故時も荷物は失われない）
	if jobs != null and cargo != null:
		jobs.return_carried(cargo)
	_skip(float(q["hours"]), "hospital")
	health.restore_full_by_treatment()
	stats.ensure_minimums(LifeData.num("life.discharge_min_satiety", 40.0), LifeData.num("life.discharge_min_hydration", 40.0))
	if place_player_on_foot.is_valid():
		place_player_on_foot.call(hospital.get_player_spawn_transform())
	economy.complete_pending(base)
	return {"ok": true, "reason_key": "", "charged_yen": charged, "transport_yen": int(q["transport_yen"]), "treatment_yen": int(q["treatment_yen"]),
		"tow_yen": tow_charged, "hours": float(q["hours"]), "vehicle_moved": bool(moved.get("moved", false)),
		"vehicle_destination_id": str(moved.get("facility_id", "")), "vehicle_to_repair_shop": involved, "tx_id": base}


# ------------------------------------------------------------------ 修理

func near_facility(facility_id: String) -> bool:
	var def: FacilityDefinition = registry.get_by_id(facility_id) if registry != null else null
	if def == null or vehicle == null or vehicle.body == null:
		return false
	return _horizontal_distance(vehicle.body.global_position, def.interaction_position) <= NEAR_FACILITY_M


func repair(facility_id: String, parts: Array) -> Dictionary:
	var def: FacilityDefinition = registry.get_by_id(facility_id) if registry != null else null
	if def == null or def.facility_type != FacilityDefinition.TYPE_REPAIR_SHOP:
		return _fail("SVC_ERR_WRONG_FACILITY")
	if damage == null or damage.state == null:
		return _fail("SVC_ERR_NO_VEHICLE")
	if not near_facility(facility_id):
		return _fail("REPAIR_ERR_VEHICLE_FAR")
	var eng: Dictionary = engine_off_check()
	if not bool(eng["ok"]):
		return eng
	var q: Dictionary = ServiceQuotes.repair_quote(damage.state, parts)
	if not bool(q["needs_repair"]):
		return _fail("REPAIR_ERR_NOTHING")
	var tx_id: String = _next_tx("repair")
	if not economy.begin_pending(tx_id, {"kind": "repair", "facility_id": facility_id}):
		return _fail("SVC_ERR_DUPLICATE")
	var r: Dictionary = economy.record_rescue_expense(int(q["total_cost_yen"]), "vehicle_repair", facility_id, "repair", tx_id, _dt())
	if not bool(r.get("ok", false)):
		economy.complete_pending(tx_id)
		return _fail("SVC_ERR_PAYMENT")
	_skip(float(q["hours"]), "repair")
	for item in q["items"] as Array:
		damage.repair_part(str((item as Dictionary)["part"]), "repair")
	economy.complete_pending(tx_id)
	return {"ok": true, "reason_key": "", "cost_yen": int(q["total_cost_yen"]), "hours": float(q["hours"]), "parts": (q["items"] as Array).size(), "tx_id": tx_id}


# ------------------------------------------------------------------ ロードサービス

func tow_quote(to_repair_shop: bool) -> Dictionary:
	if vehicle == null or vehicle.body == null:
		return {"ok": false}
	var dests: Array[Dictionary] = vehicle_destinations(to_repair_shop)
	if dests.is_empty():
		return {"ok": false}
	var xf: Transform3D = dests[0]["xform"]
	var d: float = _horizontal_distance(vehicle.body.global_position, xf.origin)
	return {"ok": true, "distance_m": d, "cost_yen": ServiceQuotes.tow_cost_yen(d), "hours": LifeData.num("roadside.tow_hours", 1.0), "facility_id": str(dests[0]["facility_id"])}


## 車両を整備工場または HOME へ運ぶ。搬送のみで損傷は回復しない。移動できなかったときは課金しない。
func tow_vehicle(to_repair_shop: bool, player_in_vehicle: bool) -> Dictionary:
	if vehicle == null or vehicle.body == null:
		return _fail("SVC_ERR_NO_VEHICLE")
	if not vehicle.is_stationary() or vehicle.get_horizontal_speed_mps() > 0.5:
		return _fail("RS_ERR_MOVING")
	var eng: Dictionary = engine_off_check()
	if not bool(eng["ok"]):
		return eng
	var dests: Array[Dictionary] = vehicle_destinations(to_repair_shop)
	var primary: Transform3D = dests[0]["xform"]
	var primary_id: String = str(dests[0]["facility_id"])
	var cur: Vector3 = vehicle.body.global_position
	var radius: float = LifeData.num("hospital.already_parked_radius_m", RESCUE_ALREADY_PARKED_RADIUS_FALLBACK_M)
	if _horizontal_distance(cur, primary.origin) <= radius:
		return _fail("RS_ERR_ALREADY_THERE")
	var dist: float = _horizontal_distance(cur, primary.origin)
	var tx_id: String = _next_tx("tow")
	if not economy.begin_pending(tx_id, {"kind": "tow", "facility_id": primary_id}):
		return _fail("SVC_ERR_DUPLICATE")
	# 先に安全な移動を確定し、成功したときだけ課金する
	var moved: Dictionary = relocate_vehicle_to(primary)
	if not bool(moved.get("ok", false)):
		economy.complete_pending(tx_id)
		return _fail("SVC_ERR_NO_SAFE_SPOT")
	var cost: int = ServiceQuotes.tow_cost_yen(dist)
	var r: Dictionary = economy.record_rescue_expense(cost, "roadside_tow", primary_id, "tow", tx_id, _dt())
	_skip(LifeData.num("roadside.tow_hours", 1.0), "tow")
	economy.complete_pending(tx_id)
	return {"ok": bool(r.get("ok", false)), "reason_key": "" if bool(r.get("ok", false)) else "SVC_ERR_PAYMENT", "cost_yen": cost, "distance_m": dist, "facility_id": primary_id, "tx_id": tx_id}


func emergency_fuel_check() -> Dictionary:
	if vehicle == null or vehicle.get_fuel_system() == null:
		return _fail("SVC_ERR_NO_VEHICLE")
	var fs: FuelSystem = vehicle.get_fuel_system()
	var price: float = float(fuel_price_provider.call()) if fuel_price_provider.is_valid() else 175.0
	var bal: int = economy.get_balance_yen()
	var affordable: float = (float(bal) / price) if (bal > 0 and price > 0.0) else 0.0
	return ServiceQuotes.emergency_fuel_eligible(fs.get_fuel_l(), minf(affordable, fs.get_missing_fuel_l()), fs.get_missing_fuel_l())


func emergency_fuel() -> Dictionary:
	var chk: Dictionary = emergency_fuel_check()
	if not bool(chk["ok"]):
		return chk
	var eng: Dictionary = engine_off_check()
	if not bool(eng["ok"]):
		return eng
	var fs: FuelSystem = vehicle.get_fuel_system()
	var tx_id: String = _next_tx("efuel")
	if not economy.begin_pending(tx_id, {"kind": "emergency_fuel"}):
		return _fail("SVC_ERR_DUPLICATE")
	var cost: int = ServiceQuotes.emergency_fuel_cost_yen()
	var r: Dictionary = economy.record_rescue_expense(cost, "emergency_fuel", "", "emergency fuel", tx_id, _dt())
	if not bool(r.get("ok", false)):
		economy.complete_pending(tx_id)
		return _fail("SVC_ERR_PAYMENT")
	var added: float = fs.add_fuel_l(LifeData.num("roadside.emergency_fuel_l", 5.0))
	_skip(LifeData.num("roadside.emergency_fuel_hours", 0.25), "refuel")
	economy.complete_pending(tx_id)
	return {"ok": true, "reason_key": "", "cost_yen": cost, "added_l": added, "tx_id": tx_id}


# ------------------------------------------------------------------ 納品

func deliver(facility_id: String) -> Dictionary:
	return jobs.deliver(facility_id, economy, _dt())


func export_state() -> Dictionary:
	return {"tx_seq": tx_seq, "daily_ration_day": daily_ration_day, "last_rescue_event": _last_rescue_event}


func restore_state(d: Dictionary) -> void:
	var seq: Variant = d.get("tx_seq", 0)
	tx_seq = clampi(int(seq) if (seq is int or seq is float) else 0, 0, 1000000000)
	var dr: Variant = d.get("daily_ration_day", -1)
	daily_ration_day = clampi(int(dr) if (dr is int or dr is float) else -1, -1, 1000000000)
	_last_rescue_event = str(d.get("last_rescue_event", ""))
