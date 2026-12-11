class_name WorldManager
extends Node3D
## メインテストワールドの統括コントローラ（v0.0.7）
## GameClock / DayNightController / EconomySystem / SaveManager / SettingsManager / FuelStation を
## 統合し、ポーズ・設定・給油メニュー・セーブ/ロード・オートセーブ・開発用キーを制御する。

const TITLE_SCENE_PATH: String = "res://scenes/ui/title_screen.tscn"
const DEV_FUEL_MULTIPLIERS: Array[float] = [1.0, 20.0, 100.0]
const DEV_TIME_SCALES: Array[float] = [4.0, 60.0, 300.0]

const INTEGRATED_CAR := preload("res://scenes/vehicles/compact_car.tscn")
const LEGACY_CAR := preload("res://scenes/vehicles/compact_car_legacy_v007.tscn")
const PLAYER_SCENE: PackedScene = preload("res://scenes/player/player_character.tscn")
## Phase 9-D: このワールドの施設データ（施設名・座標は各システムへハードコードしない）
const FACILITY_CATALOG: FacilityCatalog = preload("res://resources/facilities/main_test_world_facilities.tres")
const PLAYER_EYE_HEIGHT_M: float = 1.5

var use_legacy_physics := "--legacy-physics" in OS.get_cmdline_user_args()
var vehicle: PlayableVehicle
var player: PlayerController
@onready var follow_camera: FollowCamera = get_node_or_null("FollowCamera") as FollowCamera
@onready var hud: DrivingHud = get_node_or_null("DrivingHud") as DrivingHud
@onready var world_builder: TestWorldBuilder = get_node_or_null("TestWorldGeometry") as TestWorldBuilder

var _fuel_station: FuelStation
var _game_clock: GameClock
var _day_night_controller: DayNightController
var _economy_system: EconomySystem
var _save_manager: SaveManager
var _settings_manager: SettingsManager
var perf_overlay: PerfOverlay
var _input_mode_manager: InputModeManager
var _boarding_service: BoardingService
var _owned_vehicle_id: String = "compact_car_main"
var _mounted_vehicle_id: String = "compact_car_main"
# Phase 9-D: 施設・HOME・インタラクション・位置案内
var _facility_registry: FacilityRegistry
var _home_service: HomeService
var _world_locator: WorldLocatorService
var _facility_builder: FacilityWorldBuilder
var _interaction_scanner: InteractionScanner
# F / Pad A を一度離すまで次のインタラクションを受け付けない（解除は解放イベントと毎フレーム監視で行う）
var _interact_requires_release: bool = false
## Phase 9-E: 事故・損傷・交通 AI の統合ノード
var _damage_traffic: DamageTrafficCoordinator
var _debug_console: DebugConsole
## Phase 9-F: 生活・経済・施設室内・配送・地図の統合ノード
var _life: LifeCoordinator

var _dev_multiplier_index: int = 0
var _dev_time_scale_index: int = 0


func _ready() -> void:
	# ポーズ中でも Esc / Start で再開できるよう WorldManager 自身は常時処理にし、
	# ワールド配下のゲーム進行ノードは明示的に PAUSABLE にする
	process_mode = Node.PROCESS_MODE_ALWAYS
	_input_mode_manager = InputModeManager.new()
	_input_mode_manager.set_mode(InputModeManager.PlayMode.DRIVING)
	_boarding_service = BoardingService.new()

	if world_builder != null:
		world_builder.process_mode = Node.PROCESS_MODE_PAUSABLE
	if follow_camera != null:
		follow_camera.process_mode = Node.PROCESS_MODE_PAUSABLE
		follow_camera.bind_input_mode_manager(_input_mode_manager)

	var scene := LEGACY_CAR if use_legacy_physics else INTEGRATED_CAR
	var body := scene.instantiate() as RigidBody3D
	body.name = "PlayerVehicle"
	body.transform = $VehicleSpawn.transform
	if use_legacy_physics:
		body.position.y += 0.23 # v0.0.7 のスポーン高 0.25 m
	add_child(body)
	# 車両の物理更新後に追従カメラと HUD を更新する従来のツリー順を保つ。
	move_child(body, $VehicleSpawn.get_index() + 1)
	vehicle = PlayableVehicle.from_body(body)
	if vehicle != null:
		_owned_vehicle_id = vehicle.get_owned_vehicle_id()
		_mounted_vehicle_id = _owned_vehicle_id

	# プレイヤーエンティティ（初期状態は運転席へ着座中のため非表示・非アクティブ）
	var p_node := PLAYER_SCENE.instantiate() as PlayerController
	if p_node != null:
		p_node.name = "PlayerCharacter"
		add_child(p_node)
		player = p_node
		player.bind_input_mode_manager(_input_mode_manager)
		_set_player_seated_inactive()

	# 1. 設定・言語の読み込みと即時適用
	_settings_manager = SettingsManager.new()
	_settings_manager.load_settings()
	_settings_manager.apply_language()
	perf_overlay = PerfOverlay.new()
	add_child(perf_overlay)
	apply_graphics_settings(_settings_manager.get_all())

	# 2. ゲーム内時計（4倍速・ポーズ時自動停止）
	_game_clock = GameClock.new()
	_game_clock.name = "GameClock"
	_game_clock.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(_game_clock)

	# 3. 経済・セーブ管理
	_economy_system = EconomySystem.new()
	_save_manager = SaveManager.new()

	# 4. ガソリンスタンド検索・経済/時計接続・オートセーブ接続
	_fuel_station = _find_fuel_station()
	if _fuel_station != null:
		_fuel_station.process_mode = Node.PROCESS_MODE_PAUSABLE
		_fuel_station.bind_economy(_economy_system, _game_clock)
		if not _fuel_station.refuel_completed.is_connected(_on_refuel_settled):
			_fuel_station.refuel_completed.connect(_on_refuel_settled)
		if not _fuel_station.refuel_cancelled.is_connected(_on_refuel_settled):
			_fuel_station.refuel_cancelled.connect(_on_refuel_settled)

	# 5. 昼夜サイクルコントローラ接続
	_day_night_controller = _find_or_create_day_night_controller()
	if _day_night_controller != null:
		_day_night_controller.process_mode = Node.PROCESS_MODE_PAUSABLE
		_day_night_controller.bind_clock(_game_clock)
		if world_builder != null and world_builder.has_method("get_station_night_lights"):
			var station_lights: Array = world_builder.call("get_station_night_lights")
			var typed_lights: Array[Node] = []
			for n in station_lights:
				if n is Node:
					typed_lights.append(n as Node)
			_day_night_controller.bind_station_lights(typed_lights)
		_day_night_controller.force_update()

	# 6. 車両・カメラ・オーディオ音量・HUD バインド
	if vehicle != null:
		vehicle.body.process_mode = Node.PROCESS_MODE_PAUSABLE
		vehicle.set_spawn_transform(vehicle.body.global_transform)
		if world_builder != null:
			vehicle.bind_world_builder(world_builder)
		_apply_audio_settings_to_vehicle(_settings_manager.get_all())
		if follow_camera != null:
			follow_camera.set_target_vehicle(vehicle)
			follow_camera.set_camera_enabled(true)

	if hud != null:
		hud.bind_sources(
			vehicle,
			follow_camera,
			_fuel_station,
			_game_clock,
			_economy_system,
			_save_manager,
			_settings_manager,
			_day_night_controller
		)
		_connect_hud_signals()

	# 7. 施設・HOME・インタラクション・位置案内（Phase 9-D）
	_setup_facilities()

	# 7.5 事故・人体/車両損傷・交通 AI（Phase 9-E）。ヘッドレステストでは交通量 0 が既定
	_setup_damage_and_traffic()

	# 8. タイトル画面の「つづきから」経由なら自動ロード
	if TitleScreen.pending_load_on_world_start:
		TitleScreen.pending_load_on_world_start = false
		perform_load_game()

	_sync_vehicle_input_block()


