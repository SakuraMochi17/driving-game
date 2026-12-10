# PLAYER_SYSTEM.md — プレイヤー・乗降・入力・案内システム詳細設計（v0.0.9 / Phase 9-A）

> **位置づけ**: 本書は v0.0.9 に向けたプレイヤー徒歩移動、車両乗降、入力/カメラ/インタラクション制御、車両位置案内（将来マップ対応含む）の詳細設計書です。実装フェーズ（Phase 9-B〜9-D）の正本として参照します。
>
> **凡例**: 本書では **【確定要件】**（ユーザー承認済み仕様）、**【実装提案】**（コード調査に基づく設計案）、**【暫定パラメータ】**（調整前提の数値案）、**【未決事項】**（ユーザー判断待ち）、**【将来拡張】**（v0.0.10 以降）、**【今回対象外】** を明示して区別します。

---

## 1. プレイヤーエンティティ設計（Phase 9-B）

### 1.1 【確定要件】基本仕様
- 車両（`RigidBody3D` / `VehicleController`）と独立したプレイヤーエンティティを構築する。
- 自由な徒歩移動（歩行・走行の 2 段階）とジャンプを可能とする。
- 一人称視点・三人称視点の切り替えに対応する。
- 簡易的な人型 3D モデルを備える（有料素材の無断取得は禁止）。
- キーボード・マウスおよび Xbox 基準ゲームパッドの両方に対応する。
- 地形・建物・車両との衝突判定、重力・落下・段差・坂道に対応する。
- スタミナ・空腹・水分管理は **【今回対象外】** とする。

### 1.2 【実装提案】ノード構成と物理方式の選定

#### CharacterBody3D 採用の評価と選定理由
| 候補方式 | メリット | デメリット / リスク | 判定 |
| :--- | :--- | :--- | :--- |
| **`CharacterBody3D` + `move_and_slide()`** | 坂道角度制限（`floor_max_angle`）、段差スナップ（`floor_snap_length`）、壁ずり、着地状態（`is_on_floor()`）が Godot 標準で安定。運転操作に不要な物理回転や転倒が起きない。 | 車両（`RigidBody3D`）との接触時、一方的に車両を押さない・吹っ飛ばされないよう衝突レイヤーと反力設定の調整が必要。 | **第一候補（採用提案）** |
| `RigidBody3D` + カプセル | 車両との双方向物理反力を自動計算できる。 | 坂道静止維持・段差昇降・視点回転連動の安定制御コストが高く、転倒や微振動が起きやすい。 | 不採用 |

#### 車両・ワールドとの物理相互作用対策（【実装提案】）
1. **コリジョンレイヤー設計（`Game/project.godot` の `layer_names/3d_physics` で定義推奨）**:
   - `Layer 1` (`WorldStatic`): 地面、道路、スロープ、建物、ガードレール、車止め、外周壁。
   - `Layer 2` (`VehicleBody`): 車両本体（`RigidBody3D`）。`Layer 1 | Layer 2` と衝突。
   - `Layer 3` (`PlayerBody`): 徒歩プレイヤー（`CharacterBody3D`）。`collision_mask = Layer 1 | Layer 2`（地形・建物・車両のすべてと衝突）。
   - `Layer 4` (`InteractZone`): 施設・車両のインタラクション検知用 `Area3D`（`monitoring = true`, `monitorable = true`、物理衝突なし）。
2. **車両を押してしまう問題の防止**:
   - `CharacterBody3D` の `move_and_slide()` は既定で接触した `RigidBody3D` に運動量を与えないため、徒歩で車体を押して 940 kg の車を動かしてしまう不自然さは起きない。
   - 逆に、**走行中の車両が徒歩プレイヤーに衝突した場合** は、車両側 `RigidBody3D` には軽微な接触維持、またはプレイヤー側にノックバック＋`AccidentDetector` 経由で人体損傷を適用する（詳細は [DAMAGE_SYSTEM.md](DAMAGE_SYSTEM.md)）。
   - プレイヤーが車両の屋根・ボンネットに乗った状態で車両が動いた場合、`platform_floor_layers` から `Layer 2` を除外する、あるいは乗車外の車両移動時は滑り落ちる挙動とする（車両上に立ったままワープ移動する不具合を防止）。
3. **段差・坂道・落下処理**:
   - `floor_max_angle = deg_to_rad(46.0)`（テストマップの 5.7° 坂道〜急坂に対応）。
   - `floor_snap_length = 0.20` m（ジャンプ未入力時の坂道下りでの浮き上がり防止）。
   - `safe_margin = 0.02` m、`max_slides = 4`。
   - カプセル形状（`CapsuleShape3D`: `radius = 0.28` m, `height = 1.70` m）により、`WheelStop`（高さ `0.16` m）や縁石程度は乗り越え・回避しやすく、車両や建物には引っ掛からないサイズとする。

#### シーン・スクリプト構成（【実装提案】）
- `Game/scenes/player/player_character.tscn`（ルート: `PlayerController extends CharacterBody3D`）
  - `BodyCollision` (`CollisionShape3D` / `CapsuleShape3D(r=0.28, h=1.70)`, center `y = 0.85`)
  - `PlayerVisuals` (`Node3D` / `player_visuals.gd`: 簡易人型メッシュ群。頭部は `Layer 2`、胴・腕・脚は `Layer 1` で分離)
  - `CameraPivot` (`Node3D` at `(0, 1.56, 0)`)
    - `FirstPersonCamera` (`Camera3D`, `cull_mask = Layer 1` のみで自頭部非表示, `near = 0.05`, `fov = 74.0`)
    - `SpringArm3D` (`spring_length = 2.8`, `collision_mask = Layer 1 | Layer 2`, margin `0.2`)
      - `ThirdPersonCamera` (`Camera3D`, `cull_mask = Layer 1 | Layer 2`, `near = 0.1`, `fov = 70.0`)
  - `InteractionRay` / `InteractionArea` (`Area3D` / 前方視線レイ併用でインタラクション対象を検知)
