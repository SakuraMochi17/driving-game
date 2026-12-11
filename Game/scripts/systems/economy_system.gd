class_name EconomySystem
extends RefCounted
## 経済システム（v0.0.6）
## 所持金（円・整数管理）、収入/支出の取引履歴、残高不足防止、同一 tx_id 重複決済防止、
## 開発用残高調整（通常取引とは明確に分離）、およびセーブ/ロード連携を提供する。

signal balance_changed(new_balance: int, delta: int)
signal transaction_recorded(tx: Dictionary)

## 初期所持金（円・整数）
const INITIAL_BALANCE_YEN: int = 30000
## 負の残高（負債）を許可する救済サービスの取引種別（Phase 9-F）。これ以外の支出は絶対に残高を 0 未満にしない。
## 負債は残高のマイナスとして持つだけで、利息・返済期限は設けない。収入は通常どおり加算され、そのまま返済になる。
const RESCUE_TX_TYPES: Array[String] = ["rescue_transport", "hospital_treatment", "vehicle_repair", "roadside_tow", "emergency_fuel"]
## 負債の下限（壊れたセーブ・異常値の防止。通常プレイでは到達しない）
const MIN_BALANCE_YEN: int = -10000000
const MAX_BALANCE_YEN: int = 1000000000
## 取引履歴の最大保持件数（重複決済防止用 ID 台帳は履歴上限を超えても保持する）
const MAX_TRANSACTION_HISTORY: int = 500

var _balance_yen: int = INITIAL_BALANCE_YEN
var _transaction_history: Array[Dictionary] = []
var _recorded_tx_ids: Dictionary = {}
var _tx_counter: int = 0
## 複数工程のサービス（搬送・治療・修理）の進行中記録。tx_id ごとに 1 件。完了で消える（Phase 9-F、セーブは 9-G）
var _pending_tx: Dictionary = {}


func reset_to_initial() -> void:
	var prev_balance: int = _balance_yen
	_balance_yen = INITIAL_BALANCE_YEN
	_transaction_history.clear()
	_recorded_tx_ids.clear()
	_pending_tx.clear()
	_tx_counter = 0
	balance_changed.emit(_balance_yen, _balance_yen - prev_balance)


func get_balance_yen() -> int:
	return _balance_yen


func can_afford(amount_yen: int) -> bool:
	if amount_yen < 0:
		return false
	return _balance_yen >= amount_yen


func get_transaction_history() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for tx in _transaction_history:
		result.append(tx.duplicate(true))
	return result


func has_transaction_id(tx_id: String) -> bool:
	if tx_id.strip_edges() == "":
		return false
	return _recorded_tx_ids.has(tx_id)


func record_income(
	amount_yen: int,
	tx_type: String,
	facility_id: String,
	note: String = "",
	tx_id: String = "",
	game_datetime: Dictionary = {}
) -> Dictionary:
	return _record_transaction(true, amount_yen, tx_type, facility_id, note, tx_id, game_datetime)


func record_expense(
	amount_yen: int,
	tx_type: String,
	facility_id: String,
	note: String = "",
	tx_id: String = "",
	game_datetime: Dictionary = {}
) -> Dictionary:
	return _record_transaction(false, amount_yen, tx_type, facility_id, note, tx_id, game_datetime)


## 救済サービス（救急搬送・治療・修理・レッカー・緊急給油）の支出。負の残高を許可する。
## tx_type が許可リストにない場合は拒否（通常の買い物・給油・宿泊が負債を作れない）。
func record_rescue_expense(
	amount_yen: int,
	tx_type: String,
	facility_id: String,
	note: String = "",
	tx_id: String = "",
	game_datetime: Dictionary = {}
) -> Dictionary:
	if not RESCUE_TX_TYPES.has(tx_type.strip_edges()):
		return _make_result(false, "NOT_RESCUE_TYPE", {})
	return _record_transaction(false, amount_yen, tx_type, facility_id, note, tx_id, game_datetime, true)


## 負債状態か（残高が 0 未満）
func is_in_debt() -> bool:
	return _balance_yen < 0


func get_debt_yen() -> int:
	return maxi(-_balance_yen, 0)