func _setup_damage_and_traffic() -> void:
	_damage_traffic = DamageTrafficCoordinator.new()
	add_child(_damage_traffic)
	_damage_traffic.setup(self, vehicle, player, _game_clock, _day_night_controller, world_builder, _facility_registry, hud)
	_setup_life()
	_setup_debug_console()


## Phase 9-F
func _setup_life() -> void:
	_life = LifeCoordinator.new()
	add_child(_life)
	_life.setup(self, hud, vehicle, player, _game_clock, _economy_system, _damage_traffic, _facility_registry, _home_service, world_builder, $VehicleSpawn.global_transform)
	_life.modal_changed.connect(func(_o: bool) -> void:
		_interact_requires_release = true
		_sync_vehicle_input_block())
	for t in _life.interiors.get_targets():
		t.availability_checker = _facility_availability.bind(t.payload.get("facility_id", ""))
	for t in _facility_builder.get_targets():
		var fdef: FacilityDefinition = _facility_registry.get_by_id(t.target_id)
		if InteriorManager.has_interior(fdef):
			t.action_key = "INTERACT_ACTION_ENTER"


func get_life() -> LifeCoordinator:
	return _life


## 徒歩の状態でプレイヤーを指定位置へ置く（室内の出入り・救急搬送・退院）。搭乗中なら降車状態へ移す。
func place_player_on_foot(xform: Transform3D) -> void:
	if player == null:
		return
	var was_seated: bool = not is_on_foot()
	player.global_transform = xform
	player.velocity = Vector3.ZERO
	player.clear_external_input()
	player.visible = true
	player.process_mode = Node.PROCESS_MODE_PAUSABLE
	player.collision_layer = 4
	player.collision_mask = 3
	player.set_input_blocked(false)
	player.set_safe_spawn_transform(xform)
	if was_seated and vehicle != null:
		vehicle.set_input_blocked(true)
		vehicle.set_parking_brake_engaged(true)
		_mounted_vehicle_id = ""
	if follow_camera != null:
		follow_camera.set_camera_enabled(false)
	player.set_cameras_active(true)
	if _input_mode_manager != null:
		_input_mode_manager.set_mode(InputModeManager.PlayMode.ON_FOOT, 0.15)
		_input_mode_manager.trigger_boarding_guard(0.18, true)
	_sync_vehicle_input_block()


## 統一デバッグコンソール（F5）。正式配布ビルドでは DebugConsole.is_enabled() が false になり生成しない。
func _setup_debug_console() -> void:
	if not DebugConsole.is_enabled() or _damage_traffic == null or _damage_traffic.hud_overlay == null:
		return
	_debug_console = DebugConsole.new()
	add_child(_debug_console)
	_debug_console.setup(self, _damage_traffic.hud_overlay)
	_damage_traffic.hud_overlay.console = _debug_console
	DebugConsoleItems.register_core(_debug_console, self)
	if _life != null:
		_life.register_debug(_debug_console)
	_debug_console.open_changed.connect(_on_debug_panel_toggled)
	_debug_console.capture_changed.connect(_on_debug_capture_changed)


## 独立ウィンドウのフォーカス切替。ゲーム側へ戻る（capture 解除）ときは F5 パネルを閉じたときと同じ入力ガードを掛ける
func _on_debug_capture_changed(capturing: bool) -> void:
	if capturing:
		_sync_vehicle_input_block()
	else:
		_on_debug_panel_toggled(false)


func get_debug_console() -> DebugConsole:
	return _debug_console


## デバッグ用: 徒歩ならプレイヤーを、運転中なら車両を施設の駐車枠へ移す（通常プレイの移動手段ではない）
func debug_teleport_to_facility(facility_id: String) -> bool:
	var def: FacilityDefinition = _facility_registry.get_by_id(facility_id) if _facility_registry != null else null
	if def == null:
		return false
	if is_on_foot() and player != null:
		player.global_position = def.player_spawn_position + Vector3(0.0, 0.1, 0.0)
		player.velocity = Vector3.ZERO
		return true
	if vehicle != null and def.has_vehicle_parking:
		var res: Dictionary = vehicle.service_relocate(def.get_vehicle_park_transform(), false)
		if bool(res.get("ok", false)) and follow_camera != null:
			follow_camera.snap_to_target()
		return bool(res.get("ok", false))
	return false


