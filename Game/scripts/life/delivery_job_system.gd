class_name DeliveryJobSystem
extends RefCounted
## 配送バイト（Phase 9-F）。同時に受けられる案件は 1 件で、その中に複数の荷物・複数の配送先を持つ。
## 荷物の状態: staged（配送センター）→ cargo（車両積載）→ carried（徒歩で持ち運び）→ delivered（納品済み・報酬支払い済み）
## - 受注料・制限時間は設けない。配送順序はプレイヤーが自由に決める（どの荷物をどの順で取り出してもよい）。
## - 報酬は納品 1 件ごとに tx_id = "delivery_<parcel_id>" で一度だけ支払う（二重受取は経済側の重複検査でも止まる）。
## - 案件・荷物の状態はすべて Dictionary で export/restore でき、9-G のセーブ v2 にそのまま入る。

signal job_changed

const STATUS_STAGED := "staged"
const STATUS_CARGO := "cargo"
const STATUS_CARRIED := "carried"
const STATUS_DELIVERED := "delivered"
const PAID_HISTORY_MAX: int = 400

var _job: Dictionary = {}
var _seq: int = 0
var _carried_id: String = ""
var _paid_ids: Dictionary = {}


static func sanitize_parcel(src: Dictionary) -> Dictionary:
	var pid: String = str(src.get("parcel_id", "")).strip_edges()
	if pid == "":
		return {}
	var w: float = float(src.get("weight_kg", 0.0)) if (src.get("weight_kg", 0.0) is int or src.get("weight_kg", 0.0) is float) else 0.0
	var v: float = float(src.get("volume_m3", 0.0)) if (src.get("volume_m3", 0.0) is int or src.get("volume_m3", 0.0) is float) else 0.0
	var r: int = int(src.get("reward_yen", 0)) if (src.get("reward_yen", 0) is int or src.get("reward_yen", 0) is float) else 0
	return {
		"parcel_id": pid,
		"job_id": str(src.get("job_id", "")),
		"dest_facility_id": str(src.get("dest_facility_id", "")),
		"content_key": str(src.get("content_key", "")),
		"reward_yen": clampi(r, 0, 100000),
		"weight_kg": clampf(w if is_finite(w) else 0.0, 0.0, 500.0),
		"volume_m3": clampf(v if is_finite(v) else 0.0, 0.0, 10.0),
		"status": str(src.get("status", STATUS_STAGED)),
	}


func has_active() -> bool:
	return not _job.is_empty()


func get_job() -> Dictionary:
	return _job.duplicate(true)


func get_job_id() -> String:
	return str(_job.get("job_id", ""))


func get_carried_id() -> String:
	return _carried_id


func get_carried_parcel() -> Dictionary:
	return get_parcel(_carried_id) if _carried_id != "" else {}


func get_parcel(parcel_id: String) -> Dictionary:
	var parcels: Dictionary = _job.get("parcels", {}) as Dictionary
	var p: Variant = parcels.get(parcel_id, {})
	return (p as Dictionary).duplicate(true) if p is Dictionary else {}


func get_parcels() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _job.is_empty():
		return out
	var parcels: Dictionary = _job["parcels"] as Dictionary
	for id in _job["order"] as Array:
		if parcels.has(id):
			out.append((parcels[id] as Dictionary).duplicate(true))
	return out


func get_staged_parcels() -> Array:
	var out: Array = []
	for p in get_parcels():
		if str(p["status"]) == STATUS_STAGED:
			out.append(p)
	return out


## {delivered, total, earned_yen, total_reward_yen, weight_kg(未配送の重量)}
func get_progress() -> Dictionary:
	var delivered: int = 0
	var earned: int = 0
	var total_reward: int = 0
	var remaining_w: float = 0.0
	var ps: Array[Dictionary] = get_parcels()
	for p in ps:
		total_reward += int(p["reward_yen"])
		if str(p["status"]) == STATUS_DELIVERED:
			delivered += 1
			earned += int(p["reward_yen"])
		else:
			remaining_w += float(p["weight_kg"])
	return {"delivered": delivered, "total": ps.size(), "earned_yen": earned, "total_reward_yen": total_reward, "remaining_weight_kg": remaining_w}


