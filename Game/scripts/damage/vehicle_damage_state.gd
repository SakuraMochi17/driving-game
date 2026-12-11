class_name VehicleDamageState
extends RefCounted
## 車両 1 台ごとの損傷状態（健全度 0〜100%、100 = 健全）。DAMAGE_SYSTEM.md §3.2 / §3.3。
## 車種の基準パラメータ（.tres / VehicleSpecs）は一切書き換えず、
## compute_modifiers() の係数だけを物理へ渡す（Resource 共有による損傷伝播を防ぐ）。

signal damage_changed(summary: Dictionary)

const TIRE_COUNT: int = 4
const TIRE_NAMES: Array[String] = ["FL", "FR", "RL", "RR"]
## 灯火キー（VehicleLightProfile の構成に応じて has_high_mount を外す）。
const LAMP_KEYS: Array[String] = [
	"headlight_l", "headlight_r", "tail_l", "tail_r", "brake_l", "brake_r",
	"high_mount", "blinker_fl", "blinker_fr", "blinker_rl", "blinker_rr", "reverse",
]
const LAMP_BROKEN_BELOW: float = 40.0
const PUNCTURE_SINGLE_HIT_PCT: float = 18.0
const PUNCTURE_HEALTH_BELOW: float = 45.0
const ENGINE_INOPERABLE_BELOW: float = 15.0
const DRIVETRAIN_INOPERABLE_BELOW: float = 15.0
const BODY_WRECKED_BELOW: float = 10.0
const PUNCTURE_MU_SCALE: float = 0.32
const PUNCTURE_RR_SCALE: float = 4.5
const PUNCTURE_RADIUS_OFFSET_M: float = -0.045

var body_health: float = 100.0
var engine_health: float = 100.0
var drivetrain_health: float = 100.0
var steering_health: float = 100.0
var suspension_health: float = 100.0
var brakes_health: float = 100.0
var tire_health: Array[float] = [100.0, 100.0, 100.0, 100.0]
var tire_punctured: Array[bool] = [false, false, false, false]
var lights_health: Dictionary = {}
var steering_pull_bias: float = 0.0
var has_high_mount: bool = true

var _cached_mods: VehicleDamageModifiers
var _dirty: bool = true


func _init(p_has_high_mount: bool = true) -> void:
	has_high_mount = p_has_high_mount
	for k in LAMP_KEYS:
		if k == "high_mount" and not has_high_mount:
			continue
		lights_health[k] = 100.0


func get_lamp_keys() -> Array[String]:
	var keys: Array[String] = []
	for k in LAMP_KEYS:
		if lights_health.has(k):
			keys.append(k)
	return keys


func get_part_health(part: String) -> float:
	match part:
		"body":
			return body_health
		"engine":
			return engine_health
		"drivetrain":
			return drivetrain_health
		"steering":
			return steering_health
		"suspension":
			return suspension_health
		"brakes":
			return brakes_health
	if part.begins_with("tire_"):
		var idx: int = TIRE_NAMES.find(part.substr(5))
		if idx >= 0:
			return tire_health[idx]
	if lights_health.has(part):
		return float(lights_health[part])
	return 100.0


## 部位へダメージ（健全度の減少量 %）を与える。戻り値は実際の減少量。
func damage_part(part: String, amount_pct: float, emit_change: bool = true) -> float:
	if not is_finite(amount_pct) or amount_pct <= 0.0:
		return 0.0
	var before: float = get_part_health(part)
	var after: float = clampf(before - amount_pct, 0.0, 100.0)
	match part:
		"body":
			body_health = after
		"engine":
			engine_health = after
		"drivetrain":
			drivetrain_health = after
		"steering":
			steering_health = after
		"suspension":
			suspension_health = after
		"brakes":
			brakes_health = after
		_:
			if part.begins_with("tire_"):
				var idx: int = TIRE_NAMES.find(part.substr(5))
				if idx < 0:
					return 0.0
				tire_health[idx] = after
				if amount_pct >= PUNCTURE_SINGLE_HIT_PCT or after < PUNCTURE_HEALTH_BELOW:
					tire_punctured[idx] = true
			elif lights_health.has(part):
				lights_health[part] = after
			else:
				return 0.0
	_mark_dirty(emit_change)
	return before - after


func puncture_tire(index: int) -> bool:
	if index < 0 or index >= TIRE_COUNT or tire_punctured[index]:
		return false
	tire_punctured[index] = true
	tire_health[index] = minf(tire_health[index], PUNCTURE_HEALTH_BELOW - 1.0)
	_mark_dirty()
	return true