## --- 進行中サービスの記録（二重適用防止）---
## begin: 同じ tx_id がすでに決済済み・進行中なら false（呼び出し側は何もしない）
func begin_pending(tx_id: String, plan: Dictionary) -> bool:
	var id: String = tx_id.strip_edges()
	if id == "" or _recorded_tx_ids.has(id) or _pending_tx.has(id):
		return false
	_pending_tx[id] = plan.duplicate(true)
	return true


func complete_pending(tx_id: String) -> void:
	_pending_tx.erase(tx_id.strip_edges())


func has_pending(tx_id: String) -> bool:
	return _pending_tx.has(tx_id.strip_edges())


func get_pending_ids() -> Array[String]:
	var out: Array[String] = []
	for k in _pending_tx.keys():
		out.append(str(k))
	return out


func get_pending_plan(tx_id: String) -> Dictionary:
	var p: Variant = _pending_tx.get(tx_id.strip_edges(), {})
	return (p as Dictionary).duplicate(true) if p is Dictionary else {}


func _record_transaction(
	is_income: bool,
	amount_yen: int,
	tx_type: String,
	facility_id: String,
	note: String,
	tx_id: String,
	game_datetime: Dictionary,
	allow_negative: bool = false
) -> Dictionary:
	# 負額・0円取引を安全に拒否（残高・履歴を汚染しない）
	if amount_yen < 0:
		return _make_result(false, "INVALID_AMOUNT", {})
	if amount_yen == 0:
		return _make_result(false, "ZERO_AMOUNT", {})

	var cleaned_tx_id: String = tx_id.strip_edges()
	if cleaned_tx_id != "" and _recorded_tx_ids.has(cleaned_tx_id):
		return _make_result(false, "DUPLICATE_TRANSACTION", {})

	if not is_income and not allow_negative and amount_yen > _balance_yen:
		return _make_result(false, "INSUFFICIENT_FUNDS", {})

	_tx_counter += 1
	var resolved_tx_id: String = cleaned_tx_id
	if resolved_tx_id == "":
		resolved_tx_id = "tx_%d_%d" % [int(Time.get_unix_time_from_system()), _tx_counter]
		while _recorded_tx_ids.has(resolved_tx_id):
			_tx_counter += 1
			resolved_tx_id = "tx_%d_%d" % [int(Time.get_unix_time_from_system()), _tx_counter]

	var signed_amount: int = amount_yen if is_income else -amount_yen
	var next_balance: int = _balance_yen + signed_amount
	if next_balance < 0 and not allow_negative:
		return _make_result(false, "INSUFFICIENT_FUNDS", {})
	if next_balance < MIN_BALANCE_YEN or next_balance > MAX_BALANCE_YEN:
		return _make_result(false, "BALANCE_OUT_OF_RANGE", {})

	_balance_yen = next_balance
	var resolved_type: String = tx_type.strip_edges()
	if resolved_type == "":
		resolved_type = "income" if is_income else "expense"

	var tx: Dictionary = {
		"tx_id": resolved_tx_id,
		"tx_type": resolved_type,
		"facility_id": facility_id,
		"amount_yen": signed_amount,
		"balance_after": _balance_yen,
		"datetime": _normalize_datetime(game_datetime),
		"note": note,
	}

	_recorded_tx_ids[resolved_tx_id] = true
	_transaction_history.append(tx)
	if _transaction_history.size() > MAX_TRANSACTION_HISTORY:
		_transaction_history.remove_at(0)

	balance_changed.emit(_balance_yen, signed_amount)
	transaction_recorded.emit(tx.duplicate(true))
	return _make_result(true, "", tx.duplicate(true))


## -----------------------------------------------------------------------------
## 開発用残高操作（通常取引履歴とは明確に分離、負残高は防止）
## -----------------------------------------------------------------------------

func dev_set_balance_yen(amount_yen: int) -> int:
	var clamped: int = maxi(amount_yen, 0)
	var delta: int = clamped - _balance_yen
	_balance_yen = clamped
	balance_changed.emit(_balance_yen, delta)
	return _balance_yen


## 開発用: 負債テスト用に負の残高も直接設定できる（通常取引・履歴とは分離）
func dev_force_balance_yen(amount_yen: int) -> int:
	var prev: int = _balance_yen
	_balance_yen = clampi(amount_yen, MIN_BALANCE_YEN, MAX_BALANCE_YEN)
	balance_changed.emit(_balance_yen, _balance_yen - prev)
	return _balance_yen