- `Game/scripts/player/player_specs.gd`（`Resource` クラス `PlayerSpecs`）
- `Game/resources/player/default_player_specs.tres`

### 1.3 【実装済み・暫定パラメータ】`PlayerSpecs` Resource 初期値
※ `reference_mass_kg = 65.0` は将来の事故・衝突運動量計算用の基準値であり、`CharacterBody3D` の剛体質量（車両を押す物理質量）としては使用しない。

| パラメータ | 値（SI / 単位） | 根拠・備考 |
| :--- | :--- | :--- |
| `height_m` | `1.70 m` | 確定要件（カプセル全高） |
| `collision_radius_m` | `0.28 m` | 肩幅・車両脇通り抜け考慮（直径 `0.56 m`） |
| `eye_height_m` | `1.56 m` | 身長 `1.70 m` に対する目線高さ |
| `reference_mass_kg` | `65.0 kg` | 確定要件（将来の事故・衝突計算用基準値、物理剛体質量ではない） |
| `walk_speed_mps` | `1.25 m/s`（`4.5 km/h`） | 確定要件（実測 `1.2500 m/s`） |
| `run_speed_mps` | `3.333 m/s`（`12.0 km/h`） | 確定要件（実測 `3.3330 m/s`） |
| `ground_accel_mps2` | `16.0 m/s²` | 応答性と自然な加減速のバランス |
| `ground_decel_mps2` | `22.0 m/s²` | 停止時のキレ（不自然な滑りを防止） |
| `air_control_ratio` | `0.25` | 空中の微調整のみ許可 |
| `jump_height_m` | `0.40 m` | 確定要件（60Hz 離散積分補正込み初速 `~2.72 m/s`・実測到達高 `0.4028 m`） |
| `gravity_mps2` | `9.8 m/s²` | プロジェクト既定重力と統一 |
| `max_floor_angle_deg` | `46.0°` | 最大歩行可能斜度（テスト坂道 5.7°〜急坂対応） |
| `floor_snap_length_m` | `0.20 m` | 下り坂の浮き上がり防止 |
| `step_assist_height_m` | `0.22 m` | 小段差乗り越え上限（高い壁・車両には無効） |
| `third_person_distance_m` | `2.8 m` | 三人称カメラ標準距離（`SpringArm3D`） |
| `third_person_height_m` | `1.52 m` | `CameraPivot` 相対配置高さ |
| `third_person_spring_margin_m` | `0.20 m` | 壁・建物へのカメラ貫通防止余白 |
| `first_person_fov` / `third_person_fov` | `74.0°` / `70.0°` | 車両カメラと統一 |
| `mouse_sensitivity` | `0.0022 rad/px` | `SettingsManager` 将来連動余地を残す |
| `gamepad_look_speed_rad_s` | `2.4 rad/s` | 右スティック視点回転速度 |
| `look_stick_deadzone` | `0.15` | 右スティックドリフト対策デッドゾーン |
| `move_stick_deadzone` | `0.15` | 左スティックドリフト対策デッドゾーン |
| `pitch_min_deg` / `pitch_max_deg` | `-80.0°` / `+80.0°` | ジンバルロック防止 |

### 1.4 簡易人型 3D モデル方針（【実装提案】）
- **Phase 9-B では自作プロシージャル簡易人型モデル（`PlayerVisuals`）を採用**:
  - 既存の `VehicleVisuals` と同じく、スクリプトで `CapsuleMesh` / `BoxMesh` / `SphereMesh` を用いて構築（頭部・バイザー、胴体、左右上腕・前腕、左右大腿・下腿）。
  - 外部有料アセットの取得は行わず、権利関係を完全に自前（All Rights Reserved）で維持。
  - 移動速度に応じた簡易歩行/走行スイング（腕・脚の sin 揺動）と、向きの滑らかな補間を実装。
  - 一人称視点時は頭部・首パーツ（`Layer 2`）を `FirstPersonCamera` の `cull_mask` から除外し、既存の運転席カメラと同一設計で視界遮蔽・セルフクリッピングを防ぐ。
- **【将来拡張】**: 外部 CC0 / 自作 `.glb` キャラクターモデルへ差し替える場合は `PlayerVisuals` ノード配下のみ置換すればよい構造とする。

---

## 2. カメラ統合設計（Phase 9-B / 9-C）

### 2.1 現状コード調査結果
- `Game/scripts/player/follow_camera.gd`（`FollowCamera extends Camera3D`）は現在、車両用の `CHASE`（`self`）と `DRIVER`（車両側 `DriverSeatMarker/DriverCameraRig/DriverCamera`）の 2 モードのみを管理し、`_unhandled_input` で `camera_toggle` を直接消費している。
- `main_test_world.tscn` には `FollowCamera` が直接配置され、`WorldManager` が `follow_camera.set_target_vehicle(vehicle)` でバインドしている。

### 2.2 【実装提案】`CameraCoordinator`（または `FollowCamera` 拡張）による一元切替
- **既存回帰の維持**: `FollowCamera` の公開 API（`set_target_vehicle`, `toggle_mode`, `set_mode`, `get_mode_name`, `get_active_camera`, `snap_to_target`）と既存テストの期待値（`"Chase"` / `"Driver"`）は壊さない。
- **カメラ所有権の明確化**:
  - 乗車中（`DRIVING`）: `FollowCamera` がアクティブ（`CHASE` ↔ `DRIVER`）。`PlayerController` 側の 2 カメラは `current = false`。
  - 徒歩中（`ON_FOOT`）: `PlayerController` 側の `FirstPersonCamera` ↔ `ThirdPersonCamera` がアクティブ。`FollowCamera` および車両 `DriverCamera` は `current = false`。
  - 切替キー `camera_toggle`（`C` / `R3`）の入力処理は、各カメラ個別の `_unhandled_input` ではなく **`PlayMode` を管理する上位（`WorldManager` / `GameModeController`）から現在のモード対象へ委譲**し、乗車・徒歩での二重反応を防ぐ。