## F5 デバッグパネルはモーダル UI として扱う（カーソル表示・見回し / 運転 / 徒歩入力の停止）。
## 閉じたら元のモード・マウスキャプチャへ戻し、押しっぱなしの入力（アクセル・PB・乗降・調べる）は一度離すまで無視する。
func _on_debug_panel_toggled(visible_state: bool) -> void:
	_sync_vehicle_input_block()
	if visible_state:
		return
	if vehicle != null and not is_on_foot():
		vehicle.arm_post_mount_input_guard(0.16)
	if _input_mode_manager != null:
		_input_mode_manager.trigger_boarding_guard(0.18, true)
	if InputMap.has_action("interact") and Input.is_action_pressed("interact"):
		_interact_requires_release = true


## デバッグコンソールがゲーム入力を止めているか（独立ウィンドウではデバッグ側にフォーカスがある間だけ true）
func is_debug_panel_open() -> bool:
	return _debug_console != null and _debug_console.is_input_capturing()


## 他のメニュー（ポーズ・設定・給油・施設情報）表示中は F5 パネルを開かない
func can_open_debug_panel() -> bool:
	if get_tree().paused:
		return false
	return hud == null or not (hud.is_settings_open() or hud.is_refuel_menu_visible() or hud.is_facility_panel_visible())


func get_damage_traffic() -> DamageTrafficCoordinator:
	return _damage_traffic


func _connect_hud_signals() -> void:
	if hud == null:
		return
	if not hud.pause_resume_requested.is_connected(_on_pause_resume_requested):
		hud.pause_resume_requested.connect(_on_pause_resume_requested)
	if not hud.pause_save_requested.is_connected(_on_pause_save_requested):
		hud.pause_save_requested.connect(_on_pause_save_requested)
	if not hud.pause_load_requested.is_connected(_on_pause_load_requested):
		hud.pause_load_requested.connect(_on_pause_load_requested)
	if not hud.pause_title_requested.is_connected(_on_pause_title_requested):
		hud.pause_title_requested.connect(_on_pause_title_requested)
	if not hud.pause_life_requested.is_connected(_on_pause_life_requested):
		hud.pause_life_requested.connect(_on_pause_life_requested)
	if not hud.pause_quit_requested.is_connected(_on_pause_quit_requested):
		hud.pause_quit_requested.connect(_on_pause_quit_requested)
	if not hud.settings_updated.is_connected(_on_settings_updated):
		hud.settings_updated.connect(_on_settings_updated)
	if not hud.menu_state_changed.is_connected(_sync_vehicle_input_block):
		hud.menu_state_changed.connect(_sync_vehicle_input_block)
	var fhud: FacilityHud = hud.get_facility_hud()
	if fhud != null and not fhud.facility_panel_closed.is_connected(_on_facility_panel_closed):
		fhud.facility_panel_closed.connect(_on_facility_panel_closed)


func _find_fuel_station() -> FuelStation:
	if world_builder != null:
		var built_station: FuelStation = world_builder.get_fuel_station()
		if built_station != null:
			return built_station
	var found: Node = find_child("FuelStation", true, false)
	if found is FuelStation:
		return found as FuelStation
	return null


func _find_or_create_day_night_controller() -> DayNightController:
	var found: Node = get_node_or_null("DayNightController")
	if found is DayNightController:
		return found as DayNightController
	var deep: Node = find_child("DayNightController", true, false)
	if deep is DayNightController:
		return deep as DayNightController
	var created := DayNightController.new()
	created.name = "DayNightController"
	add_child(created)
	return created


func get_fuel_station() -> FuelStation:
	if _fuel_station == null or not is_instance_valid(_fuel_station):
		_fuel_station = _find_fuel_station()
		if _fuel_station != null:
			_fuel_station.process_mode = Node.PROCESS_MODE_PAUSABLE
			if _economy_system != null:
				_fuel_station.bind_economy(_economy_system, _game_clock)
			if hud != null:
				hud.set_fuel_station(_fuel_station)
	return _fuel_station


func get_game_clock() -> GameClock:
	return _game_clock


func get_economy_system() -> EconomySystem:
	return _economy_system


func get_save_manager() -> SaveManager:
	return _save_manager


func get_settings_manager() -> SettingsManager:
	return _settings_manager


func get_input_mode_manager() -> InputModeManager:
	return _input_mode_manager


func get_day_night_controller() -> DayNightController:
	return _day_night_controller


func get_player() -> PlayerController:
	return player


func get_boarding_service() -> BoardingService:
	return _boarding_service


func is_on_foot() -> bool:
	return _input_mode_manager != null and _input_mode_manager.get_base_play_mode() == InputModeManager.PlayMode.ON_FOOT


func _process(delta: float) -> void:
	if _input_mode_manager != null:
		_input_mode_manager.step(delta)
	_update_boarding_prompt_hud()
	_poll_interact_release()
	_update_interaction_and_locator(delta)


func _set_player_seated_inactive() -> void:
	if player == null:
		return
	player.clear_external_input()
	player.set_input_blocked(true)
	player.set_cameras_active(false)
	player.velocity = Vector3.ZERO
	player.visible = false
	player.process_mode = Node.PROCESS_MODE_DISABLED
	player.collision_layer = 0
	player.collision_mask = 0


func _update_boarding_prompt_hud() -> void:
	if hud == null or _input_mode_manager == null or _boarding_service == null:
		return
	var mode: InputModeManager.PlayMode = _input_mode_manager.get_mode()
	if mode == InputModeManager.PlayMode.PAUSED or mode == InputModeManager.PlayMode.MODAL_UI:
		hud.set_boarding_prompt(false)
		return
	var modal_open: bool = _is_modal_ui_open()
	var station: FuelStation = get_fuel_station()
	if mode == InputModeManager.PlayMode.ON_FOOT:
		var b_cond: Dictionary = _boarding_service.check_board_conditions(player, vehicle, station, get_tree().paused, modal_open)
		if bool(b_cond.get("allowed", false)):
			hud.set_boarding_prompt(true, tr("HUD_PROMPT_BOARD"), true)
		else:
			hud.set_boarding_prompt(false)
		return
	if mode == InputModeManager.PlayMode.DRIVING and vehicle != null:
		var busy_refuel: bool = station != null and (station.is_refueling() or station.is_settling())
		if not busy_refuel and vehicle.is_stationary() and vehicle.get_horizontal_speed_mps() <= BoardingService.MAX_STOP_HORIZ_SPEED_MPS:
			# 通知の原則: 条件不足はプレイヤーが降車操作をしたとき（try_exit_vehicle）だけ伝える。
			# 停車しただけでは不足条件を出さず、降車できる状態のときだけ控えめな操作案内を出す。
			var e_cond: Dictionary = _boarding_service.check_exit_conditions(vehicle, station, get_tree().paused, modal_open)
			if bool(e_cond.get("allowed", false)):
				hud.set_boarding_prompt(true, tr("HUD_PROMPT_EXIT_READY"), true)
				return
	hud.set_boarding_prompt(false)


