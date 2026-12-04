class_name GameClock
extends Node
## ゲーム内時計 & 架空カレンダー管理モジュール（v0.0.6）
## 現実の日付 API に依存せず、独自整数・浮動小数点計算で日時・曜日・季節を管理する。
## Engine.time_scale は一切変更せず、車両物理・燃料消費とは完全分離された時間進行を行う。

enum Season {
	SPRING,
	SUMMER,
	AUTUMN,
	WINTER,
}

signal time_skipped(skipped_game_sec: float, reason: String)
signal day_changed(year: int, month: int, day: int)
signal season_changed(season: int)

const SECONDS_PER_MINUTE: int = 60
const MINUTES_PER_HOUR: int = 60
const HOURS_PER_DAY: int = 24
const SECONDS_PER_HOUR: int = SECONDS_PER_MINUTE * MINUTES_PER_HOUR
const SECONDS_PER_DAY: int = SECONDS_PER_HOUR * HOURS_PER_DAY

const DAYS_PER_WEEK: int = 7
const DAYS_PER_MONTH: int = 7
const MONTHS_PER_YEAR: int = 12
const DAYS_PER_YEAR: int = MONTHS_PER_YEAR * DAYS_PER_MONTH
const MONTHS_PER_SEASON: int = 3
const DAYS_PER_SEASON: int = MONTHS_PER_SEASON * DAYS_PER_MONTH

const DEFAULT_TIME_SCALE: float = 4.0
const DEFAULT_START_YEAR: int = 1
const DEFAULT_START_MONTH: int = 7
const DEFAULT_START_DAY: int = 1
const DEFAULT_START_HOUR: int = 8
const DEFAULT_START_MINUTE: int = 0

const TIME_EPSILON_SEC: float = 1e-5

const WEEKDAY_KEYS: Array[String] = [
	"WEEKDAY_MON",
	"WEEKDAY_TUE",
	"WEEKDAY_WED",
	"WEEKDAY_THU",
	"WEEKDAY_FRI",
	"WEEKDAY_SAT",
	"WEEKDAY_SUN",
]

const SEASON_KEYS: Array[String] = [
	"SEASON_SPRING",
	"SEASON_SUMMER",
	"SEASON_AUTUMN",
	"SEASON_WINTER",
]

## 通常時間倍率（現実 1 秒あたりのゲーム内秒数。既定 4.0 = 4倍速）
@export var time_scale: float = DEFAULT_TIME_SCALE

@export_group("Initial DateTime")
@export var initial_year: int = DEFAULT_START_YEAR
@export var initial_month: int = DEFAULT_START_MONTH
@export var initial_day: int = DEFAULT_START_DAY
@export var initial_hour: int = DEFAULT_START_HOUR
@export var initial_minute: int = DEFAULT_START_MINUTE

## 1年1月1日からの経過日数（0始まり。1年7月1日 = 42 -> 42 % 7 = 0 = 月曜）
var _total_days: int = 0
## 当日内の経過ゲーム秒（0.0 <= _time_of_day_sec < 86400.0）
var _time_of_day_sec: float = 0.0
## 開始からの累積経過ゲーム秒
var _total_elapsed_game_seconds: float = 0.0
## 外部から明示的に日時設定またはセーブ復元されたか
var _date_initialized_explicitly: bool = false


func _init() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_apply_initial_values_silent()


func _ready() -> void:
	# 運転中・停車中・給油中・施設利用中は進行し、ポーズ・設定画面時は自動停止
	process_mode = Node.PROCESS_MODE_PAUSABLE
	if not _date_initialized_explicitly:
		_apply_initial_values_silent()


func _process(delta: float) -> void:
	if delta <= 0.0 or time_scale <= 0.0:
		return
	advance_real_seconds(delta)


## 現実経過秒を指定してゲーム内時計を進める（通常 _process から呼ばれるほかテスト検証でも利用可能）
func advance_real_seconds(real_delta: float) -> void:
	if real_delta <= 0.0 or time_scale <= 0.0:
		return
	_advance_game_seconds(real_delta * time_scale)


## -----------------------------------------------------------------------------
## 時間スキップ API（将来用・物理や燃料消費を進めない）
## -----------------------------------------------------------------------------

func skip_game_minutes(minutes: float, reason: String = "") -> void:
	if minutes <= 0.0:
		return
	var skip_sec: float = minutes * float(SECONDS_PER_MINUTE)
	_advance_game_seconds(skip_sec)
	time_skipped.emit(skip_sec, reason)


func skip_game_hours(hours: float, reason: String = "") -> void:
	if hours <= 0.0:
		return
	var skip_sec: float = hours * float(SECONDS_PER_HOUR)
	_advance_game_seconds(skip_sec)
	time_skipped.emit(skip_sec, reason)


