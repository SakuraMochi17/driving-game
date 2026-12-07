class_name PlayerWalkTestWorld
extends Node3D
## Phase 9-B 独立徒歩検証用テストワールド
## - 通常ワールドと同じ TestWorldBuilder 地形・道路・障害物・駐車中車両を再利用
## - 実ユーザーセーブ (save_slot_0.json) や settings.cfg へ一切書き込みを行わない
## - 正式な乗降機能が存在するように見せる暫定乗降は持たず、純粋に徒歩・カメラ・入力モードを検証する

const COMPACT_CAR_SCENE := preload("res://scenes/vehicles/compact_car.tscn")
const PLAYER_SCENE := preload("res://scenes/player/player_character.tscn")

@onready var world_builder: TestWorldBuilder = get_node_or_null("TestWorldGeometry") as TestWorldBuilder
@onready var _day_night_controller: DayNightController = get_node_or_null("DayNightController") as DayNightController
@onready var _player_spawn: Marker3D = get_node_or_null("PlayerSpawn") as Marker3D
@onready var _vehicle_spawn: Marker3D = get_node_or_null("VehicleSpawn") as Marker3D
@onready var _hud_label: Label = get_node_or_null("WalkHud/TopPanel/StatusLabel") as Label
@onready var _pause_overlay: Control = get_node_or_null("WalkHud/PauseOverlay") as Control

var player: PlayerController
var parked_vehicle: PlayableVehicle
var input_mode_manager: InputModeManager
var game_clock: GameClock


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	input_mode_manager = InputModeManager.new()

	if world_builder != null:
		world_builder.process_mode = Node.PROCESS_MODE_PAUSABLE

	game_clock = GameClock.new()
	game_clock.name = "GameClock"
	game_clock.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(game_clock)

	if _day_night_controller != null:
		_day_night_controller.process_mode = Node.PROCESS_MODE_PAUSABLE
		_day_night_controller.bind_clock(game_clock)
		if world_builder != null and world_builder.has_method("get_station_night_lights"):
			var station_lights: Array = world_builder.call("get_station_night_lights")
			var typed_lights: Array[Node] = []
			for n in station_lights:
				if n is Node:
					typed_lights.append(n as Node)
			_day_night_controller.bind_station_lights(typed_lights)
		_day_night_controller.force_update()

	# 接触・カメラ貫通確認用の駐車車両（入力遮断・PB ON）
	var car_body := COMPACT_CAR_SCENE.instantiate() as RigidBody3D
	car_body.name = "ParkedTestVehicle"
	if _vehicle_spawn != null:
		car_body.transform = _vehicle_spawn.transform
	else:
		car_body.position = Vector3(3.5, 0.02, 4.0)
	car_body.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(car_body)
	parked_vehicle = PlayableVehicle.from_body(car_body)
	if parked_vehicle != null:
		parked_vehicle.set_input_blocked(true)
		if car_body.has_method("set_parking_brake_engaged"):
			car_body.call("set_parking_brake_engaged", true)

	# 徒歩プレイヤー生成
	player = PLAYER_SCENE.instantiate() as PlayerController
	player.name = "PlayerCharacter"
	if _player_spawn != null:
		player.transform = _player_spawn.transform
	else:
		player.position = Vector3(0.0, 0.05, 0.0)
	player.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(player)
	player.bind_input_mode_manager(input_mode_manager)
	player.set_cameras_active(true)

	input_mode_manager.set_mode(InputModeManager.PlayMode.ON_FOOT)
	if _pause_overlay != null:
		_pause_overlay.visible = false


func _process(delta: float) -> void:
	input_mode_manager.step(delta)
	if _hud_label != null and player != null:
		var st: Dictionary = player.get_debug_state()
		_hud_label.text = (
			"[Walk Test] Mode: %s | Cam: %s (C/R3)\n"
			+ "Pos: (%.2f, %.2f, %.2f) | Speed: %.2f m/s (%.1f km/h)\n"
			+ "State: %s | Grounded: %s | PreLandVy: %.2f m/s | FPS: %d\n"
			+ "Controls: WASD/LS Move | Shift/L3 Run | Space/X Jump | Esc/Menu Pause"
		) % [
			st.get("play_mode", "ON_FOOT"),
			st.get("camera_view", "ThirdPerson"),
			player.global_position.x,
			player.global_position.y,
			player.global_position.z,
			float(st.get("horizontal_speed_mps", 0.0)),
			float(st.get("horizontal_speed_mps", 0.0)) * 3.6,
			st.get("locomotion", "IDLE"),
			str(st.get("grounded", false)),
			float(st.get("last_pre_landing_vy_mps", 0.0)),
			Engine.get_frames_per_second(),
		]


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("game_pause", false):
		toggle_pause()
		get_viewport().set_input_as_handled()
		return
	if get_tree().paused and (event.is_action_pressed("ui_cancel", false) or event.is_action_pressed("ui_cancel_action", false)):
		toggle_pause()
		get_viewport().set_input_as_handled()


func toggle_pause() -> void:
	var next_paused: bool = not get_tree().paused
	get_tree().paused = next_paused
	if _pause_overlay != null:
		_pause_overlay.visible = next_paused
	if next_paused:
		input_mode_manager.enter_pause()
	else:
		input_mode_manager.exit_pause(false)