func _sync_vehicle_input_block() -> void:
	var paused_now: bool = get_tree().paused
	var modal_open: bool = _is_modal_ui_open()
	if _input_mode_manager != null:
		if paused_now:
			_input_mode_manager.enter_pause()
		elif modal_open:
			if _input_mode_manager.get_mode() == InputModeManager.PlayMode.PAUSED:
				_input_mode_manager.exit_pause(true)
			else:
				_input_mode_manager.enter_modal_ui()
		else:
			var cur_mode: InputModeManager.PlayMode = _input_mode_manager.get_mode()
			if cur_mode == InputModeManager.PlayMode.PAUSED:
				_input_mode_manager.exit_pause(false)
			elif cur_mode == InputModeManager.PlayMode.MODAL_UI:
				_input_mode_manager.exit_modal_ui()

	var driving_allowed: bool = _input_mode_manager == null or _input_mode_manager.is_driving_input_allowed()
	var foot_allowed: bool = _input_mode_manager != null and _input_mode_manager.is_foot_input_allowed()
	var base_on_foot: bool = is_on_foot()

	if vehicle != null:
		vehicle.set_input_blocked(not driving_allowed)
	if player != null:
		player.set_input_blocked(not foot_allowed)
	if hud != null:
		hud.set_play_mode_on_foot(base_on_foot)
	_update_boarding_prompt_hud()


func try_exit_vehicle() -> Dictionary:
	if _boarding_service == null:
		return {"ok": false, "reason_key": "FEEDBACK_EXIT_FAILED"}
	var modal_open: bool = _is_modal_ui_open()
	var res: Dictionary = _boarding_service.try_exit_vehicle(
		vehicle,
		player,
		follow_camera,
		_input_mode_manager,
		get_fuel_station(),
		get_tree().paused,
		modal_open
	)
	if bool(res.get("ok", false)):
		_mounted_vehicle_id = ""
		_sync_vehicle_input_block()
		if hud != null:
			hud.show_notice(tr("FEEDBACK_EXIT_OK_PB"), false)
	else:
		var rk: String = str(res.get("reason_key", "FEEDBACK_EXIT_BLOCKED"))
		if hud != null and rk != "":
			hud.show_notice(tr(rk), true)
	return res


func try_board_vehicle() -> Dictionary:
	if _boarding_service == null:
		return {"ok": false, "reason_key": "FEEDBACK_BOARD_BLOCKED"}
	if _life != null and _life.is_inside_interior():
		return {"ok": false, "reason_key": "FEEDBACK_BOARD_BLOCKED_INTERIOR"}
	# Phase 9-E: 重傷以上では新たに運転を始めない
	if _damage_traffic != null and not _damage_traffic.can_start_driving():
		if hud != null:
			hud.show_notice(tr("FEEDBACK_BOARD_BLOCKED_INJURED"), true)
		return {"ok": false, "reason_key": "FEEDBACK_BOARD_BLOCKED_INJURED"}
	var modal_open: bool = _is_modal_ui_open()
	var res: Dictionary = _boarding_service.try_board_vehicle(
		player,
		vehicle,
		follow_camera,
		_input_mode_manager,
		get_fuel_station(),
		get_tree().paused,
		modal_open
	)
	if bool(res.get("ok", false)):
		_mounted_vehicle_id = str(res.get("mounted_vehicle_id", _owned_vehicle_id))
		if _life != null:
			_life.on_player_boarded()
		_sync_vehicle_input_block()
		if hud != null:
			hud.show_notice(tr("FEEDBACK_BOARD_OK"), false)
	else:
		var rk: String = str(res.get("reason_key", "FEEDBACK_BOARD_BLOCKED"))
		if hud != null and rk != "":
			hud.show_notice(tr(rk), true)
	return res


func toggle_vehicle_boarding() -> Dictionary:
	if is_on_foot():
		return try_board_vehicle()
	return try_exit_vehicle()


func _apply_audio_settings_to_vehicle(settings: Dictionary) -> void:
	if vehicle == null:
		return
	var audio: VehicleAudioController = vehicle.get_audio_controller()
	if audio != null:
		audio.apply_volume_settings(
			int(settings.get("master_volume", 80)),
			int(settings.get("engine_volume", 80)),
			int(settings.get("road_volume", 80)),
			int(settings.get("wind_volume", 80))
		)


