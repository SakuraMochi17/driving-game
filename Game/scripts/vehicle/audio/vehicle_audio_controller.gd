class_name VehicleAudioController
extends Node
## プロシージャル車両サウンドコントローラ（v0.0.6: チャンネル別 0〜100% 音量即時反映対応）
## 外部音源を使わず AudioStreamGenerator で以下をリアルタイム合成する（自作・追加ライセンス不要）:
##   - エンジン始動音（クランキング）
##   - アイドリング音 / 回転数・負荷に応じた走行音
##   - エンジン停止時の減衰音
##   - 速度・接地輪数に応じたロードノイズ
##   - 中高速域の風切り音
##
## 将来的に車種や動力源（HEV / BEV 等）ごとに異なるサウンドプロファイルへ差し替えられる構造とする。

const MIX_RATE: float = 22050.0
const BUFFER_LENGTH_SEC: float = 0.08
const MAX_MASTER_GAIN: float = 0.42

var _player: AudioStreamPlayer
var _playback: AudioStreamGeneratorPlayback
var _specs: VehicleSpecs
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

# 合成フェーズ・フィルタ状態
var _phase_main: float = 0.0
var _phase_sub: float = 0.0
var _phase_crank: float = 0.0
var _road_lp_state: float = 0.0
var _wind_lp_state: float = 0.0
var _wind_hp_prev: float = 0.0

# 急激な音量変化・音飛びを防ぐための平滑化済みパラメータ
var _smooth_rpm: float = 0.0
var _smooth_load: float = 0.0
var _smooth_engine_gain: float = 0.0
var _smooth_road_gain: float = 0.0
var _smooth_wind_gain: float = 0.0

# 状態追跡・テスト検証用メトリクス
var _prev_ignition_state: PowertrainBase.IgnitionState = PowertrainBase.IgnitionState.OFF
var _shutdown_env: float = 0.0
var _active_profile_id: String = "compact_gasoline_i4"
var _last_engine_freq_hz: float = 0.0
var _last_mode_label: String = "OFF"
var _is_initialized: bool = false

# 音量設定（0〜100%、SettingsManager から即時反映）
var _master_volume_pct: int = 100
var _engine_volume_pct: int = 100
var _road_volume_pct: int = 100
var _wind_volume_pct: int = 100
var _master_volume_mult: float = 1.0
var _engine_volume_mult: float = 1.0
var _road_volume_mult: float = 1.0
var _wind_volume_mult: float = 1.0
var _is_muted: bool = false


func setup_audio(vehicle_specs: VehicleSpecs) -> void:
	_specs = vehicle_specs
	if _specs != null:
		_active_profile_id = _specs.sound_profile_id
	_rng.seed = 4072004

	if _is_initialized:
		return
	_is_initialized = true

	_player = AudioStreamPlayer.new()
	_player.name = "ProceduralVehicleAudio"
	_player.volume_db = -3.0
	add_child(_player)
	_start_playback()


func _ready() -> void:
	# Re-entering the tree after removal restores playback on the same player.
	if _is_initialized:
		_start_playback()


func _start_playback() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MIX_RATE
	gen.buffer_length = BUFFER_LENGTH_SEC
	_player.stream = gen
	_player.play()
	_playback = _player.get_stream_playback() as AudioStreamGeneratorPlayback


func _exit_tree() -> void:
	if is_instance_valid(_player):
		_player.stop()
		_player.stream = null
	_playback = null
	request_ready()


func apply_volume_settings(master_pct: int, engine_pct: int, road_pct: int, wind_pct: int) -> void:
	_master_volume_pct = clampi(master_pct, 0, 100)
	_engine_volume_pct = clampi(engine_pct, 0, 100)
	_road_volume_pct = clampi(road_pct, 0, 100)
	_wind_volume_pct = clampi(wind_pct, 0, 100)

	_master_volume_mult = float(_master_volume_pct) / 100.0
	_engine_volume_mult = float(_engine_volume_pct) / 100.0
	_road_volume_mult = float(_road_volume_pct) / 100.0
	_wind_volume_mult = float(_wind_volume_pct) / 100.0

	_is_muted = (_master_volume_pct <= 0) or (
		_engine_volume_pct <= 0 and _road_volume_pct <= 0 and _wind_volume_pct <= 0
	)

	# 0% 指定チャンネル（またはマスター 0%）は補間を待たず即座にゲイン 0.0 の完全無音とする
	if _master_volume_pct <= 0 or _engine_volume_pct <= 0:
		_smooth_engine_gain = 0.0
	if _master_volume_pct <= 0 or _road_volume_pct <= 0:
		_smooth_road_gain = 0.0
	if _master_volume_pct <= 0 or _wind_volume_pct <= 0:
		_smooth_wind_gain = 0.0


