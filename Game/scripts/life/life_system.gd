class_name LifeSystem
extends Node
## 生活ステータスの駆動（Phase 9-F）。GameClock の経過に合わせて LifeStats を進め、欠乏による HP 減少と疲労による
## 徒歩の身体能力低下を反映する。ポーズ中は時計が止まるので自動的に進まない。
## - 通常経過: 前回からの時計差分を、その時の活動（walk/run/drive/idle）で進める。
## - 時間スキップ: time_skipped の reason ごとに活動を決める（sleep=睡眠 / hospital・repair・rest=安静 / それ以外=idle）。
##   スキップ分は通常経過に二重計上しない。
## - HP 減少は欠乏が続く間だけ。生活由来の減少は「中傷（HP 30）」までで止まり、重傷・行動不能にはしない。
## - 疲労は歩行・走行速度とジャンプにだけ影響する。運転への強制介入（居眠り・操舵介入）は行わない。

signal stats_changed
signal life_hp_loss(amount: int, reason: String)

const REST_REASONS: Array[String] = ["hospital", "repair", "rest", "treatment"]

var stats := LifeStats.new()
var clock: GameClock
var health: PlayerHealthSystem
var player: PlayerController
## Callable() -> String : "idle" / "walk" / "run" / "drive"
var activity_provider: Callable = Callable()
## 追加の歩行速度倍率（荷物の持ち運びなど）。Callable() -> float
var carry_scale_provider: Callable = Callable()

var _last_clock_sec: float = -1.0
var _applied_scales: Dictionary = {}
var _last_activity: String = "idle"


func setup(p_clock: GameClock, p_health: PlayerHealthSystem, p_player: PlayerController) -> void:
	clock = p_clock
	health = p_health
	player = p_player
	process_mode = Node.PROCESS_MODE_PAUSABLE
	stats.changed.connect(func(_a: float, _b: float, _c: float) -> void: stats_changed.emit())
	if clock != null:
		_last_clock_sec = clock.get_total_elapsed_game_seconds()
		if not clock.time_skipped.is_connected(_on_time_skipped):
			clock.time_skipped.connect(_on_time_skipped)


func get_last_activity() -> String:
	return _last_activity


func resync_clock() -> void:
	if clock != null:
		_last_clock_sec = clock.get_total_elapsed_game_seconds()


func _physics_process(_delta: float) -> void:
	_advance_normal()
	_apply_fatigue_scales()


func _current_activity() -> String:
	if activity_provider.is_valid():
		return str(activity_provider.call())
	return "idle"


func _advance_normal() -> void:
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
	_last_activity = _current_activity()
	stats.advance(elapsed, _last_activity)
	_apply_pending_hp_loss("starvation")


func _on_time_skipped(skipped_game_sec: float, reason: String) -> void:
	if clock == null:
		return
	var now: float = clock.get_total_elapsed_game_seconds()
	# スキップ直前までの通常経過を先に処理し、スキップ分だけを別の活動で進める
	var before_skip: float = (now - skipped_game_sec) - _last_clock_sec
	if before_skip > 0.0 and is_finite(before_skip):
		stats.advance(before_skip, _current_activity())
	_last_clock_sec = now
	var activity: String = "idle"
	if reason == "sleep":
		activity = "sleep"
	elif REST_REASONS.has(reason):
		activity = "rest"
	stats.advance(skipped_game_sec, activity)
	_apply_pending_hp_loss("starvation")


## 生活由来の HP 減少。下限（既定 30）を割らない。通常の負傷段階の通知はヘルスシステム側に任せる
func _apply_pending_hp_loss(reason: String) -> void:
	var n: int = stats.take_pending_hp_loss()
	if n <= 0 or health == null or health.health.is_incapacitated():
		return
	var floor_hp: int = LifeData.integer("life.hp_floor_from_life", 30)
	var room: int = health.get_hp() - floor_hp
	if room <= 0:
		return
	var amount: int = mini(n, room)
	health.health.apply_damage(amount, {"reason": reason})
	life_hp_loss.emit(amount, reason)


func _apply_fatigue_scales() -> void:
	if player == null:
		return
	var s: Dictionary = stats.get_movement_scales()
	var carry: float = float(carry_scale_provider.call()) if carry_scale_provider.is_valid() else 1.0
	s = {"walk": float(s["walk"]) * carry, "run": float(s["run"]) * carry, "jump": float(s["jump"])}
	if s == _applied_scales:
		return
	_applied_scales = s
	if player.has_method("set_life_movement_scales"):
		player.call("set_life_movement_scales", float(s["walk"]), float(s["run"]), float(s["jump"]))