- **視点モードの保存**:
  - 徒歩視点モード（`"FirstPerson"` / `"ThirdPerson"`）は `PlayerController` が保持し、一時的な乗車〜降車を跨いで記憶、さらにセーブデータ（`player.camera_mode`）にも保存する。
- **マウスキャプチャ制御と乗車中見回し方針（【確定仕様】Phase 9-B 基盤 + Phase 9-C 車両統合）**:
  - **徒歩中だけでなく、乗車中もマウスおよびゲームパッド右スティックで自由に見回せるようにする**（既存の追従カメラ・運転席カメラの基本追従・固定構造は維持しつつ、見回しオフセット/オービットを加える方式を Phase 9-C で統合する）。
  - Phase 9-B では、マウス相対移動・右スティック（デッドゾーン＋再スケーリング）から角度デルタを算出する軽量な視点入力処理（`PlayerLookInput` 等）を用意し、UI 操作中（`MODAL_UI`）・ポーズ中（`PAUSED`）は視点入力停止＋`Input.MOUSE_MODE_VISIBLE` 復帰を保証する。
  - `ON_FOOT`（および Phase 9-C 以降の `DRIVING` 見回し有効時）は `Input.MOUSE_MODE_CAPTURED` を使用し（ヘッドレス環境やテスト時はウィンドウ制約を考慮して安全動作）、UI・ポーズ突入時は即座に `MOUSE_MODE_VISIBLE` へ戻す。

---

## 3. 乗車・降車システム設計（Phase 9-C）

### 3.1 現状車両の座標・座席配置（調査結果）
- `compact_car.tscn` および `ChassisSuspensionSpecs`:
  - 座標系: `+Z = 前方`, `+Y = 上方`, `+X = 左方`。
  - 全長 `3.70 m`（`LowerBody` 視覚長 `3.95 m`）、全幅 `1.69 m`（半幅 `0.845 m`）、全高 `1.36 m`。
  - `DriverSeatMarker` は `(-0.36, 1.25, 0.08)`（日本風右ハンドル＝車両 **-X 側が運転席側**）。
- `PlayableVehicle` が `VehicleController`（新物理 `RigidBody3D`）と `LegacyVehicleControllerV007`（旧物理 `VehicleBody3D`）の共通窓口であり、`WorldManager`・HUD・給油・セーブはすべて `PlayableVehicle` 経由でアクセスしている。

### 3.2 【確定要件】乗降ルール
1. **降車可能条件**:
   - 車両が停止している（前後方向＋横方向＋上下を含む静止判定）。
   - `P` レンジ **または** パーキングブレーキ（PB）作動中である。
   - 安全な降車位置が存在する。
   - 給油中・UI 操作中等の排他的な操作中ではない。
2. **降車時の動作**:
   - PB を自動作動させる（`vehicle.set_parking_brake_engaged(true)`）。
   - シフト（`P/R/N/D`）・エンジン状態（`OFF/STARTING/RUNNING`）・灯火状態（ヘッドライト・ウインカー・ハザード）は原則維持する。
   - 車両へのプレイヤー操作入力を解除し遮断する（アクセル/ブレーキ/ステアをゼロリセットし `set_input_blocked(true)`）。
   - 安全な位置にプレイヤーを配置する。
   - 徒歩用カメラ・HUD・入力モードへ切り替える。
   - **降車後も車両は物理演算を継続し、エンジンが作動していれば燃料を消費し続ける**（`VehicleController` は `PROCESS_MODE_PAUSABLE` のまま稼働）。
3. **再乗車時の動作**:
   - **PB を自動解除しない**（降車時または駐車時の PB 状態を維持）。
   - 車両状態（エンジン・シフト・灯火）を維持する。
   - 運転可能な健康状態（`PlayerHealthSystem.can_drive()`：`SEVERE` 以上でない＝`HP >= 30`、暫定閾値は [DAMAGE_SYSTEM.md](DAMAGE_SYSTEM.md) 参照）であることを確認する。

### 3.3 【実装提案】`BoardingService` 乗降判定・安全位置探索・失敗時復元

#### 複数車両対応を見据えた関連付け構造
- `VehicleController` / `LegacyVehicleControllerV007` は既に `owned_vehicle_id: String = "owned_compact_01"` を保持。
- `PlayableVehicle` に `get_owned_vehicle_id() -> String` および車両乗降アンカー取得 API（`get_exit_candidate_transforms()`）を追加。
- `WorldManager`（または `VehicleRegistry`）は `vehicle_id -> PlayableVehicle` マップを管理し、プレイヤー状態は `mounted_vehicle_id: String`（徒歩時は `""`）と `owned_vehicle_id: String`（所有車両 ID `"owned_compact_01"`）を分離して保持する。

#### 停止判定・姿勢・車両損傷条件の詳細（確認事項への回答）
- **停止判定（前後＋横＋上下）**:
  - `vehicle.is_stationary()`（既存の静止保持判定またはヒステリシス） **かつ** `vehicle.get_horizontal_speed_mps() < 0.30` **かつ** `absf(vehicle.body.linear_velocity.y) < 0.50` **かつ** `vehicle.body.angular_velocity.length() < 0.35 rad/s`。
  - 既存の `VehicleController.get_horizontal_speed_mps()` は `Vector2(linear_velocity.x, linear_velocity.z).length()` であり前後・横の双方を含んでいる。さらに角速度・鉛直速度を加えることで回転中・落下中の誤降車を防止。
- **P レンジ / PB 条件**:
  - `vehicle.get_shift_position_name() == "P" or vehicle.is_parking_brake_indicator_on()`。