func break_lamp(key: String) -> bool:
	if not lights_health.has(key):
		return false
	lights_health[key] = 0.0
	_mark_dirty()
	return true


func is_lamp_broken(key: String) -> bool:
	return lights_health.has(key) and float(lights_health[key]) < LAMP_BROKEN_BELOW


func get_broken_lamps() -> Dictionary:
	var out: Dictionary = {}
	for k in lights_health.keys():
		if float(lights_health[k]) < LAMP_BROKEN_BELOW:
			out[k] = true
	return out


func get_punctured_tires() -> Array[int]:
	var out: Array[int] = []
	for i in range(TIRE_COUNT):
		if tire_punctured[i]:
			out.append(i)
	return out


func is_engine_operable() -> bool:
	return engine_health >= ENGINE_INOPERABLE_BELOW


func is_drive_operable() -> bool:
	return drivetrain_health >= DRIVETRAIN_INOPERABLE_BELOW


## 走行不能（レッカー対象）判定。1 輪パンクのみは超低速で自走可とする。
func get_undrivable_reasons() -> Array[String]:
	var reasons: Array[String] = []
	if not is_engine_operable():
		reasons.append("engine")
	if not is_drive_operable():
		reasons.append("drivetrain")
	if body_health < BODY_WRECKED_BELOW:
		reasons.append("body")
	if get_punctured_tires().size() >= 2:
		reasons.append("tires")
	return reasons


func is_drivable() -> bool:
	return get_undrivable_reasons().is_empty()


func has_any_damage() -> bool:
	if body_health < 100.0 or engine_health < 100.0 or drivetrain_health < 100.0 or steering_health < 100.0:
		return true
	if suspension_health < 100.0 or brakes_health < 100.0 or steering_pull_bias != 0.0:
		return true
	for i in range(TIRE_COUNT):
		if tire_health[i] < 100.0 or tire_punctured[i]:
			return true
	for k in lights_health.keys():
		if float(lights_health[k]) < 100.0:
			return true
	return false


## 衝突方向・接触位置に応じた部位配分（§3.3）。severity_pct は車体基準の損傷量 [%]。
## local_point は車両ローカル接触位置（+Z 前 / +X 左）。kind = "collision" / "rollover" / "landing"。
func apply_impact(local_point: Vector3, local_dir: Vector3, severity_pct: float, kind: String = "collision") -> Dictionary:
	var applied: Dictionary = {}
	if not is_finite(severity_pct) or severity_pct <= 0.0:
		return applied
	var sev: float = minf(severity_pct, 100.0)
	var p: Vector3 = local_point if local_point.is_finite() else Vector3.ZERO
	var d: Vector3 = local_dir if local_dir.is_finite() else Vector3.ZERO
	var region: String = classify_region(p, d, kind)
	var side_sign: float = signf(p.x if absf(p.x) > 0.05 else d.x)
	match region:
		"front":
			_acc(applied, "body", sev * 1.0)
			_acc(applied, "engine", sev * 0.85)
			_acc(applied, "suspension", sev * 0.4)
			for k in ["headlight_l", "blinker_fl"]:
				_acc(applied, k, sev * (1.3 if side_sign >= 0.0 else 0.7))
			for k in ["headlight_r", "blinker_fr"]:
				_acc(applied, k, sev * (1.3 if side_sign <= 0.0 else 0.7))
			_acc(applied, "tire_FL", sev * (0.5 if side_sign >= 0.0 else 0.25))
			_acc(applied, "tire_FR", sev * (0.5 if side_sign <= 0.0 else 0.25))
		"rear":
			_acc(applied, "body", sev * 0.9)
			_acc(applied, "suspension", sev * 0.3)
			_acc(applied, "reverse", sev * 1.0)
			_acc(applied, "high_mount", sev * 0.6)
			for k in ["tail_l", "brake_l", "blinker_rl"]:
				_acc(applied, k, sev * (1.3 if side_sign >= 0.0 else 0.7))
			for k in ["tail_r", "brake_r", "blinker_rr"]:
				_acc(applied, k, sev * (1.3 if side_sign <= 0.0 else 0.7))
			_acc(applied, "tire_RL", sev * (0.5 if side_sign >= 0.0 else 0.25))
			_acc(applied, "tire_RR", sev * (0.5 if side_sign <= 0.0 else 0.25))
		"left", "right":
			var left: bool = region == "left"
			var front_half: bool = p.z >= 0.0
			_acc(applied, "body", sev * 0.8)
			_acc(applied, "suspension", sev * 0.6)
			_acc(applied, "brakes", sev * 0.35)
			var tf: String = "tire_FL" if left else "tire_FR"
			var tr_name: String = "tire_RL" if left else "tire_RR"
			_acc(applied, tf, sev * (0.9 if front_half else 0.45))
			_acc(applied, tr_name, sev * (0.45 if front_half else 0.9))
			if front_half:
				_acc(applied, "steering", sev * 0.6)
				steering_pull_bias = clampf(steering_pull_bias + (1.0 if left else -1.0) * clampf(sev / 50.0, 0.0, 1.0), -1.0, 1.0)
			_acc(applied, "blinker_fl" if left else "blinker_fr", sev * 0.5)
			_acc(applied, "blinker_rl" if left else "blinker_rr", sev * 0.5)
		_:
			_acc(applied, "body", sev * 0.7)
			_acc(applied, "suspension", sev * 0.8)
			_acc(applied, "high_mount", sev * 0.8)
			_acc(applied, "drivetrain", sev * 0.3)
	var result: Dictionary = {}
	var punctures_before: Array[int] = get_punctured_tires()
	for part in applied.keys():
		var dealt: float = damage_part(String(part), float(applied[part]), false)
		if dealt > 0.0:
			result[part] = dealt
	var new_punctures: Array[int] = []
	for i in get_punctured_tires():
		if not punctures_before.has(i):
			new_punctures.append(i)
	_mark_dirty()
	return {"region": region, "parts": result, "new_punctures": new_punctures}