## 未配送の配送先施設（地図表示用・重複なし）
func get_open_destinations() -> Array[String]:
	var out: Array[String] = []
	for p in get_parcels():
		if str(p["status"]) != STATUS_DELIVERED and not out.has(str(p["dest_facility_id"])):
			out.append(str(p["dest_facility_id"]))
	return out


## 受注。facility_resolver.call(dest_type: String) -> facility_id（空なら受注失敗）。
## cargo は容量の事前検査にだけ使う（まだ積まない）。
func accept(template_id: String, facility_resolver: Callable, cargo: CargoHold) -> Dictionary:
	if has_active():
		return {"ok": false, "reason_key": "JOB_ERR_ALREADY_ACTIVE"}
	var tpl: Dictionary = LifeData.job(template_id)
	if tpl.is_empty():
		return {"ok": false, "reason_key": "JOB_ERR_UNKNOWN"}
	var seq: int = _seq + 1
	var job_id: String = "job_%d" % seq
	var parcels: Dictionary = {}
	var order: Array = []
	var idx: int = 0
	var raw_parcels: Variant = tpl.get("parcels", [])
	if not (raw_parcels is Array) or (raw_parcels as Array).is_empty():
		return {"ok": false, "reason_key": "JOB_ERR_UNKNOWN"}
	for rp in raw_parcels as Array:
		var src: Dictionary = rp as Dictionary
		var dest: String = str(facility_resolver.call(str(src.get("dest_type", "")))) if facility_resolver.is_valid() else ""
		if dest == "":
			return {"ok": false, "reason_key": "JOB_ERR_NO_DESTINATION"}
		idx += 1
		var pid: String = "%s_p%d" % [job_id, idx]
		var p: Dictionary = sanitize_parcel({
			"parcel_id": pid, "job_id": job_id, "dest_facility_id": dest,
			"content_key": src.get("content_key", ""), "reward_yen": src.get("reward_yen", 0),
			"weight_kg": src.get("weight_kg", 0.0), "volume_m3": src.get("volume_m3", 0.0), "status": STATUS_STAGED,
		})
		parcels[pid] = p
		order.append(pid)
	if cargo != null:
		var fit: Dictionary = cargo.can_fit(parcels.values())
		if not bool(fit["ok"]):
			return {"ok": false, "reason_key": str(fit["reason_key"])}
	_seq = seq
	_job = {"job_id": job_id, "template_id": template_id, "name_key": str(tpl.get("name_key", "")), "parcels": parcels, "order": order}
	_carried_id = ""
	job_changed.emit()
	return {"ok": true, "reason_key": "", "job_id": job_id}


## 配送センターの荷物をすべて車両へ積む（全部載るときだけ・原子的）
func load_into_cargo(cargo: CargoHold) -> Dictionary:
	if not has_active():
		return {"ok": false, "reason_key": "JOB_ERR_NONE"}
	var staged: Array = get_staged_parcels()
	if staged.is_empty():
		return {"ok": false, "reason_key": "JOB_ERR_NOTHING_TO_LOAD"}
	var res: Dictionary = cargo.load_parcels(staged)
	if not bool(res["ok"]):
		return res
	for p in staged:
		_set_status(str((p as Dictionary)["parcel_id"]), STATUS_CARGO)
	job_changed.emit()
	return {"ok": true, "reason_key": "", "loaded": staged.size()}