func _unhandled_input(event: InputEvent) -> void:
	if hud != null and hud.is_settings_open():
		return

	if event.is_action_pressed("game_pause", false):
		toggle_pause()
		get_viewport().set_input_as_handled()
		return

	if get_tree().paused:
		if event.is_action_pressed("ui_cancel_action", false) or event.is_action_pressed("ui_cancel", false):
			toggle_pause()
			get_viewport().set_input_as_handled()
		return

	# F5 デバッグパネル表示中はゲーム操作（給油・調べる・乗降・復帰・F3 など）を受けない（閉じる操作はパネル側）
	if is_debug_panel_open():
		return

	# 給油メニュー表示中は運転入力・ゲームパッド A（UI 決定と競合する refuel_menu）を遮断する
	if hud != null and hud.is_refuel_menu_visible():
		if event.is_action_pressed("ui_cancel_action", false) or event.is_action_pressed("ui_cancel", false):
			handle_cancel_action()
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey and event.is_action_pressed("refuel_menu", false):
			toggle_refuel_menu()
			get_viewport().set_input_as_handled()
			return
		return

	var station_active: FuelStation = get_fuel_station()
	if station_active != null and station_active.is_refueling() and (event.is_action_pressed("ui_cancel_action", false) or event.is_action_pressed("ui_cancel", false)):
		handle_cancel_action()
		get_viewport().set_input_as_handled()
		return

	# Phase 9-D: 徒歩中の F / Pad A は施設インタラクション（運転中の F / Pad A は従来どおり給油メニュー）
	if InputMap.has_action("interact") and event.is_action_pressed("interact", false) and is_on_foot():
		if _input_mode_manager == null or _input_mode_manager.is_foot_input_allowed():
			try_interact_focused()
			get_viewport().set_input_as_handled()
			return

	if event.is_action_pressed("vehicle_enter_exit", false) and not event.is_echo():
		if _input_mode_manager == null or (_input_mode_manager.is_boarding_toggle_allowed() and not _input_mode_manager.is_transition_guard_active()):
			toggle_vehicle_boarding()
			get_viewport().set_input_as_handled()
			return

	if event.is_action_pressed("vehicle_reset", false):
		if _input_mode_manager == null or _input_mode_manager.is_driving_input_allowed():
			reset_player_vehicle()
		elif hud != null:
			hud.show_notice(InputPromptDb.tr_input("FEEDBACK_RESET_DISABLED_ON_FOOT"), true)
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("refuel_menu", false):
		if _input_mode_manager == null or _input_mode_manager.is_driving_input_allowed():
			request_refuel_menu_from_input()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("ui_cancel_action", false):
		handle_cancel_action()
		get_viewport().set_input_as_handled()
		return


func toggle_pause() -> void:
	var next_paused: bool = not get_tree().paused
	get_tree().paused = next_paused
	if _debug_console != null:
		_debug_console.notify_external_pause_changed()
	if hud != null:
		hud.set_pause_visible(next_paused)
	_sync_vehicle_input_block()


func toggle_debug_hud() -> void:
	if hud == null:
		return
	var shown: bool = hud.toggle_debug_hud()
	hud.show_dev_notice(tr("DEV_NOTICE_DEBUG_HUD_ON") if shown else tr("DEV_NOTICE_DEBUG_HUD_OFF"))


func toggle_road_debug_overlay() -> bool:
	if world_builder == null or not world_builder.has_method("toggle_road_debug_overlay"):
		return false
	var shown: bool = bool(world_builder.call("toggle_road_debug_overlay"))
	if hud != null:
		hud.show_dev_notice(tr("DEV_NOTICE_ROAD_OVERLAY_ON") if shown else tr("DEV_NOTICE_ROAD_OVERLAY_OFF"))
	return shown


## 運転中の F / Pad A（Phase 9-D 最終補修 → 9-E 実機フィードバックで変更）: 給油レーン内で停車・P・エンジン停止のときだけ給油メニューを開く。
## 条件を満たさないときは開かない。範囲内なら不足条件（停車 / P / エンジン停止）を通知する（明示的な給油操作への応答）。
## 範囲外（給油所の外）では何も通知しない（F / Pad A は給油所外では給油操作ではないため。9-E 実機フィードバック）。
## 開いているメニューを閉じる操作と給油中の表示は従来どおり。満タン・残高不足は従来どおりメニュー内で案内する。
## toggle_refuel_menu() 自体（UI・テストからの直接呼び出し）は従来仕様のまま。
func request_refuel_menu_from_input() -> Dictionary:
	var gate: Dictionary = get_refuel_menu_gate()
	if bool(gate["ok"]):
		toggle_refuel_menu()
	elif hud != null and str(gate["notice_key"]) != "":
		hud.show_notice(InputPromptDb.tr_input(str(gate["notice_key"])), true, 2.4)
	return gate


func get_refuel_menu_gate() -> Dictionary:
	var station: FuelStation = get_fuel_station()
	if hud != null and hud.is_refuel_menu_visible():
		return {"ok": true, "notice_key": "", "reason": "menu_open"}
	if station != null and station.is_refueling():
		return {"ok": true, "notice_key": "", "reason": "refueling"}
	if station == null or vehicle == null:
		return {"ok": false, "notice_key": "REFUEL_ERR_NO_STATION", "reason": "no_station"}
	var cond: Dictionary = station.check_refuel_conditions(vehicle)
	if not bool(cond.get("in_zone", false)):
		return {"ok": false, "notice_key": "", "reason": "out_of_zone"}
	if not bool(cond.get("is_stationary", false)):
		return {"ok": false, "notice_key": "REFUEL_ERR_NOT_STATIONARY", "reason": "moving"}
	if not bool(cond.get("is_park_range", false)):
		return {"ok": false, "notice_key": "REFUEL_ERR_NOT_PARK", "reason": "not_park"}
	if not bool(cond.get("is_engine_off", false)):
		return {"ok": false, "notice_key": "REFUEL_ERR_ENGINE_ON", "reason": "engine_on"}
	return {"ok": true, "notice_key": "", "reason": "ready"}


func toggle_refuel_menu() -> void:
	var station: FuelStation = get_fuel_station()
	if hud != null:
		if station != null:
			hud.set_fuel_station(station)
		hud.toggle_refuel_menu()
	_sync_vehicle_input_block()


func handle_cancel_action() -> void:
	var station: FuelStation = get_fuel_station()
	if station != null and station.is_refueling():
		station.cancel_refuel()
		return
	if hud != null and hud.is_refuel_menu_visible():
		hud.set_refuel_menu_visible(false)
	_sync_vehicle_input_block()


func reset_player_vehicle() -> void:
	# 車両リセットは燃料残量も所持金も回復させない
	var station: FuelStation = get_fuel_station()
	if station != null and station.is_refueling():
		station.cancel_refuel()
	if hud != null and hud.is_refuel_menu_visible():
		hud.set_refuel_menu_visible(false)
	# Phase 9-E: R は事故として判定しない。HP・車両損傷・パンク・灯火故障は変更しない
	# 最終補修: 安全な復帰地点がなくテレポートしなかった場合は事故判定も止めない（理由は車両側が通知）
	var applied: bool = false
	if vehicle != null:
		vehicle.reset_vehicle()
		applied = vehicle.was_last_reset_applied()
	if applied and _damage_traffic != null:
		_damage_traffic.on_player_vehicle_reset()
	if applied and follow_camera != null:
		follow_camera.snap_to_target()
	_sync_vehicle_input_block()