func update_audio(
	delta: float,
	ignition_state: PowertrainBase.IgnitionState,
	rpm: float,
	load: float,
	speed_kmh: float,
	grounded_wheels: int
) -> void:
	if not _is_initialized:
		return

	# エンジン停止直後の短いシャットダウン減衰エンベロープをトリガー
	if _prev_ignition_state == PowertrainBase.IgnitionState.RUNNING and ignition_state == PowertrainBase.IgnitionState.OFF:
		_shutdown_env = 1.0
	_prev_ignition_state = ignition_state

	if _shutdown_env > 0.0:
		_shutdown_env = maxf(_shutdown_env - delta * 2.8, 0.0)

	var target_engine_gain: float = 0.0
	match ignition_state:
		PowertrainBase.IgnitionState.OFF:
			target_engine_gain = 0.18 * _shutdown_env
			_last_mode_label = "STOPPING" if _shutdown_env > 0.01 else "OFF"
		PowertrainBase.IgnitionState.STARTING:
			target_engine_gain = 0.30
			_last_mode_label = "STARTING"
		PowertrainBase.IgnitionState.RUNNING:
			var rpm_norm: float = clampf((rpm - 700.0) / 6000.0, 0.0, 1.0)
			target_engine_gain = clampf(0.18 + rpm_norm * 0.28 + load * 0.22, 0.14, 0.68)
			_last_mode_label = "RUNNING"

	var vol_scale: float = _specs.engine_volume_scale if _specs != null else 1.0
	var eff_engine_mult: float = _master_volume_mult * _engine_volume_mult
	var eff_road_mult: float = _master_volume_mult * _road_volume_mult
	var eff_wind_mult: float = _master_volume_mult * _wind_volume_mult

	target_engine_gain *= vol_scale * eff_engine_mult

	# 速度・接地輪数に応じたロードノイズ
	var ground_factor: float = float(clampi(grounded_wheels, 0, 4)) / 4.0
	var speed_road_norm: float = clampf((speed_kmh - 3.0) / 95.0, 0.0, 1.0)
	var target_road_gain: float = speed_road_norm * speed_road_norm * 0.34 * ground_factor * eff_road_mult

	# 中高速域（25 km/h 以上）からの風切り音
	var speed_wind_norm: float = clampf((speed_kmh - 25.0) / 110.0, 0.0, 1.0)
	var target_wind_gain: float = speed_wind_norm * speed_wind_norm * 0.24 * eff_wind_mult

	# 滑らかな補間で急激な音量変化・クリックノイズを抑制（0% チャンネルは即座に 0.0）
	var smooth_w: float = clampf(delta * 14.0, 0.0, 1.0)
	_smooth_rpm = lerpf(_smooth_rpm, maxf(rpm, 0.0), smooth_w)
	_smooth_load = lerpf(_smooth_load, clampf(load, 0.0, 1.0), smooth_w)
	_smooth_engine_gain = 0.0 if eff_engine_mult <= 0.0 else lerpf(_smooth_engine_gain, target_engine_gain, smooth_w)
	_smooth_road_gain = 0.0 if eff_road_mult <= 0.0 else lerpf(_smooth_road_gain, target_road_gain, smooth_w)
	_smooth_wind_gain = 0.0 if eff_wind_mult <= 0.0 else lerpf(_smooth_wind_gain, target_wind_gain, smooth_w)

	var firing_mult: float = _specs.engine_firing_order_multiplier if _specs != null else 2.0
	_last_engine_freq_hz = maxf((_smooth_rpm / 60.0) * firing_mult, 18.0)

	_fill_audio_buffer(ignition_state)