- **横転・空中・車両損傷時の条件**:
  - **空中**: 接地輪数 `vehicle.get_grounded_wheel_count() == 0` かつ `absf(linear_velocity.y) >= 0.50`（落下中）は降車不可。ただし、岩や車止めに乗り上げて傾き静止している状態（速度ゼロ）は脱出可能とするため、姿勢チェックと地面レイキャストで判定する。
  - **横転時（`vehicle.is_rolled_over()` / `up_alignment < 0.5`）**: 横転して動かなくなった場合に車内に閉じ込められて進行不能にならないよう、**静止かつ周囲の地面上に安全な着地候補点がある場合のみ「緊急降車（横転脱出）」を許可**し、車両の水平ローカルではなくワールド水平（`Vector3.UP` 基準）で運転席側/反対側/後方に着地候補を算出する。
  - **車両損傷時**: 車両が故障・走行不能（`0%`）であっても停止していれば**降車可能**とする（むしろ整備工場・病院へ徒歩移動・レッカー手配するために降車が必須）。

#### 安全な降車位置の探索アルゴリズム（優先順位と検査項目）
`compact_car`（幅 `1.69 m`、全長 `3.95 m`、RHD 運転席 `-X`）およびプレイヤーカプセル（`r = 0.28 m`, `h = 1.70 m`）に基づく候補オフセット（車両中心からのワールド水平投影距離）：
1. **運転席側（右側: `-X`）**: 横オフセット `1.45 m`（`0.845 + 0.28 + 0.325`）、前後 `z = +0.08 m`
2. **助手席側（左側: `+X`）**: 横オフセット `1.45 m`、前後 `z = +0.08 m`
3. **車両後方（`-Z`）**: 前後オフセット `-2.60 m`（`1.975 + 0.28 + 0.345`）、横 `x = 0.0 m`
4. **車両前方（`+Z`）**: 前後オフセット `+2.60 m`、横 `x = 0.0 m`
5. **緊急オフセット（上記 4 箇所が壁等で塞がれた場合のフォールバック）**: 運転席側・助手席側・後方の斜め方向（±45° 距離 `2.0〜2.8 m`）を予備探索。

各候補地点での安全検査（すべてパスした最初の候補を採用）：
1. **地面検出**: `(cand_x, vehicle_y + 1.8, cand_z)` から下向き `4.5 m` レイキャスト（`Layer 1` 対象、車両除外）。ヒット無し（崖外等）は却下。
2. **傾斜・段差確認**: 地面法線と `Vector3.UP` の角度 `<= 45.0°`、かつ地面高さと車両基準地面高さの差 `<= 1.2 m`。
3. **障害物・頭上空間確認**: 着地位置 `hit_pos + Vector3(0, 0.87, 0)`（浮上余裕 `0.02 m`）に `CapsuleShape3D(r=0.30, h=1.70)` で `PhysicsDirectSpaceState3D.intersect_shape()`（`Layer 1 | Layer 2` 検査、プレイヤー自身除外）を実行し、ヒット 0 件（壁・建物・車両・低天井との干渉なし）を確認。
4. **車両向きへの視線**: プレイヤー初期向き（yaw）は車両側面に正対、または車両と同じ前方向きに設定。

#### 失敗時復元・入力持ち越し/二重処理防止
- **トランザクション型状態遷移**:
  1. 事前条件をすべて検証し、安全な着地座標 `exit_xform` を確定させてから状態を切り替える（**検証中に車両・プレイヤー・カメラ・入力状態を一切変更しない**）。検証失敗時は即座に理由フィードバックキー（例: `FEEDBACK_EXIT_NEED_STOP`, `FEEDBACK_EXIT_NEED_PARK_OR_PB`, `FEEDBACK_EXIT_BLOCKED`）を返して何もしない。
  2. 確定後のコミット手順:
     - 車両側: `set_parking_brake_engaged(true)` → `set_input_blocked(true)`（入力・キーボードスロットル即時ゼロ化）
     - プレイヤー側: `global_transform = exit_xform`, `velocity = Vector3.ZERO`, ツリー有効化・コリジョン有効化
     - 入力・モード側: `InputModeManager.transition_to(ON_FOOT)` + **`0.15 s`（または当該アクション解放まで）の乗降クールダウン & アクション抑止フラグ**を設定し、降車キーの連続押下による即再乗車やジャンプ等の誤爆を完全に防ぐ。
     - カメラ・HUD 側: カメラ切替 → HUD を徒歩モードへ切替。
- **再乗車時のチェックと状態遷移**:
  1. 車両の乗車可能距離内（車体表面から `<= 2.2 m`、または `VehicleInteractZone` 重複内）にいるか確認。
  2. モーダル UI・給油・搬送中ではないか確認。
  3. 健康状態確認: `PlayerHealthSystem.can_drive()` が `false`（重傷 `SEVERE` / 行動不能）なら乗車を拒否し、`FEEDBACK_CANNOT_DRIVE_SEVERE` を通知（**【未決事項】** 重傷時に「運転席に座って休憩・車内で休む」等を許可するなら別途仕様化するが、v0.0.9 では要件「重傷時は運転できない」に従い再乗車自体を拒否またはエンジン/シフト不可とする設計を整理。再乗車自体を拒否する方が誤解がないため推奨）。
  4. 乗車確定時: プレイヤーの速度ゼロ化＆非表示/ツリー衝突無効化 → 車両 `set_input_blocked(false)`（PB・シフト・エンジン・灯火は維持）→ カメラを `FollowCamera` へ復帰 → HUD を乗車モードへ切替 → アクション解放ガード適用。

---

## 4. 入力・操作モード・インタラクション基盤設計（Phase 9-C / 9-D）