## -----------------------------------------------------------------------------
## セーブ / ロード / オートセーブ統合
## -----------------------------------------------------------------------------

func _build_save_payload(is_autosave: bool = false) -> Dictionary:
	var eco_state: Dictionary = _economy_system.export_save_state() if _economy_system != null else {}
	var clk_state: Dictionary = _game_clock.export_save_state() if _game_clock != null else {}
	var veh_state: Dictionary = vehicle.export_save_state() if vehicle != null else {}
	if _save_manager != null:
		var ext: Dictionary = {}
		if _life != null:
			ext[LifeCoordinator.SAVE_KEY] = _life.export_save_ext()
		return _save_manager.build_save_payload(eco_state, clk_state, veh_state, ext, is_autosave)
	return {
		"economy": eco_state,
		"clock": clk_state,
		"vehicle": veh_state,
		"extensions": {},
	}


func perform_manual_save() -> Dictionary:
	if _save_manager == null:
		return {"ok": false, "reason_key": "SAVE_ERR_WRITE_FAILED"}

	var check: Dictionary = _save_manager.can_manual_save(vehicle, get_fuel_station())
	if bool(check.get("allowed", false)) and _life != null:
		var lc: Dictionary = _life.can_save()
		if not bool(lc["ok"]):
			check = {"allowed": false, "reason_key": str(lc["reason_key"])}
	if not bool(check.get("allowed", false)):
		var rk: String = str(check.get("reason_key", "SAVE_ERR_MOVING"))
		if hud != null:
			hud.show_notice(tr(rk), true)
		return {"ok": false, "reason_key": rk}

	var res: Dictionary = _save_manager.save_game(_build_save_payload(false), false)
	if bool(res.get("ok", false)):
		if hud != null:
			hud.show_notice(tr("SAVE_SUCCESS"), false)
	else:
		var err_key: String = str(res.get("error_key", "SAVE_ERR_WRITE_FAILED"))
		if hud != null:
			hud.show_notice(tr(err_key), true)
	return res


func perform_autosave() -> Dictionary:
	if _save_manager == null:
		return {"ok": false, "reason_key": "SAVE_ERR_WRITE_FAILED"}
	var res: Dictionary = _save_manager.save_game(_build_save_payload(true), true)
	if bool(res.get("ok", false)):
		if hud != null:
			hud.show_notice(tr("AUTOSAVE_SUCCESS"), false)
	return res


func perform_load_game() -> Dictionary:
	if _save_manager == null:
		return {"ok": false, "error_key": "LOAD_ERR_NOT_FOUND"}

	var station: FuelStation = get_fuel_station()
	if station != null and station.is_refueling():
		station.cancel_refuel()

	var res: Dictionary = _save_manager.load_game()
	if not bool(res.get("ok", false)):
		var err_key: String = str(res.get("error_key", "LOAD_ERR_CORRUPTED"))
		if hud != null:
			hud.show_notice(tr(err_key), true)
		return res

	var data: Dictionary = res.get("data", {})
	if hud != null and hud.is_facility_panel_visible():
		hud.close_facility_panel()
	if _economy_system != null and data.has("economy"):
		_economy_system.apply_save_state(data["economy"])
	if _game_clock != null and data.has("clock"):
		_game_clock.apply_save_state(data["clock"])
	if _damage_traffic != null:
		_damage_traffic.on_game_loaded()
	if _life != null:
		var ext_all: Variant = data.get("extensions", {})
		var life_ext: Variant = (ext_all as Dictionary).get(LifeCoordinator.SAVE_KEY, {}) if ext_all is Dictionary else {}
		_life.restore_save_ext(life_ext as Dictionary if life_ext is Dictionary else {})
	if vehicle != null and data.has("vehicle"):
		vehicle.apply_save_state(data["vehicle"])
	_set_player_seated_inactive()
	_mounted_vehicle_id = _owned_vehicle_id
	if _input_mode_manager != null:
		_input_mode_manager.clear_boarding_guard()
		_input_mode_manager.set_mode(InputModeManager.PlayMode.DRIVING)
	if follow_camera != null:
		follow_camera.set_camera_enabled(true)
		follow_camera.snap_to_target()
	_sync_vehicle_input_block()
	if _day_night_controller != null:
		_day_night_controller.force_update()

	if hud != null:
		hud.show_notice(tr("LOAD_SUCCESS"), false)
	return res


func _on_refuel_settled(_station_id: String, _fuel_type: String, added_l: float, total_cost_yen: float, _elapsed_game_sec: float) -> void:
	if added_l > 0.0001 or total_cost_yen > 0.0:
		perform_autosave()


func _on_pause_resume_requested() -> void:
	if get_tree().paused:
		toggle_pause()


func _on_pause_life_requested(kind: String) -> void:
	# ポーズを解除してから該当画面を開く（モーダルの入力制御は通常どおり）
	if get_tree().paused:
		toggle_pause()
	if _life != null:
		_life.open_from_pause(kind)


func _on_pause_save_requested() -> void:
	perform_manual_save()


func _on_pause_load_requested() -> void:
	var res: Dictionary = perform_load_game()
	if bool(res.get("ok", false)) and get_tree().paused:
		toggle_pause()


func _on_pause_title_requested() -> void:
	var station: FuelStation = get_fuel_station()
	if station != null and station.is_refueling():
		station.cancel_refuel()
	get_tree().paused = false
	TitleScreen.pending_load_on_world_start = false
	get_tree().change_scene_to_file(TITLE_SCENE_PATH)


func _on_pause_quit_requested() -> void:
	get_tree().quit()


func _on_settings_updated(settings: Dictionary) -> void:
	_apply_audio_settings_to_vehicle(settings)
	apply_graphics_settings(settings)


