class_name InputModeManager
extends RefCounted
## 操作モードおよび入力状態遷移の基盤（Phase 9-B）
## - DRIVING / ON_FOOT / MODAL_UI / PAUSED / INCAPACITATED の排他状態を一元管理する
## - ポーズや UI 開放時の入力漏れ・マウスキャプチャ解除漏れ・モード切替直後の誤操作を防止する

enum PlayMode {
	DRIVING,
	ON_FOOT,
	MODAL_UI,
	PAUSED,
	INCAPACITATED,
}

signal mode_changed(old_mode: PlayMode, new_mode: PlayMode)

var _current_mode: PlayMode = PlayMode.DRIVING
var _base_play_mode: PlayMode = PlayMode.DRIVING
var _transition_guard_sec: float = 0.0
var _mouse_capture_enabled: bool = true


func get_mode() -> PlayMode:
	return _current_mode


func get_mode_name(mode: int = -1) -> String:
	var target: int = _current_mode if mode < 0 else mode
	match target:
		PlayMode.DRIVING:
			return "DRIVING"
		PlayMode.ON_FOOT:
			return "ON_FOOT"
		PlayMode.MODAL_UI:
			return "MODAL_UI"
		PlayMode.PAUSED:
			return "PAUSED"
		PlayMode.INCAPACITATED:
			return "INCAPACITATED"
	return "UNKNOWN"


func get_base_play_mode() -> PlayMode:
	return _base_play_mode


func set_mouse_capture_enabled(enabled: bool) -> void:
	_mouse_capture_enabled = enabled


func set_mode(new_mode: PlayMode, guard_sec: float = 0.0) -> void:
	if new_mode == PlayMode.DRIVING or new_mode == PlayMode.ON_FOOT:
		_base_play_mode = new_mode
	var old_mode: PlayMode = _current_mode
	_current_mode = new_mode
	if guard_sec > 0.0:
		_transition_guard_sec = maxf(_transition_guard_sec, guard_sec)
	_sync_mouse_mode()
	if old_mode != new_mode:
		mode_changed.emit(old_mode, new_mode)


func enter_pause() -> void:
	set_mode(PlayMode.PAUSED)


func exit_pause(has_modal_ui: bool = false) -> void:
	if has_modal_ui:
		set_mode(PlayMode.MODAL_UI)
	else:
		set_mode(_base_play_mode, 0.10)


func enter_modal_ui() -> void:
	if _current_mode == PlayMode.PAUSED:
		return
	set_mode(PlayMode.MODAL_UI)


func exit_modal_ui() -> void:
	if _current_mode == PlayMode.PAUSED:
		return
	set_mode(_base_play_mode, 0.10)


func step(delta: float) -> void:
	if _transition_guard_sec > 0.0:
		_transition_guard_sec = maxf(_transition_guard_sec - maxf(delta, 0.0), 0.0)


func trigger_transition_guard(duration_sec: float = 0.15) -> void:
	_transition_guard_sec = maxf(_transition_guard_sec, duration_sec)


func is_transition_guard_active() -> bool:
	return _transition_guard_sec > 0.0


func is_driving_input_allowed() -> bool:
	return _current_mode == PlayMode.DRIVING


func is_foot_input_allowed() -> bool:
	return _current_mode == PlayMode.ON_FOOT


func is_look_input_allowed() -> bool:
	return _current_mode == PlayMode.ON_FOOT or _current_mode == PlayMode.DRIVING


func is_on_foot_look_allowed() -> bool:
	return _current_mode == PlayMode.ON_FOOT


func is_camera_toggle_allowed() -> bool:
	return (_current_mode == PlayMode.ON_FOOT or _current_mode == PlayMode.DRIVING) and not is_transition_guard_active()


func is_pause_toggle_allowed() -> bool:
	return _current_mode != PlayMode.INCAPACITATED


func should_capture_mouse() -> bool:
	return _current_mode == PlayMode.ON_FOOT


func _sync_mouse_mode() -> void:
	if not _mouse_capture_enabled:
		return
	if DisplayServer.get_name() == "headless":
		return
	if should_capture_mouse():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