### 4.1 既存 `InputMap` 競合調査（`Game/project.godot` 実コードベース）
既存の `Game/project.godot` には以下のアクションが定義されている：
- `ui_accept` (`Enter`, `Space` [32], `Pad A` [0])
- `ui_cancel` (`Esc`, `Pad B` [1])
- `drive_throttle` (`W`, `↑`, `RT` [axis 5])
- `drive_brake` (`S`, `↓`, `LT` [axis 4])
- `drive_steer_left` (`A`, `←`, `LS Left` [axis 0 -])
- `drive_steer_right` (`D`, `→`, `LS Right` [axis 0 +])
- `drive_handbrake` (`Space` [32], `Pad X` [2])
- `shift_towards_p` / `shift_towards_d` (`Q` / `E`, `LB` / `RB` [9/10])
- `engine_toggle` (`I`, `Pad Y` [3])
- `camera_toggle` (`C`, `Pad R3` [8])
- `vehicle_reset` (`R`)
- `game_pause` (`Esc`, `Pad Menu/Start` [6])
- `refuel_menu` (`F`, `Pad A` [0])
- `ui_cancel_action` (`Pad B` [1])
- `headlight_toggle` (`L`, `D-Pad Up` [11])
- `blinker_left` / `blinker_right` / `hazard_toggle` (`Z` / `X` / `H`, `D-Pad L/R/D` [13/14/12])
- `hud_debug_toggle` (`F3`)

**重大な競合の発見**:
1. **`Space` / `Pad X`**: 乗車中は `drive_handbrake`、徒歩中は候補 `walk_jump`（ジャンプ）。さらに `Space` は Godot 標準の `ui_accept` にも割り当て済み。
2. **`F` / `Pad A`**: 乗車中（給油所内）は `refuel_menu`、徒歩中は候補 `interact`（インタラクション）。さらに `Pad A` は `ui_accept` とも重複。
3. **`G` / `Pad B`**: `G` キーは未割当で安全だが、**`Pad B`（button 1）は既存の `ui_cancel` / `ui_cancel_action` と重複**する！
   - 給油パネル・設定画面・病院/修理画面・ポーズ画面が開いているときに `Pad B` を押すと、UI を閉じる操作になるべきで、絶対に「乗降（降車）」が同時発動してはならない。
   - **また、ゲームパッドの L3 (`button 7`)・R3 (`button 8`) のボタンインデックス確認**: `project.godot` では `camera_toggle` が `button_index: 8`（Godot `JOY_BUTTON_RIGHT_STICK = 8`）に設定済み。`L3`（走る）は `JOY_BUTTON_LEFT_STICK = 7` となる。

### 4.2 【実装提案】操作モード一元管理（`InputModeManager` / `PlayMode`）

コンテキスト依存の入力遮断とアクション定義を整理する：

```text
PlayMode:
  DRIVING        # 乗車運転中（車両入力有効、徒歩入力無効、G/Bで降車判定）
  ON_FOOT        # 徒歩移動中（徒歩入力有効、車両入力無効、G/Bで乗車、F/Aでインタラクション）
  MODAL_UI       # 給油・病院・整備工場・休息・確認ダイアログ表示中（UIフォーカス操作のみ有効、乗降・走行・徒歩すべて無効）
  PAUSED         # ポーズ・設定画面（get_tree().paused = true、Esc/Menu/Bで閉じるのみ）
  INCAPACITATED  # HP0搬送演出中（全操作無効）
```

#### 新規追加 `InputMap` アクション（既存アクションは無変更で維持）
| アクション名 | キーボード | ゲームパッド | 有効モード | 備考 |
| :--- | :--- | :--- | :--- | :--- |
| `walk_forward` / `walk_back` / `walk_left` / `walk_right` | `W` / `S` / `A` / `D`（矢印併記可） | `Left Stick` (dz `0.15`) | `ON_FOOT` のみ | `drive_*` とは別アクションとして定義し、入力読み取り自体をモードで分離 |
| `walk_sprint` | `Shift` (`KEY_SHIFT`) | `L3` (`button 7`) | `ON_FOOT` のみ | トグルではなくホールド優先（将来設定でトグル切替可） |
| `walk_jump` | `Space` (`KEY_SPACE`) | `X` (`button 2`) | `ON_FOOT` のみ | `allow_echo = false` |
| `vehicle_enter_exit` | `G` (`KEY_G`) | `B` (`button 1`) | `DRIVING` / `ON_FOOT` のみ | `MODAL_UI` / `PAUSED` では **絶対無効**。イベント消費時は `set_input_as_handled()` + 0.15s クールダウン |
| `interact` | `F` (`KEY_F`) | `A` (`button 0`) | `ON_FOOT`（および既存の車内給油は `refuel_menu` と協調） | 乗車中ガソリンスタンド内は既存どおり `refuel_menu` として動作 |
| `camera_toggle`（既存流用） | `C` | `R3` (`button 8`) | `DRIVING` / `ON_FOOT` | 現在のモードのカメラのみ切替 |
| `game_pause`（既存流用） | `Esc` | `Menu` (`button 6`) | `DRIVING` / `ON_FOOT` / `PAUSED` | `MODAL_UI` 中はまずモーダルを閉じるか仕様統一 |

#### 入力持ち越し・二重処理防止ルール
1. **`_unhandled_input` の優先順位統一**:
   - `WorldManager`（または `GameModeController`）が `MODAL_UI` と `PAUSED` の優先ゲートを一元制御し、`MODAL_UI` 中に `ui_cancel` / `ui_cancel_action` が押されたらモーダル閉鎖で `get_viewport().set_input_as_handled()` を呼び、**背後の `vehicle_enter_exit`（Pad B）へ絶対に貫通させない**。
2. **モード遷移時のアクション消費ガード**:
   - 乗降直後は `vehicle_enter_exit` が離されるまで（または `0.18 s`）再乗降をロック。
   - 乗車直後は `walk_jump`（Space）の残留で `drive_handbrake` が誤作動しないよう、`allow_echo = false` と遷移直後 `0.15 s` のトグル抑止（またはキー解放待ち）を適用。
3. **車内給油の維持**:
   - 確定要件どおり、既存の車内給油方式（乗車中にスタンド枠内で `F` / `A`）をそのまま維持する。徒歩で給油スタンドに近づいた場合は案内のみ（例：「車に乗ったまま給油エリアで F/A」または将来対応表示）とし、仕様混乱を防ぐ。