## 画質設定（影・3D 解像度・VSync・FPS 表示）を反映する。物理・交通量・車両の見た目には触れない
func apply_graphics_settings(settings: Dictionary) -> void:
	GraphicsSettings.apply_all(settings, self)
	if perf_overlay != null:
		perf_overlay.set_overlay_visible(bool(settings.get("show_fps", false)))


## -----------------------------------------------------------------------------
## 開発用テスト操作（デバッグコンソール F5 から呼ぶ。専用ファンクションキーは廃止）
## -----------------------------------------------------------------------------

func dev_set_low_fuel() -> void:
	if vehicle == null or vehicle.get_fuel_system() == null:
		return
	vehicle.get_fuel_system().set_fuel_l(5.0)
	if hud != null:
		hud.show_dev_notice(tr("DEV_NOTICE_FUEL_5L"))


func dev_cycle_fuel_multiplier() -> void:
	if vehicle == null or vehicle.get_fuel_system() == null:
		return
	_dev_multiplier_index = (_dev_multiplier_index + 1) % DEV_FUEL_MULTIPLIERS.size()
	var next_mult: float = DEV_FUEL_MULTIPLIERS[_dev_multiplier_index]
	vehicle.get_fuel_system().set_consumption_multiplier(next_mult)
	if hud != null:
		hud.show_dev_notice(tr("DEV_NOTICE_FUEL_RATE") % int(roundf(next_mult)))


func dev_set_fuel_empty() -> void:
	if vehicle == null or vehicle.get_fuel_system() == null:
		return
	vehicle.get_fuel_system().debug_set_empty()
	if hud != null:
		hud.show_dev_notice(tr("DEV_NOTICE_FUEL_EMPTY"))


func dev_emergency_refill() -> void:
	if vehicle == null or vehicle.get_fuel_system() == null:
		return
	var added: float = vehicle.get_fuel_system().debug_refill_emergency(10.0)
	if hud != null:
		hud.show_dev_notice(tr("DEV_NOTICE_FUEL_REFILL") % added)


func dev_add_money() -> void:
	if _economy_system == null:
		return
	_economy_system.dev_add_balance_yen(10000)
	if hud != null:
		hud.show_dev_notice(tr("DEV_NOTICE_MONEY_ADD") % DrivingHud._format_yen(_economy_system.get_balance_yen()))


func dev_set_low_money() -> void:
	if _economy_system == null:
		return
	_economy_system.dev_set_balance_yen(500)
	if hud != null:
		hud.show_dev_notice(tr("DEV_NOTICE_MONEY_LOW"))


func dev_advance_time_hours() -> void:
	if _game_clock == null:
		return
	_game_clock.dev_advance_hours(2.0)
	if _day_night_controller != null:
		_day_night_controller.force_update()
	if hud != null:
		hud.show_dev_notice(tr("DEV_NOTICE_TIME_HOURS") % _game_clock.get_formatted_time())


func dev_advance_time_day() -> void:
	if _game_clock == null:
		return
	_game_clock.dev_advance_days(1)
	if _day_night_controller != null:
		_day_night_controller.force_update()
	if hud != null:
		hud.show_dev_notice(tr("DEV_NOTICE_TIME_DAY") % [
			_game_clock.get_year(),
			_game_clock.get_month(),
			_game_clock.get_day(),
		])


func dev_cycle_time_scale() -> void:
	if _game_clock == null:
		return
	_dev_time_scale_index = (_dev_time_scale_index + 1) % DEV_TIME_SCALES.size()
	var next_scale: float = DEV_TIME_SCALES[_dev_time_scale_index]
	_game_clock.set_time_scale(next_scale)
	if hud != null:
		hud.show_dev_notice(tr("DEV_NOTICE_TIME_SCALE") % int(roundf(next_scale)))


## -----------------------------------------------------------------------------
## Phase 9-D: 施設・HOME・インタラクション・所有車両位置案内
## -----------------------------------------------------------------------------

func _setup_facilities() -> void:
	_facility_registry = FacilityRegistry.new()
	var load_res: Dictionary = _facility_registry.load_catalog(FACILITY_CATALOG)
	for rej in load_res.get("rejected", []):
		push_warning("Facility rejected: %s" % str(rej))

	_home_service = HomeService.new()
	_home_service.bind_registry(_facility_registry)
	var spawn_xform: Transform3D = $VehicleSpawn.global_transform
	var fallback_player := Transform3D(spawn_xform.basis, spawn_xform.origin - spawn_xform.basis.x * 2.6)
	_home_service.set_fallback_transforms(fallback_player, spawn_xform)
	if FACILITY_CATALOG != null and FACILITY_CATALOG.initial_home_id != "":
		_home_service.set_home(FACILITY_CATALOG.initial_home_id)

	_world_locator = WorldLocatorService.new()
	if vehicle != null:
		_world_locator.register_node_poi(_owned_vehicle_id, WorldLocatorService.PoiCategory.OWNED_VEHICLE, "LOCATOR_OWNED_VEHICLE", vehicle.body)
	for def in _facility_registry.get_all():
		_world_locator.register_facility(def)

	_facility_builder = FacilityWorldBuilder.new()
	_facility_builder.name = "Facilities"
	_facility_builder.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(_facility_builder)
	_facility_builder.build(_facility_registry, world_builder)
	for target in _facility_builder.get_targets():
		target.availability_checker = _facility_availability.bind(target.target_id)

	_interaction_scanner = InteractionScanner.new()


func _facility_availability(_actor: Node, facility_id: String) -> Dictionary:
	var def: FacilityDefinition = _facility_registry.get_by_id(facility_id) if _facility_registry != null else null
	if def == null or not def.enabled:
		return {"ok": false, "reason_key": "INTERACT_REASON_DISABLED"}
	# 情報パネルは営業時間外でも閲覧可（状態欄に営業時間外と表示する）
	return {"ok": true, "reason_key": ""}


func _is_modal_ui_open() -> bool:
	return (hud != null and (hud.is_settings_open() or hud.is_refuel_menu_visible() or hud.is_facility_panel_visible())) or is_debug_panel_open() or (_life != null and _life.is_modal_open())


