class_name PlayerHealthSystem
extends Node
## プレイヤーの人体損傷（HP・負傷段階）と、その結果としての行動制限・運転制限を管理する。
## - 自然回復は GameClock のゲーム内経過秒を基準（ポーズ中は 0、時間倍率変更でも比率一定）
## - 休息・治療など明示的な時間スキップ（9-F）は自然回復の二重加算をしない
## - HP 0 で行動不能イベントを発行し、後続（9-F 救急搬送）が処理できる情報を保持する

signal health_changed(hp: int, stage: int, prev_stage: int, reason: String)
signal player_incapacitated(info: Dictionary)
signal driving_restriction_changed(level: int)

const MODERATE_RUN_SPEED_MPS: float = 8.5 / 3.6
const MODERATE_JUMP_HEIGHT_M: float = 0.24
const SEVERE_WALK_SPEED_MPS: float = 3.6 / 3.6
const EXPLICIT_SKIP_REASONS: Array[String] = ["rest", "hospital", "repair", "sleep", "treatment"]

var health := HumanHealth.new()
var player: PlayerController
var vehicle: PlayableVehicle
var clock: GameClock
var accident_manager: AccidentManager
## プレイヤーが徒歩中か（WorldManager.is_on_foot）
var is_on_foot_provider: Callable

var _last_clock_sec: float = -1.0
var _explicit_skip_sec: float = 0.0
var _restriction: int = DriverRestriction.NONE
var _incap_info: Dictionary = {}
var _last_accident_event_id: String = ""
var _last_vehicle_accident: Dictionary = {}


func setup(p_player: PlayerController, p_vehicle: PlayableVehicle, p_clock: GameClock, p_accidents: AccidentManager, p_on_foot: Callable) -> void:
	player = p_player
	vehicle = p_vehicle
	clock = p_clock
	accident_manager = p_accidents
	is_on_foot_provider = p_on_foot
	health.health_changed.connect(_on_health_changed)
	health.became_incapacitated.connect(_on_incapacitated)
	if clock != null:
		_last_clock_sec = clock.get_total_elapsed_game_seconds()
		if not clock.time_skipped.is_connected(_on_time_skipped):
			clock.time_skipped.connect(_on_time_skipped)
	if player != null and not player.landed_with_impact.is_connected(_on_player_landed):
		player.landed_with_impact.connect(_on_player_landed)
	if accident_manager != null:
		accident_manager.mounted_injury_handler = handle_mounted_accident
		if player != null:
			accident_manager.register_human("player", player, health, "player", _on_player_hit, _is_player_on_foot)
		if not accident_manager.accident_occurred.is_connected(_on_accident):
			accident_manager.accident_occurred.connect(_on_accident)
	_apply_movement_limits()


func get_hp() -> int:
	return health.hp


func get_stage() -> int:
	return health.get_stage()


func is_incapacitated() -> bool:
	return health.is_incapacitated()


## 重傷以上では新たな運転開始（乗車・発進）をしない。
func can_start_driving() -> bool:
	return health.get_stage() < HumanHealth.InjuryStage.SEVERE


func get_driving_restriction() -> int:
	return _restriction


func _is_player_on_foot() -> bool:
	return is_on_foot_provider.is_valid() and bool(is_on_foot_provider.call())


func _physics_process(_delta: float) -> void:
	_update_natural_regen()
	_update_driving_restriction()


func _update_natural_regen() -> void:
	if clock == null:
		return
	var now: float = clock.get_total_elapsed_game_seconds()
	if _last_clock_sec < 0.0:
		_last_clock_sec = now
		return
	var elapsed: float = now - _last_clock_sec
	_last_clock_sec = now
	if elapsed <= 0.0 or not is_finite(elapsed):
		return
	var ignore: float = minf(_explicit_skip_sec, elapsed)
	_explicit_skip_sec -= ignore
	health.advance_natural_regen(elapsed - ignore)


## ロード等で時計が不連続に変わったとき、自然回復の基準時刻だけを合わせ直す（経過分を回復に使わない）。
func resync_clock() -> void:
	if clock != null:
		_last_clock_sec = clock.get_total_elapsed_game_seconds()
	_explicit_skip_sec = 0.0


func _on_time_skipped(skipped_game_sec: float, reason: String) -> void:
	# 休息・治療などの明示スキップは 9-F の専用回復ロジックで扱い、自然回復を二重加算しない
	if EXPLICIT_SKIP_REASONS.has(reason):
		_explicit_skip_sec += maxf(skipped_game_sec, 0.0)


func _update_driving_restriction() -> void:
	var target: int = DriverRestriction.NONE
	var stage: int = health.get_stage()
	var driving: bool = vehicle != null and not _is_player_on_foot()
	if stage == HumanHealth.InjuryStage.INCAPACITATED:
		target = DriverRestriction.INCAPACITATED
	elif stage == HumanHealth.InjuryStage.SEVERE:
		if not driving or _restriction == DriverRestriction.LOCKED:
			target = DriverRestriction.LOCKED
		elif vehicle.is_stationary() and (vehicle.is_parking_locked() or vehicle.is_parking_brake_engaged()):
			# 停車して P または PB が掛かった時点で通常の重傷制限へ移行
			target = DriverRestriction.LOCKED
		else:
			# 走行中（または D のまま停車中）は操舵・ブレーキ・PB を残す安全停止モード
			target = DriverRestriction.SAFE_STOP
	if target != _restriction:
		_restriction = target
		driving_restriction_changed.emit(_restriction)
	if vehicle != null and vehicle.body != null and vehicle.body.has_method("set_driver_restriction"):
		vehicle.body.call("set_driver_restriction", _restriction if not _is_player_on_foot() else DriverRestriction.NONE)