static func classify_region(p: Vector3, d: Vector3, kind: String) -> String:
	if kind == "rollover" or kind == "landing":
		return "underbody"
	if p.z > 0.9:
		return "front"
	if p.z < -0.9:
		return "rear"
	if absf(p.x) > 0.55:
		return "left" if p.x > 0.0 else "right"
	# 接触点が車体中央付近のときは衝突方向で決める
	if absf(d.z) >= absf(d.x):
		return "front" if d.z >= 0.0 else "rear"
	return "left" if d.x > 0.0 else "right"


## 健全度係数（§3.2 の表）。キャッシュし、変化時のみ再計算する（重複適用防止）。
func compute_modifiers() -> VehicleDamageModifiers:
	if not _dirty and _cached_mods != null:
		return _cached_mods
	var m := VehicleDamageModifiers.new()
	var e: float = engine_health / 100.0
	var dt: float = drivetrain_health / 100.0
	var st: float = steering_health / 100.0
	var su: float = suspension_health / 100.0
	var br: float = brakes_health / 100.0
	var bo: float = body_health / 100.0
	m.engine_torque_scale = 1.0 if engine_health >= 100.0 else clampf(0.25 + 0.75 * e, 0.25, 1.0)
	m.drivetrain_efficiency_scale = 1.0 if drivetrain_health >= 100.0 else clampf(0.30 + 0.70 * dt, 0.30, 1.0)
	m.engine_operable = is_engine_operable()
	m.drive_operable = is_drive_operable()
	m.steer_rate_scale = 1.0 if steering_health >= 100.0 else clampf(0.35 + 0.65 * st, 0.35, 1.0)
	m.max_steer_scale = 1.0 if steering_health >= 100.0 else clampf(0.55 + 0.45 * st, 0.55, 1.0)
	m.steer_pull_rad = 0.0 if steering_health >= 100.0 else steering_pull_bias * (1.0 - st) * deg_to_rad(4.5)
	m.spring_scale = 1.0 if suspension_health >= 100.0 else clampf(0.55 + 0.45 * su, 0.55, 1.0)
	m.damper_scale = 1.0 if suspension_health >= 100.0 else clampf(0.35 + 0.65 * su, 0.35, 1.0)
	m.brake_torque_scale = 1.0 if brakes_health >= 100.0 else clampf(0.25 + 0.75 * br, 0.25, 1.0)
	m.aero_drag_scale = 1.0 if body_health >= 100.0 else 1.0 + 0.35 * (1.0 - clampf(bo, 0.0, 1.0))
	for i in range(TIRE_COUNT):
		if tire_punctured[i]:
			m.tire_mu_scale[i] = PUNCTURE_MU_SCALE
			m.tire_rr_scale[i] = PUNCTURE_RR_SCALE
			m.tire_radius_offset_m[i] = PUNCTURE_RADIUS_OFFSET_M
			m.tire_punctured[i] = true
		else:
			m.tire_mu_scale[i] = 1.0 if tire_health[i] >= 100.0 else clampf(0.50 + 0.50 * tire_health[i] / 100.0, 0.50, 1.0)
	m.broken_lamps = get_broken_lamps()
	_cached_mods = m
	_dirty = false
	return m