func skip_to_time_of_day(target_hour: int, target_minute: int = 0, reason: String = "") -> void:
	var h: int = clampi(target_hour, 0, HOURS_PER_DAY - 1)
	var m: int = clampi(target_minute, 0, MINUTES_PER_HOUR - 1)
	var target_sec: float = float(h * SECONDS_PER_HOUR + m * SECONDS_PER_MINUTE)
	var delta_sec: float = target_sec - _time_of_day_sec
	if delta_sec <= TIME_EPSILON_SEC:
		delta_sec += float(SECONDS_PER_DAY)
	_advance_game_seconds(delta_sec)
	time_skipped.emit(delta_sec, reason)


## -----------------------------------------------------------------------------
## 公開ゲッター・セッター API
## -----------------------------------------------------------------------------

func get_year() -> int:
	return floori(float(_total_days) / float(DAYS_PER_YEAR)) + 1


func get_month() -> int:
	var day_of_year: int = _total_days % DAYS_PER_YEAR
	return floori(float(day_of_year) / float(DAYS_PER_MONTH)) + 1


func get_day() -> int:
	var day_of_year: int = _total_days % DAYS_PER_YEAR
	return (day_of_year % DAYS_PER_MONTH) + 1


func get_weekday_index() -> int:
	return posmod(_total_days, DAYS_PER_WEEK)


func get_weekday_key() -> String:
	return WEEKDAY_KEYS[get_weekday_index()]


func get_season() -> Season:
	var month: int = get_month()
	if month >= 3 and month <= 5:
		return Season.SPRING
	if month >= 6 and month <= 8:
		return Season.SUMMER
	if month >= 9 and month <= 11:
		return Season.AUTUMN
	return Season.WINTER


func get_season_key() -> String:
	return SEASON_KEYS[int(get_season())]


func get_hour() -> int:
	var whole_sec: int = _get_whole_seconds_in_day()
	return floori(float(whole_sec) / float(SECONDS_PER_HOUR))


func get_minute() -> int:
	var whole_sec: int = _get_whole_seconds_in_day()
	return floori(float(whole_sec % SECONDS_PER_HOUR) / float(SECONDS_PER_MINUTE))


func get_second() -> int:
	var whole_sec: int = _get_whole_seconds_in_day()
	return whole_sec % SECONDS_PER_MINUTE


func get_time_of_day_hours() -> float:
	return _time_of_day_sec / float(SECONDS_PER_HOUR)


func get_total_elapsed_game_seconds() -> float:
	return _total_elapsed_game_seconds


func get_formatted_time() -> String:
	return "%02d:%02d" % [get_hour(), get_minute()]


func get_time_scale() -> float:
	return time_scale


func set_time_scale(scale: float) -> void:
	time_scale = maxf(0.0, scale)


func get_datetime_dict() -> Dictionary:
	return {
		"year": get_year(),
		"month": get_month(),
		"day": get_day(),
		"weekday_index": get_weekday_index(),
		"weekday_key": get_weekday_key(),
		"season": int(get_season()),
		"season_key": get_season_key(),
		"hour": get_hour(),
		"minute": get_minute(),
		"second": get_second(),
		"formatted_time": get_formatted_time(),
	}


func set_date_time(year: int, month: int, day: int, hour: int, minute: int = 0, second: float = 0.0) -> void:
	var old_total_days: int = _total_days
	var old_season: Season = get_season()

	var clamped_year: int = maxi(1, year)
	var clamped_month: int = clampi(month, 1, MONTHS_PER_YEAR)
	var clamped_day: int = clampi(day, 1, DAYS_PER_MONTH)
	var clamped_hour: int = clampi(hour, 0, HOURS_PER_DAY - 1)
	var clamped_minute: int = clampi(minute, 0, MINUTES_PER_HOUR - 1)
	var clamped_second: float = clampf(second, 0.0, float(SECONDS_PER_MINUTE) - 0.001)

	_total_days = _date_to_total_days(clamped_year, clamped_month, clamped_day)
	_time_of_day_sec = float(clamped_hour * SECONDS_PER_HOUR + clamped_minute * SECONDS_PER_MINUTE) + clamped_second
	_date_initialized_explicitly = true

	if _total_days != old_total_days:
		day_changed.emit(get_year(), get_month(), get_day())
	var new_season: Season = get_season()
	if new_season != old_season:
		season_changed.emit(int(new_season))


func reset_to_initial() -> void:
	var old_total_days: int = _total_days
	var old_season: Season = get_season()

	_apply_initial_values_silent()
	time_scale = DEFAULT_TIME_SCALE
	_date_initialized_explicitly = true

	if _total_days != old_total_days:
		day_changed.emit(get_year(), get_month(), get_day())
	var new_season: Season = get_season()
	if new_season != old_season:
		season_changed.emit(int(new_season))


