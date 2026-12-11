class_name LifeStats
extends RefCounted
## 生活ステータス（満腹度・水分量・疲労度、いずれも 0〜100）。Phase 9-F。
## - 満腹度・水分量は 100 = 満たされている。疲労度は 100 = 限界。
## - 変動はゲーム内経過秒と活動（idle/walk/run/drive/rest/sleep）だけで決まる純粋ロジック（ノード・時計に依存しない）。
## - 満腹度 0 / 水分 0 の継続による HP 減少は take_pending_hp_loss() で「回数」だけ返し、実際の HP 反映は呼び出し側が行う。
##   HP を直接いじらないので、二重適用・下限超過は呼び出し側 1 か所で管理できる。
## - 強制居眠り・操舵介入は実装しない（疲労は歩行・走行速度とジャンプにだけ影響する）。

signal changed(satiety: float, hydration: float, fatigue: float)

const MAX_VALUE: float = 100.0

var satiety: float = 80.0
var hydration: float = 80.0
var fatigue: float = 10.0

var _starve_acc_sec: float = 0.0
var _dehydrate_acc_sec: float = 0.0
var _pending_hp_loss: int = 0


func _init() -> void:
	reset()


func reset() -> void:
	satiety = clampf(LifeData.num("life.initial.satiety", 80.0), 0.0, MAX_VALUE)
	hydration = clampf(LifeData.num("life.initial.hydration", 80.0), 0.0, MAX_VALUE)
	fatigue = clampf(LifeData.num("life.initial.fatigue", 10.0), 0.0, MAX_VALUE)
	_starve_acc_sec = 0.0
	_dehydrate_acc_sec = 0.0
	_pending_hp_loss = 0
	changed.emit(satiety, hydration, fatigue)


## ゲーム内 game_sec 秒を activity として過ごした分だけ進める。
func advance(game_sec: float, activity: String = "idle") -> void:
	if not is_finite(game_sec) or game_sec <= 0.0:
		return
	var hours: float = game_sec / 3600.0
	var mult: Dictionary = LifeData.dict("life.activity_multiplier." + activity)
	if mult.is_empty():
		mult = LifeData.dict("life.activity_multiplier.idle")
	var m_sat: float = float(mult.get("satiety", 1.0))
	var m_hyd: float = float(mult.get("hydration", 1.0))
	var m_fat: float = float(mult.get("fatigue", 1.0))
	var prev_sat: float = satiety
	var prev_hyd: float = hydration
	# 0 に達した時刻を求め、欠乏していた秒数だけを HP 減少の対象にする（長いスキップでも過大にならない）
	var starve_sec: float = _empty_seconds(satiety, LifeData.num("life.per_game_hour.satiety_decay", 4.0) * m_sat, game_sec)
	var dehyd_sec: float = _empty_seconds(hydration, LifeData.num("life.per_game_hour.hydration_decay", 5.5) * m_hyd, game_sec)
	satiety = clampf(satiety - LifeData.num("life.per_game_hour.satiety_decay", 4.0) * m_sat * hours, 0.0, MAX_VALUE)
	hydration = clampf(hydration - LifeData.num("life.per_game_hour.hydration_decay", 5.5) * m_hyd * hours, 0.0, MAX_VALUE)
	fatigue = clampf(fatigue + LifeData.num("life.per_game_hour.fatigue_gain", 3.6) * m_fat * hours, 0.0, MAX_VALUE)
	if starve_sec > 0.0:
		_starve_acc_sec += starve_sec
	else:
		_starve_acc_sec = 0.0
	if dehyd_sec > 0.0:
		_dehydrate_acc_sec += dehyd_sec
	else:
		_dehydrate_acc_sec = 0.0
	var per_s: float = maxf(LifeData.num("life.starvation_game_sec_per_hp", 1800.0), 1.0)
	var per_d: float = maxf(LifeData.num("life.dehydration_game_sec_per_hp", 900.0), 1.0)
	while _starve_acc_sec >= per_s:
		_starve_acc_sec -= per_s
		_pending_hp_loss += 1
	while _dehydrate_acc_sec >= per_d:
		_dehydrate_acc_sec -= per_d
		_pending_hp_loss += 1
	_emit_if_changed(prev_sat, prev_hyd, hours > 0.0)


## 欠乏が始まるまでの秒数を引いた、欠乏していた秒数
static func _empty_seconds(value: float, decay_per_hour: float, game_sec: float) -> float:
	if decay_per_hour <= 0.0:
		return 0.0
	if value <= 0.0:
		return game_sec
	var sec_to_empty: float = value / decay_per_hour * 3600.0
	return maxf(game_sec - sec_to_empty, 0.0)


func _emit_if_changed(_ps: float, _ph: float, _force: bool) -> void:
	changed.emit(satiety, hydration, fatigue)