func _fill_audio_buffer(ignition_state: PowertrainBase.IgnitionState) -> void:
	if _playback == null:
		return
	var frames_available: int = _playback.get_frames_available()
	if frames_available <= 0:
		return

	# 1フレームあたりの過度な計算を避けるため上限を設ける
	var frames_to_push: int = mini(frames_available, 1024)
	if _is_muted or (_smooth_engine_gain <= 0.0001 and _smooth_road_gain <= 0.0001 and _smooth_wind_gain <= 0.0001):
		for _i in range(frames_to_push):
			_playback.push_frame(Vector2.ZERO)
		return

	var base_freq: float = _last_engine_freq_hz
	var inv_mix: float = 1.0 / MIX_RATE

	for _i in range(frames_to_push):
		var eng_sample: float = 0.0
		if _smooth_engine_gain > 0.001:
			if ignition_state == PowertrainBase.IgnitionState.STARTING:
				# セルモーターの脈動クランキング音
				_phase_crank = fmod(_phase_crank + 115.0 * inv_mix, 1.0)
				_phase_sub = fmod(_phase_sub + 6.5 * inv_mix, 1.0)
				var pulse: float = 0.55 + 0.45 * sin(_phase_sub * TAU)
				eng_sample = (sin(_phase_crank * TAU) * 0.65 + sin(_phase_crank * TAU * 2.0) * 0.35) * pulse
			else:
				# 4気筒ガソリンエンジン風（基本燃焼周波数 + 2倍音 + 負荷連動の3倍音/吸気感）
				_phase_main = fmod(_phase_main + base_freq * inv_mix, 1.0)
				_phase_sub = fmod(_phase_sub + (base_freq * 0.5) * inv_mix, 1.0)
				var h1: float = sin(_phase_main * TAU)
				var h2: float = sin(_phase_main * TAU * 2.0)
				var h3: float = sin(_phase_main * TAU * 3.0)
				var sub: float = sin(_phase_sub * TAU)
				var intake_roughness: float = (_rng.randf() * 2.0 - 1.0) * (0.04 + 0.08 * _smooth_load)
				eng_sample = (
					sub * 0.25
					+ h1 * 0.48
					+ h2 * (0.20 + 0.14 * _smooth_load)
					+ h3 * (0.07 + 0.14 * _smooth_load)
					+ intake_roughness
				)

		# ロードノイズ（ローパスノイズ）
		var road_sample: float = 0.0
		if _smooth_road_gain > 0.001:
			var wn_road: float = _rng.randf() * 2.0 - 1.0
			_road_lp_state = lerpf(_road_lp_state, wn_road, 0.08)
			road_sample = _road_lp_state

		# 風切り音（簡易バンドパス風ノイズ）
		var wind_sample: float = 0.0
		if _smooth_wind_gain > 0.001:
			var wn_wind: float = _rng.randf() * 2.0 - 1.0
			_wind_lp_state = lerpf(_wind_lp_state, wn_wind, 0.22)
			var hp: float = _wind_lp_state - _wind_hp_prev * 0.85
			_wind_hp_prev = _wind_lp_state
			wind_sample = hp

		var mixed: float = (
			eng_sample * _smooth_engine_gain
			+ road_sample * _smooth_road_gain
			+ wind_sample * _smooth_wind_gain
		) * MAX_MASTER_GAIN

		# ソフトリミッターでクリッピングを防止
		var safe_sample: float = clampf(tanh(mixed), -0.92, 0.92)
		_playback.push_frame(Vector2(safe_sample, safe_sample))


func get_debug_state() -> Dictionary:
	return {
		"initialized": _is_initialized,
		"profile_id": _active_profile_id,
		"mode": _last_mode_label,
		"engine_freq_hz": _last_engine_freq_hz,
		"engine_gain": _smooth_engine_gain,
		"road_gain": _smooth_road_gain,
		"wind_gain": _smooth_wind_gain,
		"master_volume": _master_volume_mult,
		"engine_volume": _engine_volume_mult,
		"road_volume": _road_volume_mult,
		"wind_volume": _wind_volume_mult,
		"master_volume_pct": _master_volume_pct,
		"engine_volume_pct": _engine_volume_pct,
		"road_volume_pct": _road_volume_pct,
		"wind_volume_pct": _wind_volume_pct,
		"is_muted": _is_muted,
	}