## 車両から取り出して持ち運ぶ（同時に 1 個まで）
func take_out(parcel_id: String, cargo: CargoHold) -> Dictionary:
	if not has_active():
		return {"ok": false, "reason_key": "JOB_ERR_NONE"}
	if _carried_id != "":
		return {"ok": false, "reason_key": "JOB_ERR_ALREADY_CARRYING"}
	if not cargo.has_parcel(parcel_id) or str(get_parcel(parcel_id).get("status", "")) != STATUS_CARGO:
		return {"ok": false, "reason_key": "JOB_ERR_NOT_IN_CARGO"}
	var taken: Dictionary = cargo.take_out(parcel_id)
	if taken.is_empty():
		return {"ok": false, "reason_key": "JOB_ERR_NOT_IN_CARGO"}
	_set_status(parcel_id, STATUS_CARRIED)
	_carried_id = parcel_id
	job_changed.emit()
	return {"ok": true, "reason_key": "", "parcel_id": parcel_id}


## 持っている荷物を車両へ戻す（乗車時・搬送時・案件キャンセル前）
func return_carried(cargo: CargoHold) -> Dictionary:
	if _carried_id == "":
		return {"ok": true, "reason_key": "", "returned": 0}
	var p: Dictionary = get_parcel(_carried_id)
	if p.is_empty():
		_carried_id = ""
		return {"ok": true, "reason_key": "", "returned": 0}
	var res: Dictionary = cargo.load_parcels([p])
	if not bool(res["ok"]):
		return res
	_set_status(_carried_id, STATUS_CARGO)
	_carried_id = ""
	job_changed.emit()
	return {"ok": true, "reason_key": "", "returned": 1}


## 配送先カウンターでの納品。持っている荷物の宛先がこの施設のときだけ。報酬は 1 回だけ。
func deliver(facility_id: String, economy: EconomySystem, game_datetime: Dictionary = {}) -> Dictionary:
	if _carried_id == "":
		return {"ok": false, "reason_key": "JOB_ERR_NOT_CARRYING"}
	var p: Dictionary = get_parcel(_carried_id)
	if p.is_empty() or str(p["status"]) != STATUS_CARRIED:
		return {"ok": false, "reason_key": "JOB_ERR_NOT_CARRYING"}
	if str(p["dest_facility_id"]) != facility_id:
		return {"ok": false, "reason_key": "JOB_ERR_WRONG_DESTINATION"}
	var tx_id: String = "delivery_%s" % str(p["parcel_id"])
	if _paid_ids.has(tx_id) or economy.has_transaction_id(tx_id):
		return {"ok": false, "reason_key": "JOB_ERR_ALREADY_PAID"}
	var reward: int = int(p["reward_yen"])
	if reward > 0:
		var r: Dictionary = economy.record_income(reward, "delivery_reward", facility_id, str(p["parcel_id"]), tx_id, game_datetime)
		if not bool(r.get("ok", false)):
			return {"ok": false, "reason_key": "JOB_ERR_PAYMENT_FAILED"}
	_paid_ids[tx_id] = true
	_trim_paid()
	_set_status(str(p["parcel_id"]), STATUS_DELIVERED)
	_carried_id = ""
	var prog: Dictionary = get_progress()
	var completed: bool = int(prog["delivered"]) >= int(prog["total"])
	var finished: Dictionary = {}
	if completed:
		finished = _job.duplicate(true)
		_job = {}
	job_changed.emit()
	return {"ok": true, "reason_key": "", "reward_yen": reward, "completed": completed, "job": finished}


## 案件キャンセル。未配送の荷物は車両・手元から回収して配送センターへ返却する（報酬済みの分は戻さない）
func cancel(cargo: CargoHold) -> Dictionary:
	if not has_active():
		return {"ok": false, "reason_key": "JOB_ERR_NONE"}
	var returned: int = 0
	for p in get_parcels():
		if str(p["status"]) != STATUS_DELIVERED:
			returned += 1
	cargo.remove_job(get_job_id())
	_carried_id = ""
	_job = {}
	job_changed.emit()
	return {"ok": true, "reason_key": "", "returned": returned}