## 開発用・Phase 9-F の修理用。R（道路復帰）からは呼ばない。
func repair_all() -> void:
	body_health = 100.0
	engine_health = 100.0
	drivetrain_health = 100.0
	steering_health = 100.0
	suspension_health = 100.0
	brakes_health = 100.0
	steering_pull_bias = 0.0
	for i in range(TIRE_COUNT):
		tire_health[i] = 100.0
		tire_punctured[i] = false
	for k in lights_health.keys():
		lights_health[k] = 100.0
	_mark_dirty()


## Phase 9-F: 部位別修理。部位キー: body / engine / drivetrain / steering / suspension / brakes / tire_fl / tire_fr / tire_rl / tire_rr / lamps
## 修理した部位だけ 100% へ戻す（パンク解除・灯火復帰・ステアリング修理でアライメント補正も解除）。戻り値は修理したかどうか。
func repair_part(part: String) -> bool:
	var changed: bool = false
	match part:
		"body":
			changed = body_health < 100.0
			body_health = 100.0
		"engine":
			changed = engine_health < 100.0
			engine_health = 100.0
		"drivetrain":
			changed = drivetrain_health < 100.0
			drivetrain_health = 100.0
		"steering":
			changed = steering_health < 100.0 or absf(steering_pull_bias) > 0.0001
			steering_health = 100.0
			steering_pull_bias = 0.0
		"suspension":
			changed = suspension_health < 100.0
			suspension_health = 100.0
		"brakes":
			changed = brakes_health < 100.0
			brakes_health = 100.0
		"lamps":
			for k in lights_health.keys():
				if float(lights_health[k]) < 100.0:
					changed = true
				lights_health[k] = 100.0
		_:
			if part.begins_with("tire_"):
				var idx: int = TIRE_NAMES.find(part.substr(5).to_upper())
				if idx >= 0:
					changed = tire_health[idx] < 100.0 or tire_punctured[idx]
					tire_health[idx] = 100.0
					tire_punctured[idx] = false
	if changed:
		_mark_dirty()
	return changed


func get_summary() -> Dictionary:
	return {
		"body": body_health,
		"engine": engine_health,
		"drivetrain": drivetrain_health,
		"steering": steering_health,
		"suspension": suspension_health,
		"brakes": brakes_health,
		"tires": tire_health.duplicate(),
		"tire_punctured": tire_punctured.duplicate(),
		"broken_lamps": get_broken_lamps().keys(),
		"steering_pull_bias": steering_pull_bias,
		"drivable": is_drivable(),
		"undrivable_reasons": get_undrivable_reasons(),
		"has_damage": has_any_damage(),
	}


## Phase 9-G（スキーマ v2）で保存するための状態。今回はセーブへ含めない。
func export_state() -> Dictionary:
	var d: Dictionary = get_summary()
	d["lights_health"] = lights_health.duplicate()
	return d


func restore_state(data: Dictionary) -> void:
	body_health = _safe_pct(data.get("body", 100.0))
	engine_health = _safe_pct(data.get("engine", 100.0))
	drivetrain_health = _safe_pct(data.get("drivetrain", 100.0))
	steering_health = _safe_pct(data.get("steering", 100.0))
	suspension_health = _safe_pct(data.get("suspension", 100.0))
	brakes_health = _safe_pct(data.get("brakes", 100.0))
	var bias: float = float(data.get("steering_pull_bias", 0.0))
	steering_pull_bias = clampf(bias if is_finite(bias) else 0.0, -1.0, 1.0)
	var tires: Array = data.get("tires", []) as Array
	var punct: Array = data.get("tire_punctured", []) as Array
	for i in range(TIRE_COUNT):
		tire_health[i] = _safe_pct(tires[i] if i < tires.size() else 100.0)
		tire_punctured[i] = bool(punct[i]) if i < punct.size() else false
	var lh: Dictionary = data.get("lights_health", {}) as Dictionary
	for k in lights_health.keys():
		lights_health[k] = _safe_pct(lh.get(k, 100.0))
	_mark_dirty()


func _acc(d: Dictionary, part: String, amount: float) -> void:
	if part == "high_mount" and not lights_health.has("high_mount"):
		return
	d[part] = float(d.get(part, 0.0)) + amount


func _safe_pct(v: Variant) -> float:
	var f: float = float(v)
	return clampf(f if is_finite(f) else 100.0, 0.0, 100.0)


func _mark_dirty(emit_change: bool = true) -> void:
	_dirty = true
	if emit_change:
		damage_changed.emit(get_summary())