func dev_add_balance_yen(delta_yen: int) -> int:
	return dev_set_balance_yen(maxi(_balance_yen + delta_yen, 0))


## -----------------------------------------------------------------------------
## セーブ / ロード連携
## -----------------------------------------------------------------------------

func export_save_state() -> Dictionary:
	var history_serialized: Array = []
	for tx in _transaction_history:
		history_serialized.append(tx.duplicate(true))
	var recorded_ids: Array = []
	for key in _recorded_tx_ids.keys():
		recorded_ids.append(str(key))
	return {
		"balance_yen": _balance_yen,
		"transaction_history": history_serialized,
		"recorded_tx_ids": recorded_ids,
		"next_tx_seq": _tx_counter,
		"pending_tx": _pending_tx.duplicate(true),
	}


func apply_save_state(data: Dictionary) -> void:
	var prev_balance: int = _balance_yen
	# Phase 9-F: 救済サービスによる負債（負の残高）をそのまま復元する。異常値だけ範囲内へ丸める
	_balance_yen = clampi(_to_int(data.get("balance_yen", INITIAL_BALANCE_YEN), INITIAL_BALANCE_YEN), MIN_BALANCE_YEN, MAX_BALANCE_YEN)
	_transaction_history.clear()
	_recorded_tx_ids.clear()
	_pending_tx.clear()
	var raw_pending: Variant = data.get("pending_tx", {})
	if raw_pending is Dictionary:
		for k in (raw_pending as Dictionary).keys():
			var pv: Variant = (raw_pending as Dictionary)[k]
			if pv is Dictionary and str(k).strip_edges() != "":
				_pending_tx[str(k).strip_edges()] = (pv as Dictionary).duplicate(true)

	var raw_history: Variant = data.get("transaction_history", [])
	if raw_history is Array:
		for item in raw_history:
			if not (item is Dictionary):
				continue
			var src := item as Dictionary
			var tx_id: String = str(src.get("tx_id", "")).strip_edges()
			var dt_raw: Variant = src.get("datetime", {})
			var dt_dict: Dictionary = dt_raw as Dictionary if dt_raw is Dictionary else {}
			var normalized_tx: Dictionary = {
				"tx_id": tx_id,
				"tx_type": str(src.get("tx_type", "")),
				"facility_id": str(src.get("facility_id", "")),
				"amount_yen": _to_int(src.get("amount_yen", 0), 0),
				"balance_after": clampi(_to_int(src.get("balance_after", 0), 0), MIN_BALANCE_YEN, MAX_BALANCE_YEN),
				"datetime": _normalize_datetime(dt_dict),
				"note": str(src.get("note", "")),
			}
			_transaction_history.append(normalized_tx)
			if tx_id != "":
				_recorded_tx_ids[tx_id] = true

	var raw_ids: Variant = data.get("recorded_tx_ids", [])
	if raw_ids is Array:
		for id_val in raw_ids:
			var id_str: String = str(id_val).strip_edges()
			if id_str != "":
				_recorded_tx_ids[id_str] = true

	var saved_seq: int = _to_int(data.get("next_tx_seq", _transaction_history.size()), _transaction_history.size())
	_tx_counter = maxi(saved_seq, _transaction_history.size())
	balance_changed.emit(_balance_yen, _balance_yen - prev_balance)


func _make_result(ok: bool, reason: String, tx: Dictionary) -> Dictionary:
	return {
		"ok": ok,
		"reason": reason,
		"transaction": tx,
		"balance_after": _balance_yen,
	}


func _normalize_datetime(raw: Dictionary) -> Dictionary:
	return {
		"year": _to_int(raw.get("year", 0), 0),
		"month": _to_int(raw.get("month", 0), 0),
		"day": _to_int(raw.get("day", 0), 0),
		"hour": _to_int(raw.get("hour", 0), 0),
		"minute": _to_int(raw.get("minute", 0), 0),
		"second": _to_int(raw.get("second", 0), 0),
	}


func _to_int(val: Variant, fallback: int) -> int:
	if val is int:
		return val
	if val is float:
		return int(roundi(val))
	if val is String and str(val).is_valid_int():
		return int(str(val))
	return fallback