### 4.3 【実装提案】汎用インタラクション基盤（Phase 9-D）
将来施設（店舗・宿泊・病院・整備工場・給油機/充電器・仕事受付・配送荷物）を統一的に扱える契約を設計する。

- **インタラクション対象クラス `InteractableTarget`（`Area3D` ベースのコンポーネント、またはノードメタ/グループ `"interactable"` 規約）**:
  - プロパティ:
    - `target_id: String`
    - `target_type: String`（`"vehicle"`, `"hospital"`, `"repair_shop"`, `"rest_spot"`, `"fuel_station"`, `"store"`, `"inn"`, `"job_desk"`, `"cargo"`）
    - `display_name_key: String`
    - `prompt_action_key: String`（例: `"PROMPT_INTERACT_HOSPITAL"`, `"PROMPT_BOARD_VEHICLE"`）
    - `priority: int`（複数重なり時の優先度）
    - `max_distance_m: float = 3.0`
    - `enabled: bool = true`
  - メソッド / シグナル契約:
    - `can_interact(actor: Node) -> Dictionary`（`{"ok": bool, "reason_key": String}`）
    - `get_prompt_info(actor: Node) -> Dictionary`（`{"title_key": String, "hint_key": String, "available": bool}`）
    - `execute_interact(actor: Node) -> Dictionary`（または `interacted(actor)` シグナル）
- **プレイヤー側検知 `InteractionScanner`（`PlayerController` 配下）**:
  - 徒歩時のみ動作し、プレイヤー前方視線＋近接球（半径 `2.8 m`）から `Layer 4` 対象を収集。
  - 距離・視線内積・`priority` で最適 1 件のみをフォーカス対象（`focused_target`）として選定し、HUD にインタラクションプロンプトを表示する。
  - 自動車（`VehicleController` / `LegacyVehicleControllerV007`）には近接検知用 `VehicleInteractZone`（または距離＋バウンディングボックス判定）を持たせ、車両周辺では `F/A` または `G/B` での乗車導線を明確化する（**【Phase 9-C 実装済】** 乗降専用キー `G/B` を車両乗降の主操作とし、車両近接時は HUD に `[G / B] 乗車`、停車時は降車可能/条件ヒントを表示。`F/A` を施設・給油等と分離することで誤爆を防止）。
    - **`BoardingService` (`Game/scripts/systems/boarding_service.gd`)**: 停車判定（`is_stationary() == true`, `horizontal_speed <= 0.10 m/s`, `vertical_speed <= 0.25 m/s`, `angular_speed <= 0.25 rad/s`, `up_alignment >= 0.70`, `grounded_wheels >= 2`）＋ `P` または `PB` ＋非給油＋非ポーズ＋非モーダルを確認後、右ハンドル運転席側 `-X` 優先の 6 候補安全位置（`driver_side` `-X` → `passenger_side` `+X` → `rear` `-Z` → `front` `+Z` → `rear_right_diag` → `rear_left_diag`）で壁貫通レイ＋地面レイ＋`46°`/段差 `1.2 m`＋カプセルクリアランス（車体 `Layer 2` 含む）を検証し、原子的トランザクションで状態遷移（失敗時は一切無変更・無矛盾復元）。降車時は `PlayerController` 本体を直立（`Basis.IDENTITY`）のまま配置し、`CameraPivot` のみ初期視線 `yaw` を適用、`PlayerController` 側は実際の `CameraPivot.global_transform.basis` を水平投影して移動方向および `PlayerVisuals` のローカル向きを算出することで、降車直後の二重回転による逆方向歩行を完全に防止している。
    - **自動 PB と状態維持**: 降車時は PB 自動作動（既存シフト・エンジン・灯火状態維持・アイドリング時は燃料消費継続）、再乗車時は PB 解除せず維持。
    - **`FollowCamera` (`Game/scripts/player/follow_camera.gd`)**: `PlayerLookInput` を共有し、`DRIVER`（`DriverCameraRig` 回転・左右 `±105°`・上下 `-35°〜+45°`・自動復帰なし）と `CHASE`（360° オービット・`-15°〜+45°`・障害物レイキャスト短縮＋地面クリアランス確保・2 秒無操作後の自動復帰、`V`/中ボタン `camera_recenter` で正面復帰）を実装。
    - **`WorldManager` / `InputModeManager` / `DrivingHud`**: `DRIVING` / `ON_FOOT` の両方でマウスキャプチャを有効化、`PAUSED` / `MODAL_UI` 退出時の `Pad B` / 長押し誤連鎖ガード・乗車直後アクセル/PB 持ち越しガードを適用、`ON_FOOT` 中は `R`（`vehicle_reset`）と車内給油（`F`）を無効化。UI バージョン表記は `AppVersion`（`Game/project.godot` の `config/version` 参照、`v0.0.9-dev`）で一元管理し、`user://` 保存先互換維持のため `config/name="driving-game (v0.0.7)"` は不変維持。