func _apply_movement_limits() -> void:
	if player == null:
		return
	var stage: int = health.get_stage()
	var limits: Dictionary = {}
	match stage:
		HumanHealth.InjuryStage.MODERATE:
			limits = {"run_speed_mps": MODERATE_RUN_SPEED_MPS, "jump_height_m": MODERATE_JUMP_HEIGHT_M}
		HumanHealth.InjuryStage.SEVERE:
			limits = {"run_allowed": false, "walk_speed_mps": SEVERE_WALK_SPEED_MPS, "jump_allowed": false}
		HumanHealth.InjuryStage.INCAPACITATED:
			limits = {"run_allowed": false, "walk_speed_mps": SEVERE_WALK_SPEED_MPS, "jump_allowed": false}
	player.set_injury_movement_limits(limits)
	player.set_incapacitated(stage == HumanHealth.InjuryStage.INCAPACITATED)


func _on_health_changed(hp: int, stage: int, _prev_hp: int, prev_stage: int, reason: String) -> void:
	if stage != prev_stage:
		_apply_movement_limits()
		if stage < HumanHealth.InjuryStage.SEVERE and _restriction == DriverRestriction.LOCKED:
			_restriction = DriverRestriction.NONE
			driving_restriction_changed.emit(_restriction)
	health_changed.emit(hp, stage, prev_stage, reason)


func _on_incapacitated(cause: Dictionary) -> void:
	var in_vehicle: bool = not _is_player_on_foot()
	var pos: Vector3 = player.global_position if player != null else Vector3.ZERO
	if in_vehicle and vehicle != null and vehicle.body != null:
		pos = vehicle.body.global_position
	_incap_info = {
		"hp": 0,
		"in_vehicle": in_vehicle,
		"position": pos,
		"cause": cause.duplicate(),
		"event_id": String(cause.get("event_id", _last_accident_event_id)),
		"owned_vehicle_involved": in_vehicle or String(cause.get("vehicle_id", "")) == (vehicle.get_owned_vehicle_id() if vehicle != null else ""),
		"vehicle_id": vehicle.get_owned_vehicle_id() if vehicle != null else "",
		"game_time_sec": clock.get_total_elapsed_game_seconds() if clock != null else 0.0,
	}
	_apply_movement_limits()
	player_incapacitated.emit(_incap_info.duplicate())


## Phase 9-F（救急搬送・治療）向けの照会。
func get_incapacitation_info() -> Dictionary:
	return _incap_info.duplicate()


func get_treatment_state() -> Dictionary:
	return {
		"hp": health.hp,
		"stage": health.get_stage(),
		"stage_name": HumanHealth.stage_name(health.get_stage()),
		"needs_treatment": health.get_stage() >= HumanHealth.InjuryStage.MODERATE,
		"incapacitated": health.is_incapacitated(),
		"last_vehicle_accident": _last_vehicle_accident.duplicate(),
	}


## AccidentManager.mounted_injury_handler。乗車中でなければ -1。
func handle_mounted_accident(ev: AccidentEvent, participant: Dictionary) -> int:
	if _is_player_on_foot() or vehicle == null or participant.get("node") != vehicle.body:
		return -1
	participant["is_player_mounted"] = true
	var dmg: int = 0
	match ev.kind:
		AccidentEvent.Kind.VEHICLE_ROLLOVER:
			dmg = HumanHealth.compute_rollover_damage(float(participant.get("rollover_speed_mps", 0.0)))
		AccidentEvent.Kind.PEDESTRIAN_HIT:
			dmg = 0
		_:
			dmg = HumanHealth.compute_mount_damage(float(participant.get("v_eff_mps", 0.0)))
	return health.apply_damage(dmg, {"reason": "vehicle_" + ev.get_kind_name(), "event_id": ev.event_id, "vehicle_id": participant.get("id", "")}) if dmg > 0 else 0


func _on_player_hit(ev: AccidentEvent, knock: Vector3) -> void:
	if player != null:
		player.apply_knockback(knock, 0.7 if not health.is_incapacitated() else 1.5)
	_last_accident_event_id = ev.event_id


func _on_player_landed(pre_landing_vy_mps: float) -> void:
	if not _is_player_on_foot() or accident_manager == null:
		return
	if pre_landing_vy_mps >= HumanHealth.FALL_SAFE_MPS:
		accident_manager.report_fall("player", pre_landing_vy_mps)


func _on_accident(ev: AccidentEvent) -> void:
	if ev.owned_vehicle_involved or ev.player_involved:
		_last_accident_event_id = ev.event_id
		if ev.owned_vehicle_involved:
			_last_vehicle_accident = {"event_id": ev.event_id, "kind": ev.get_kind_name(), "position": ev.contact_point_world, "game_time_sec": ev.game_time_sec}


## Phase 9-F: 病院の治療による全回復（FacilityServices だけが呼ぶ。決済・時間経過とセットで使う）
func restore_full_by_treatment() -> void:
	health.set_hp(HumanHealth.MAX_HP, "treatment")
	_incap_info = {}


## 開発用（デバッグパネル）。通常プレイの無料回復手段ではない。
func debug_set_hp(value: int) -> void:
	health.set_hp(value, "debug")


func debug_full_recover() -> void:
	health.set_hp(HumanHealth.MAX_HP, "debug_recover")
	_incap_info = {}


## Phase 9-G（スキーマ v2）向け。今回はセーブへ含めない。
func export_state() -> Dictionary:
	return health.export_state()


func restore_state(data: Dictionary) -> void:
	health.restore_state(data)
	_apply_movement_limits()