func _set_status(parcel_id: String, status: String) -> void:
	var parcels: Dictionary = _job.get("parcels", {}) as Dictionary
	if parcels.has(parcel_id):
		(parcels[parcel_id] as Dictionary)["status"] = status


func _trim_paid() -> void:
	while _paid_ids.size() > PAID_HISTORY_MAX:
		_paid_ids.erase(_paid_ids.keys()[0])


func reset() -> void:
	_job = {}
	_carried_id = ""
	_paid_ids.clear()
	_seq = 0
	job_changed.emit()


func export_state() -> Dictionary:
	return {
		"seq": _seq,
		"job": _job.duplicate(true),
		"carried_id": _carried_id,
		"paid_ids": _paid_ids.keys(),
	}


## 復元時は整合性を検査する（壊れた案件は破棄＝報酬は出ない・二重にもならない）。
## cargo 側の復元内容と矛盾する荷物は staged へ戻さず「cargo にない荷物は未配送のまま carried 解除」ではなく、
## 保守的に: cargo 状態の荷物が cargo にない場合は staged 扱い（配送センター預かり）にして再積載できるようにする。
func restore_state(d: Dictionary, cargo: CargoHold = null) -> void:
	_job = {}
	_carried_id = ""
	_paid_ids.clear()
	var seq_v: Variant = d.get("seq", 0)
	_seq = clampi(int(seq_v) if (seq_v is int or seq_v is float) else 0, 0, 1000000000)
	var paid: Variant = d.get("paid_ids", [])
	if paid is Array:
		for v in paid:
			if str(v) != "":
				_paid_ids[str(v)] = true
	var raw_job: Variant = d.get("job", {})
	if raw_job is Dictionary and not (raw_job as Dictionary).is_empty():
		var rj: Dictionary = raw_job as Dictionary
		var parcels: Dictionary = {}
		var order: Array = []
		var raw_parcels: Variant = rj.get("parcels", {})
		var raw_order: Variant = rj.get("order", [])
		if raw_parcels is Dictionary and raw_order is Array:
			for id in raw_order as Array:
				var src: Variant = (raw_parcels as Dictionary).get(id, null)
				if not (src is Dictionary):
					continue
				var p: Dictionary = sanitize_parcel(src as Dictionary)
				if p.is_empty() or parcels.has(str(p["parcel_id"])):
					continue
				if not [STATUS_STAGED, STATUS_CARGO, STATUS_CARRIED, STATUS_DELIVERED].has(str(p["status"])):
					p["status"] = STATUS_STAGED
				# 支払い済みの荷物は必ず納品済み扱い（報酬の再取得を防ぐ）
				if _paid_ids.has("delivery_%s" % str(p["parcel_id"])):
					p["status"] = STATUS_DELIVERED
				parcels[str(p["parcel_id"])] = p
				order.append(str(p["parcel_id"]))
		if not parcels.is_empty():
			_job = {"job_id": str(rj.get("job_id", "job_0")), "template_id": str(rj.get("template_id", "")), "name_key": str(rj.get("name_key", "")), "parcels": parcels, "order": order}
			# 手元の荷物は復元時に車両へ戻す（ロードで手元にある状態は再現しない）
			for id in order:
				var pp: Dictionary = parcels[id] as Dictionary
				if str(pp["status"]) == STATUS_CARRIED:
					pp["status"] = STATUS_CARGO
				if str(pp["status"]) == STATUS_CARGO and cargo != null and not cargo.has_parcel(str(id)):
					# 積載復元と矛盾: 積載側が正本。載っていなければ配送センター預かりへ戻す
					pp["status"] = STATUS_STAGED
			var prog: Dictionary = get_progress()
			if int(prog["total"]) > 0 and int(prog["delivered"]) >= int(prog["total"]):
				_job = {}
	job_changed.emit()