#### 【Phase 9-D 実装済】インタラクション基盤の確定仕様
- **`InteractableTarget`**（`Game/scripts/interaction/interactable_target.gd`、`Node3D`・グループ `"interactable"`）: ノード位置＝インタラクション位置（地面高さ）。`target_id` / `target_type` / `display_name_key` / `action_key` / `priority` / `max_distance_m`（施設は 3.0 m）/ `requires_line_of_sight` / `enabled`、`availability_checker: Callable` で利用可否、`can_interact()` / `get_prompt_info()` / `execute_interact()` と `interacted` シグナル。自身の建物コリジョンは遮蔽判定から除外。
- **`InteractionScanner`**（`RefCounted`、`WorldManager` が保持。設計案の「`PlayerController` 配下」から変更し、プレイヤー本体を無変更に保った）: 徒歩中のみ毎フレーム評価。水平距離 ≤ `max_distance_m`、高低差 ≤ 2.0 m、カメラ前方 ±75°（1.0 m 以内は方向不問）、目線（足元 + 1.5 m）→ 対象（+1.1 m）のレイで Layer 1/2 の遮蔽なし、`enabled`。スコア = 距離 + (1 − 前方内積) × 1.5 − priority × 0.75。**ちらつき防止**: 保持中は距離 +0.35 m・±85° まで維持、別候補への切替はスコア差 0.5 以上が 0.15 s 継続した場合のみ。**押下時再検証**: `F / Pad A` 押下時点で保持条件を再評価し、範囲外・壁越し・利用不可を拒否。利用不可対象はプロンプトに理由を表示し、押下しても実行しない。
- **入力**: 新規アクション `interact`（`F` / Pad `A`）。徒歩中のみ施設インタラクションに使い、運転中の `F / Pad A` は給油メニュー（`refuel_menu`）。**2026-12-10 最終補修**: 運転中の `F / Pad A` は給油レーン内で停車・`P`・エンジン停止のときだけメニューを開き（`WorldManager.get_refuel_menu_gate()`、条件は `FuelStation.check_refuel_conditions()` の範囲・停車・P・エンジン停止を流用）、範囲内では不足条件を通知のみで案内する（範囲外の通知は **9-E 実機フィードバックで廃止**: 範囲外では何も出さない。§6.1）。満タン・残高不足は従来どおりメニュー内で案内。給油量・決済・給油中の操作は無変更。乗降 `G / Pad B` とは分離。押下は非リピートのみ有効。実行後・パネルを閉じた後は `interact` を一度離すまで次の実行を受け付けない（解除は **解放イベント（`_input`）と毎フレーム監視** で行い、押下イベント内では判定しない＝Phase 9-C PB 不具合の教訓）。`InputModeManager` の遷移ガード中も無効。
- **レイアウト（2026-12-10 実機フィードバック修正）**: `FacilityHud` は `set_anchors_and_offsets_preset(PRESET_FULL_RECT)` で親 `RootControl` 全面に広げ、子は「アンカー点＋左右（上下）均等の成長方向＋最小サイズ」で配置する（プロンプト: 下端中央・画面下から 168 px、案内: 上端中央 118 px、パネル: 中央）。幅は画面幅に応じて `resized` で更新し、長い英語は折り返す。
- **施設情報パネル**（`FacilityHud`、`MODAL_UI`）: 表示中は徒歩入力をブロック。`Esc` / Pad `B` / `F` / Pad `A` / 閉じるボタン（`Space` / `Enter` は `ui_accept` として解放時に決定）で閉じる。ポーズ（Start）中はパネルを保持し、解除後も `MODAL_UI` に戻る。UI 解除時に `Space` / Pad `X` が押されたままならジャンプへ持ち越さない（`PlayerController.set_input_blocked(false)` で解放待ちを設定）。

---

## 5. 車両位置案内・将来マップ対応インターフェース（Phase 9-D）

### 5.1 【確定要件】
- 徒歩中は所有車両の方向と距離を HUD で案内する。
- 今回は本格的なミニマップを実装しない。
- 将来的にミニマップ・全体マップ上へ「プレイヤー」「所有車両」「店舗」「病院」「整備工場」「ガソリンスタンド」「充電施設」「仕事・配送先」を表示できる共通位置情報取得インターフェースを設ける。
- HUD と車両実体を過度に密結合させない。車両の移動・搬送・ロード後も位置案内が正しく更新される。

### 5.2 【実装提案】`WorldLocatorService`（共通 POI インターフェース）
`WorldManager` が保持・管理する純粋参照サービス（`RefCounted`）として定義する：

```gdscript
enum PoiCategory {
    PLAYER,
    OWNED_VEHICLE,
    HOME,
    FUEL_STATION,
    EV_CHARGER,
    HOSPITAL,
    REPAIR_SHOP,
    STORE,
    INN,
    JOB_DESK,
    DELIVERY_TARGET,
}
```

- **登録 API**:
  - `register_poi_provider(poi_id: String, category: PoiCategory, label_key: String, getter: Callable, active_getter: Callable = Callable())`
  - もしくは対象 `Node3D` の弱参照 `weakref(node)` を登録し、破棄時自動除外。
  - 車両のレッカー搬送、HP0 搬送、ロード、新旧物理切替のどれが起きても、`WorldLocatorService` は常に最新ノード位置（`owned_vehicle_id` 紐付けの現在座標）を返すためズレが生じない。
- **クエリ API（HUD / 将来ミニマップ共通）**:
  - `get_all_pois() -> Array[Dictionary]`（`{"id", "category", "label_key", "world_position", "yaw_rad", "visible_on_map"}`）
  - `get_pois_by_category(category: PoiCategory) -> Array[Dictionary]`
  - `get_bearing_and_distance_to(from_pos: Vector3, from_forward: Vector3, poi_id: String) -> Dictionary`:
    - `found: bool`
    - `distance_m: float`
    - `world_pos: Vector3`
    - `relative_angle_rad: float`（プレイヤー視線正面が `0`、右が `+`、左が `-`、`atan2` で算出）
    - `compass_dir_key: String`（8 方位または矢印記号用キー）
- **徒歩中 HUD 表示**:
  - 画面上部中央（`NoticePanel` 下方または専用コンパクトバー、既存 `1280×720` レイアウト非干渉位置）に所有車両の方向矢印（例: `↖ / ↑ / ↗ / → ...` または回転矢印＋相対方位）と距離（例: `所有車両: 42 m ↗`）をリアルタイム表示。
  - 乗車中は非表示とする。
  - HUD 自体は `WorldLocatorService` のみを参照し、`VehicleController` の内部ノードへ直接触れない。