## -----------------------------------------------------------------------------
## 開発用日時操作
## -----------------------------------------------------------------------------

func dev_advance_hours(hours: float) -> void:
	if hours <= 0.0:
		return
	_advance_game_seconds(hours * float(SECONDS_PER_HOUR))


func dev_advance_days(days: int) -> void:
	if days <= 0:
		return
	_advance_game_seconds(float(days * SECONDS_PER_DAY))


## -----------------------------------------------------------------------------
## セーブ・ロード連携
## -----------------------------------------------------------------------------

func export_save_state() -> Dictionary:
	return {
		"year": get_year(),
		"month": get_month(),
		"day": get_day(),
		"hour": get_hour(),
		"minute": get_minute(),
		"second": get_second(),
		"time_of_day_sec": _time_of_day_sec,
		"total_elapsed_game_seconds": _total_elapsed_game_seconds,
		"time_scale": time_scale,
	}


func apply_save_state(data: Dictionary) -> void:
	if data.is_empty():
		reset_to_initial()
		return

	var old_total_days: int = _total_days
	var old_season: Season = get_season()

	var y: int = maxi(1, int(data.get("year", initial_year)))
	var m: int = clampi(int(data.get("month", initial_month)), 1, MONTHS_PER_YEAR)
	var d: int = clampi(int(data.get("day", initial_day)), 1, DAYS_PER_MONTH)
	_total_days = _date_to_total_days(y, m, d)

	if data.has("time_of_day_sec"):
		var raw_tod: float = float(data.get("time_of_day_sec", 0.0))
		_time_of_day_sec = clampf(raw_tod, 0.0, float(SECONDS_PER_DAY) - 0.001)
	else:
		var h: int = clampi(int(data.get("hour", initial_hour)), 0, HOURS_PER_DAY - 1)
		var mn: int = clampi(int(data.get("minute", initial_minute)), 0, MINUTES_PER_HOUR - 1)
		var sc: float = clampf(float(data.get("second", 0.0)), 0.0, float(SECONDS_PER_MINUTE) - 0.001)
		_time_of_day_sec = float(h * SECONDS_PER_HOUR + mn * SECONDS_PER_MINUTE) + sc

	_total_elapsed_game_seconds = maxf(0.0, float(data.get("total_elapsed_game_seconds", 0.0)))
	time_scale = maxf(0.0, float(data.get("time_scale", DEFAULT_TIME_SCALE)))
	_date_initialized_explicitly = true

	if _total_days != old_total_days:
		day_changed.emit(get_year(), get_month(), get_day())
	var new_season: Season = get_season()
	if new_season != old_season:
		season_changed.emit(int(new_season))


## -----------------------------------------------------------------------------
## 内部計算ヘルパー
## -----------------------------------------------------------------------------

func _apply_initial_values_silent() -> void:
	var y: int = maxi(1, initial_year)
	var m: int = clampi(initial_month, 1, MONTHS_PER_YEAR)
	var d: int = clampi(initial_day, 1, DAYS_PER_MONTH)
	var h: int = clampi(initial_hour, 0, HOURS_PER_DAY - 1)
	var mn: int = clampi(initial_minute, 0, MINUTES_PER_HOUR - 1)
	_total_days = _date_to_total_days(y, m, d)
	_time_of_day_sec = float(h * SECONDS_PER_HOUR + mn * SECONDS_PER_MINUTE)
	_total_elapsed_game_seconds = 0.0


func _date_to_total_days(year: int, month: int, day: int) -> int:
	return (year - 1) * DAYS_PER_YEAR + (month - 1) * DAYS_PER_MONTH + (day - 1)


func _get_whole_seconds_in_day() -> int:
	var whole_sec: int = floori(_time_of_day_sec + TIME_EPSILON_SEC)
	return clampi(whole_sec, 0, SECONDS_PER_DAY - 1)


func _advance_game_seconds(game_sec: float) -> void:
	if game_sec <= 0.0:
		return

	var old_total_days: int = _total_days
	var old_season: Season = get_season()

	_total_elapsed_game_seconds += game_sec
	_time_of_day_sec += game_sec
	_date_initialized_explicitly = true

	if _time_of_day_sec >= float(SECONDS_PER_DAY) - TIME_EPSILON_SEC:
		var extra_days: int = floori((_time_of_day_sec + TIME_EPSILON_SEC) / float(SECONDS_PER_DAY))
		_total_days += extra_days
		_time_of_day_sec -= float(extra_days * SECONDS_PER_DAY)
		if _time_of_day_sec < 0.0:
			_time_of_day_sec = 0.0

	if _total_days != old_total_days:
		day_changed.emit(get_year(), get_month(), get_day())
	var new_season: Season = get_season()
	if new_season != old_season:
		season_changed.emit(int(new_season))