func _input(event: InputEvent) -> void:
	# 入力ガードの解除は押下イベントの外（解放イベント）で行う
	if _interact_requires_release and InputMap.has_action("interact") and event.is_action_released("interact"):
		_interact_requires_release = false


func _poll_interact_release() -> void:
	if _interact_requires_release and (not InputMap.has_action("interact") or not Input.is_action_pressed("interact")):
		_interact_requires_release = false


func _is_foot_interaction_active() -> bool:
	return (
		is_on_foot()
		and player != null
		and not get_tree().paused
		and not _is_modal_ui_open()
		and (_input_mode_manager == null or _input_mode_manager.is_foot_input_allowed())
	)


## 徒歩視点（カメラ前方・目線高さ）
func _get_foot_view() -> Dictionary:
	var cam: Camera3D = player.get_active_camera() if player != null else null
	var basis: Basis = cam.global_transform.basis if cam != null else player.global_transform.basis
	var fwd: Vector3 = -basis.z
	# 真下/真上を向いた時は前方の水平成分が消えるため、カメラ上方向の水平成分（画面上 = 進行方向）を使う
	if Vector2(fwd.x, fwd.z).length() < 0.2:
		fwd = basis.y * signf(-fwd.y) if absf(fwd.y) > 0.0 else basis.y
	var exclude: Array[RID] = [player.get_rid()]
	return {"eye": player.global_position + Vector3.UP * PLAYER_EYE_HEIGHT_M, "forward": fwd, "exclude": exclude}


func _update_interaction_and_locator(delta: float) -> void:
	if hud == null:
		return
	var foot_active: bool = _is_foot_interaction_active()
	# インタラクション対象・プロンプト
	if foot_active and _interaction_scanner != null:
		var view: Dictionary = _get_foot_view()
		var target: InteractableTarget = _interaction_scanner.update(delta, player, view["eye"], view["forward"], view["exclude"])
		if target != null:
			var info: Dictionary = target.get_prompt_info(player)
			var text: String
			if bool(info["available"]):
				text = tr("INTERACT_PROMPT_FORMAT") % [tr(str(info["action_key"])), tr(str(info["title_key"]))]
			else:
				text = tr("INTERACT_PROMPT_UNAVAILABLE_FORMAT") % [tr(str(info["title_key"])), tr(str(info["reason_key"]))]
			hud.set_interaction_prompt(true, text, bool(info["available"]))
		else:
			hud.set_interaction_prompt(false)
	else:
		if _interaction_scanner != null:
			_interaction_scanner.clear_focus()
		hud.set_interaction_prompt(false)

	# 所有車両の方向・距離（徒歩中のみ）
	var vid: String = _world_locator.get_primary_owned_vehicle_id() if (foot_active and _world_locator != null) else ""
	if vid != "":
		var view2: Dictionary = _get_foot_view()
		var bd: Dictionary = _world_locator.get_bearing_and_distance_to(player.global_position, view2["forward"], vid)
		hud.set_vehicle_locator(bool(bd["found"]), float(bd["distance_m"]), float(bd["relative_angle_rad"]), str(bd.get("compass_dir_key", "")))
	else:
		hud.set_vehicle_locator(false)


## F / Pad A（徒歩中）: フォーカス中の対象を押下時点で再検証してから実行する
func try_interact_focused() -> Dictionary:
	if not _is_foot_interaction_active() or _interaction_scanner == null:
		return {"ok": false, "reason": "inactive"}
	if _interact_requires_release:
		return {"ok": false, "reason": "await_release"}
	if _input_mode_manager != null and _input_mode_manager.is_transition_guard_active():
		return {"ok": false, "reason": "transition_guard"}
	var view: Dictionary = _get_foot_view()
	var check: Dictionary = _interaction_scanner.validate_focused(player, view["eye"], view["forward"], view["exclude"])
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "no_target"))}
	var target: InteractableTarget = check["target"]
	_interact_requires_release = true
	var res: Dictionary = target.execute_interact(player)
	if not bool(res.get("ok", false)):
		if hud != null:
			hud.show_notice(tr(str(res.get("reason_key", "INTERACT_REASON_DISABLED"))), true)
		return {"ok": false, "reason": "unavailable", "target_id": target.target_id}
	var payload: Dictionary = res.get("payload", {})
	var fid: String = str(payload.get("facility_id", ""))
	if _life != null and payload.has("interior_action"):
		_life.handle_interior_action(payload)
	elif _life != null and bool(payload.get("cargo_trunk", false)):
		_life.open_cargo()
	elif fid != "":
		if _life == null or not _life.handle_facility_entrance(fid):
			open_facility_info(fid)
	return {"ok": true, "target_id": target.target_id, "facility_id": fid}


## 施設情報パネルを開く（表示のみ。金銭・時間は消費しない）
func open_facility_info(facility_id: String) -> bool:
	var def: FacilityDefinition = _facility_registry.get_by_id(facility_id) if _facility_registry != null else null
	if def == null or hud == null:
		return false
	var hour: int = _game_clock.get_hour() if _game_clock != null else 12
	var info: Dictionary = {
		"facility_id": def.facility_id,
		"name_key": def.display_name_key,
		"type_key": def.get_type_key(),
		"status_key": "FACILITY_STATUS_OPEN" if def.is_open_at_hour(hour) else "FACILITY_STATUS_CLOSED",
		"service_key": def.get_service_status_key(),
		"is_home": _home_service != null and def.facility_id == _home_service.get_home_id(),
	}
	hud.open_facility_panel(info)
	if _interaction_scanner != null:
		_interaction_scanner.clear_focus()
	_sync_vehicle_input_block()
	return true


func _on_facility_panel_closed() -> void:
	# 閉じた操作（F / Pad A 等）がそのまま次の操作に持ち越されないようにする
	_interact_requires_release = true
	_sync_vehicle_input_block()


func get_facility_registry() -> FacilityRegistry:
	return _facility_registry


func get_home_service() -> HomeService:
	return _home_service


func get_world_locator() -> WorldLocatorService:
	return _world_locator


func get_facility_builder() -> FacilityWorldBuilder:
	return _facility_builder


func get_interaction_scanner() -> InteractionScanner:
	return _interaction_scanner


func is_interact_release_pending() -> bool:
	return _interact_requires_release