### 5.3 【Phase 9-D 実装済】確定仕様
- `WorldLocatorService`（`Game/scripts/facilities/world_locator_service.gd`）: 上記 `PoiCategory` を実装。`register_node_poi()`（`weakref` 保持、破棄・ツリー外は「見つからない」扱い）/ `register_static_poi()` / `register_facility()`（施設種別→カテゴリ）/ `unregister_poi()`、`get_all_pois()` / `get_pois_by_category()` / `get_poi()` / `get_primary_owned_vehicle_id()`（将来の複数台所有では選択車両 ID を渡す）/ `get_bearing_and_distance_to()`（`relative_angle_rad` は右 = 正、8 方位 `LOC_DIR_*` キー付き）。
- HUD（`FacilityHud` の `VehicleLocatorPanel`、画面上部中央・乗車プロンプトの下、内容幅に合わせて左右均等に伸長）: 円枠付き回転矢印（相対方位。画面上 = カメラ前方、右回り = 正）＋「所有車両 42 m　右前方」（8 方位の文字表示を 2026-12-10 実機フィードバック修正で追加）。真下/真上を見ている時はカメラ上方向の水平成分を前方として使い、方向が失われないようにした。視点は **実際のアクティブカメラ（1 人称 / 3 人称）の水平前方** を使うため、カメラ回転に追従する。運転中・ポーズ中・モーダル UI 中・所有車両未登録時は非表示。

---

## Phase 9-E 実装メモ（2026-12-10）
- 負傷段階による徒歩の制限（中等傷: 走行・ジャンプ低下、重傷: 走行・ジャンプ不可、行動不能: 移動不可）と、重傷時の乗車拒否は `PlayerHealthSystem` が `PlayerController` / `WorldManager` に適用する。
- 徒歩のプレイヤーが止まっている車へ当たっても事故にしない（車両側の接近速度で判定。[DAMAGE_SYSTEM.md](DAMAGE_SYSTEM.md) §4）。

---

## 6. 操作案内・通知・F5 パネル（Phase 9-E 実機フィードバック補修、2026-12-10）

### 6.1 通知の原則【確定】
- **条件不足は、プレイヤーが明示的に操作を要求したときだけ通知する。** 状態が変わっただけ（停車した、給油所の外にいる等）では不足条件を出さない。
- 例外として自動で知らせるもの（従来どおり）: 燃料切れ・エンジン停止、事故・負傷・パンク・灯火故障・走行不能、行動不能。
- 適用:
  - 降車: 停車しただけでは「P / PB が必要」等を出さない。降車できる状態（停車・P または PB）では控えめな操作案内だけを出す。降車操作（G / Pad B）をしたときに、できない理由を通知する。走行中の拒否・安全な降車位置の探索・自動 PB は変更なし。
  - 給油: 給油所の外で F / Pad A を押しても通知もメニューも出さない。給油レーン内では操作案内を表示し、F / Pad A を押して条件不足なら理由（停車 / P / エンジン停止）を通知する。満タン・残高不足・給油中キャンセルは従来どおりメニュー内で案内する。徒歩中の F / Pad A は施設インタラクションのまま。

### 6.2 入力デバイス別の操作案内【確定】
- 判定 `InputDeviceTracker`（`scripts/ui/input_prompt/`）: 最後に有効な操作をしたデバイスへ切り替える。
  - キー押下・マウスボタン → キーボード／マウス。マウス移動は 0.3 秒以内の累積 60 px 以上のときだけ（微小な揺れでは切り替えない）。
  - パッドのボタン → ゲームパッド。スティックは |値| 0.5 以上、トリガーは 0.35 以上（ドリフト・微小入力では切り替えない）。判定の考え方は既存の `VehicleInputHandler` の入力デバイス判定を踏襲し、閾値だけ案内用に高くした。
  - パッドが 1 台もなくなったらキーボード／マウスへ戻す。
  - 設定「操作案内」: 自動 / キーボード固定 / ゲームパッド固定（`settings.cfg` の `general/input_prompt_mode`、既定 auto）。
- 表示 `InputPromptDb` / `InputGlyph` / `InputPromptRow`: キー・ボタンは InputMap（`project.godot`）から引き、UI 側にキー名を書かない。
  - キーボード: キー形（例: `W`・`Space`・`Esc`）、見回しはマウス形。
  - パッド: A 緑・B 赤・X 青・Y 黄の円形（文字入り）、LB / RB は肩ボタン形、LT / RT は引き金形、LS / RS / L3 / R3 はスティック形、十字キーは押す方向の腕を白く塗った十字、View / Menu は小判形。色だけでなく文字・形で区別できる。外部画像は使わない。
  - 通知文の中のキー（例: 「フットブレーキ (%s)」）も現在デバイスの表記に置き換える（`InputPromptDb.tr_input`）。
- 適用箇所: 運転・徒歩の操作一覧（左下、デバイスごとに片方だけ）、乗降案内、給油案内・給油メニューのボタン、施設インタラクション・施設情報パネル、ポーズの再開案内、タイトルの決定 / 戻る、F5 パネルの閉じる案内。
- パッドに割り当てのない操作（道路復帰 R、視点正面 V）はパッドの一覧から行ごと省く。

### 6.3 F5 デバッグパネル（開発用）
- 原因: パネルを開いてもモーダル UI として扱っていなかったため、マウスがキャプチャされたままクリックできず、見回し・運転・徒歩入力も動き続けていた（パッドはフォーカス移動で操作できていた）。
- 開いている間は `InputModeManager` のモーダル UI（給油メニュー・施設パネルと同じ）: マウスカーソル表示、マウス / 右スティックの見回し停止、運転・徒歩入力の遮断、ゲーム操作（F・G・C・R・F3 など）を受けない。ボタンはマウス・キーボード・パッドで操作できる。
- 閉じる: F5 / Esc / Pad B / 閉じるボタン（Esc でポーズは開かない）。閉じると元のモードとマウスキャプチャへ戻り、押しっぱなしのアクセル・PB・乗降・調べるは一度離すまで無視する。
- ポーズ中・設定 / 給油 / 施設パネル表示中は開かない。パネル表示中もゲーム世界の時間・交通は止めない（従来どおり）。