## 蓄積した HP 減少回数を取り出して 0 に戻す（取り出しは 1 回限り）
func take_pending_hp_loss() -> int:
	var n: int = _pending_hp_loss
	_pending_hp_loss = 0
	return n


func is_starving() -> bool:
	return satiety <= 0.0


func is_dehydrated() -> bool:
	return hydration <= 0.0


## 効果を加算（満腹・水分・疲労）。戻り値は {"satiety": 実変化, ...}
func apply_effects(effects: Dictionary) -> Dictionary:
	var before := Vector3(satiety, hydration, fatigue)
	satiety = clampf(satiety + _f(effects.get("satiety", 0.0)), 0.0, MAX_VALUE)
	hydration = clampf(hydration + _f(effects.get("hydration", 0.0)), 0.0, MAX_VALUE)
	fatigue = clampf(fatigue + _f(effects.get("fatigue", 0.0)), 0.0, MAX_VALUE)
	if satiety > 0.0:
		_starve_acc_sec = 0.0
	if hydration > 0.0:
		_dehydrate_acc_sec = 0.0
	changed.emit(satiety, hydration, fatigue)
	return {"satiety": satiety - before.x, "hydration": hydration - before.y, "fatigue": fatigue - before.z}


## 退院直後に再び欠乏で倒れないよう、最低値まで引き上げる（下がることはない）
func ensure_minimums(min_satiety: float, min_hydration: float) -> void:
	satiety = maxf(satiety, clampf(min_satiety, 0.0, MAX_VALUE))
	hydration = maxf(hydration, clampf(min_hydration, 0.0, MAX_VALUE))
	if satiety > 0.0:
		_starve_acc_sec = 0.0
	if hydration > 0.0:
		_dehydrate_acc_sec = 0.0
	_pending_hp_loss = 0
	changed.emit(satiety, hydration, fatigue)


## 疲労段階: 0 = 通常 / 1 = 疲れ気味 / 2 = 疲労困憊
func get_fatigue_level() -> int:
	if fatigue >= LifeData.num("life.fatigue_exhausted_at", 90.0):
		return 2
	if fatigue >= LifeData.num("life.fatigue_tired_at", 70.0):
		return 1
	return 0


## 身体能力の倍率 {"walk", "run", "jump"}（通常 1.0）
func get_movement_scales() -> Dictionary:
	match get_fatigue_level():
		2:
			return _scales("life.exhausted_scale")
		1:
			return _scales("life.tired_scale")
	return {"walk": 1.0, "run": 1.0, "jump": 1.0}


static func _scales(path: String) -> Dictionary:
	var d: Dictionary = LifeData.dict(path)
	return {
		"walk": clampf(float(d.get("walk", 1.0)), 0.3, 1.0),
		"run": clampf(float(d.get("run", 1.0)), 0.3, 1.0),
		"jump": clampf(float(d.get("jump", 1.0)), 0.3, 1.0),
	}


## 0 = 良好 / 1 = 注意 / 2 = 危険（満腹・水分の表示色用）
static func level_for(value: float) -> int:
	if value < LifeData.num("life.critical_below", 10.0):
		return 2
	if value < LifeData.num("life.warn_below", 25.0):
		return 1
	return 0


func export_state() -> Dictionary:
	return {
		"satiety": satiety, "hydration": hydration, "fatigue": fatigue,
		"starve_acc_sec": _starve_acc_sec, "dehydrate_acc_sec": _dehydrate_acc_sec,
	}


## 壊れた値（NaN・範囲外・型違い）は初期値へ。HP 減少の保留回数は復元しない（ロードで二重に減らさない）
func restore_state(d: Dictionary) -> void:
	satiety = _safe(d.get("satiety", null), LifeData.num("life.initial.satiety", 80.0))
	hydration = _safe(d.get("hydration", null), LifeData.num("life.initial.hydration", 80.0))
	fatigue = _safe(d.get("fatigue", null), LifeData.num("life.initial.fatigue", 10.0))
	_starve_acc_sec = clampf(_safe_any(d.get("starve_acc_sec", 0.0)), 0.0, 36000.0)
	_dehydrate_acc_sec = clampf(_safe_any(d.get("dehydrate_acc_sec", 0.0)), 0.0, 36000.0)
	_pending_hp_loss = 0
	changed.emit(satiety, hydration, fatigue)


static func _f(v: Variant) -> float:
	if v is int or v is float:
		var x: float = float(v)
		return x if is_finite(x) else 0.0
	return 0.0


static func _safe_any(v: Variant) -> float:
	return _f(v)


static func _safe(v: Variant, fallback: float) -> float:
	if v is int or v is float:
		var x: float = float(v)
		if is_finite(x):
			return clampf(x, 0.0, MAX_VALUE)
	return clampf(fallback, 0.0, MAX_VALUE)
