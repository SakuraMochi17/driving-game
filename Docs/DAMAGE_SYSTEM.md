# DAMAGE_SYSTEM.md — 共通事故イベント・人体損傷・車両損傷詳細設計（v0.0.9 / Phase 9-E）

> **位置づけ**: 本書は v0.0.9 で導入する「共通事故イベントシステム」「人体損傷・健康管理」「車両損傷・走行性能低下・簡易外観変化」の詳細設計書です。
>
> **免責方針（確定）**: 本書の衝突・損傷モデルはゲーム内体験と進行ルールを表現するためのゲームロジックであり、現実の人体負傷予測や実車安全性評価を目的とするものではありません。

---

## 1. 共通事故イベントシステム設計（Phase 9-E）

### 1.1 既存 `RigidBody3D` 車両の衝突検知調査結果
- 現行の `Game/scenes/vehicles/compact_car.tscn`（`VehicleController extends RigidBody3D`）および `compact_car_legacy_v007.tscn`（`LegacyVehicleControllerV007 extends VehicleBody3D`）は、**いずれも `contact_monitor = false`・`max_contacts_reported = 0`（Godot 既定値）であり、衝突イベントを一切取得していない**。
- 車輪（`RaycastWheelSuspension`）は `RayCast3D` / `intersect_ray()` により路面接地を処理しており、車体本体コライダー `BodyCollision`（`BoxShape3D`、最低地上高 `0.145 m` + 余白 `0.04 m` = 底面 `0.185 m`）が壁・建物・ガードレール・障害物・地面（底突き/横転時）へ衝突した際のみ `PhysicsServer3D` の剛体衝突が発生する。
- Godot 4 の `RigidBody3D._integrate_forces(state: PhysicsDirectBodyState3D)` 内では、`contact_monitor = true` かつ `max_contacts_reported >= 8` を設定することで以下の実接触情報を取得できる：
  - `state.get_contact_count()`
  - `state.get_contact_local_position(i)` / `get_contact_collider_position(i)`
  - `state.get_contact_local_normal(i)`（ワールド衝突法線）
  - `state.get_contact_impulse(i)`（直前物理ソルバで発生した衝突力積ベクトル [N·s]）
  - `state.get_contact_collider_object(i)` / `get_contact_collider_velocity_at_position(i)`

### 1.2 【実装提案】`AccidentEvent` と `AccidentDetector` の構成

#### 共通データ構造 `AccidentEvent`（`RefCounted`）
人体損傷（`PlayerHealthSystem`）と車両損傷（`VehicleDamageController`）の双方へ同じイベントインスタンス（または確定辞書）を配信する：

| フィールド | 型 | 内容 |
| :--- | :--- | :--- |
| `event_id` | `String` | 一意イベント ID（例: `"acc_%d_%d"`、取引・重複防止・テスト検証用） |
| `source_type` | `String` | `"vehicle_collision"` / `"vehicle_rollover"` / `"pedestrian_hit"` / `"player_fall"` |
| `involved_vehicle_ids` | `Array[String]` | 関与した車両の `owned_vehicle_id` 一覧（HP0 時の整備工場 vs HOME 搬送判定に使用） |
| `caused_by_vehicle_id` | `String` | 事故の主原因となった車両 ID（空文字列なら車両非関与：落下・徒歩単独事故等） |
| `pre_velocity` | `Vector3` | 衝突直前の車両/プレイヤー速度 [m/s] |
| `post_velocity` | `Vector3` | 衝突直後の速度 [m/s] |
| `delta_v_mps` | `float` | 速度変化量 $\|\mathbf{v}_{\text{post}} - \mathbf{v}_{\text{pre}}\|$ [m/s] |
| `closing_speed_mps` | `float` | 法線方向の相対接近速度 [m/s] |
| `impulse_ns` | `float` | 有効衝突力積の大きさ [N·s] |
| `impact_direction_local` | `Vector3` | 車両ローカル基準の衝突方向（前 `+Z` / 後 `-Z` / 左 `+X` / 右 `-X` / 上 `+Y` / 下 `-Y`） |
| `contact_point_world` | `Vector3` | ワールド接触代表位置 |
| `contact_point_local` | `Vector3` | 車両ローカル接触位置（タイヤ・灯火部位の判定用） |
| `collider_name` | `String` | 衝突対象ノード名 / カテゴリ（`"Building"`, `"Guardrail"`, `"Ground"`, `"Vehicle"`, `"Prop"`） |
| `vehicle_up_alignment` | `float` | 衝突時の車体上向き内積（`-1.0 .. +1.0`） |
| `is_player_mounted` | `bool` | プレイヤーが当該車両に乗車中だったか |
| `severity` | `float` | 正規化深刻度（`0.0 .. 1.0+`、損傷計算の共通指標） |

#### 誤検知防止・重複ダメージ防止の 5 重フィルタ（【実装提案】）
1. **静止・テレポート・初期化マスク**:
   - `_physics.is_teleport_pending()` 中、道路復帰リセット直後（`0.25 s`）、セーブロード直後（`0.25 s`）、車両スポーン直後（`0.50 s`）は衝突判定を無効化。
2. **通常サスペンション接地・縁石/段差の除外**:
   - 上向き法線（`contact_normal.y > 0.72`）かつ下向き速度成分が小さい（`closing_speed_y < 3.2 m/s`）場合は「通常の路面擦り・底突き・スロープ進入」として事故から除外する。
   - 駐車場車止め（`WheelStop`, 高さ `0.16 m`）への微速接触（`< 2.5 m/s`）は最小閾値未満で無視する。
3. **有効衝突エネルギー閾値（デッドゾーン）**:
   - 車両事故の最小発火閾値: **有効法線接近速度 `>= 2.8 m/s`（約 `10.1 km/h`）かつ 換算力積 `>= 1,800 N·s`**（または車体 $\Delta v \ge 2.2\text{ m/s}$）。
   - これにより、駐車時の軽い壁当て、低速縁石乗り上げ、静止保持中の外乱（E2/E3 テストの通常操作）が誤って事故になるのを防ぐ。
4. **接触継続による毎フレーム重複の防止と二次衝突の検知**:
   - `AccidentDetector` は直近衝突履歴を **`collider_instance_id` × 部位象限（Front/Rear/Left/Right/Top）** でキャッシュし、同一ペアかつ同一方向に対して **クールダウン `0.40 s`** を設ける。
   - **例外（二次衝突の即検知）**: クールダウン中であっても、(a) **別の衝突相手** に当たった場合、または (b) 接触方向が大きく変化（内積 `< 0.3`）した場合、または (c) 一旦接触が離れて再接近し **新たな強い接近速度（`>= 4.0 m/s`）** が発生した場合は独立した二次衝突として新規 `event_id` を発行する。
- **【Phase 9-B → Phase 9-E 引継ぎ事項】**:
  - Phase 9-B の `PlayerController` は、将来の事故・損傷判定用に「プレイヤー速度」「接地状態」「着地直前の垂直速度」「接触対象・接触方向」「車両との相対速度」「現在の操作モード」を取得できる公開インターフェースを備える。
  - **注意**: 車両用の事故閾値（`1,800 N·s` / `2.8 m/s`）を徒歩プレイヤーとの衝突判定にそのまま流用しないこと。歩行者衝突・軽量物接触・連続押し付けの誤検知や負荷対策は Phase 9-E で専用設計する。

---

## 2. 人体損傷・健康管理システム設計（Phase 9-E）

### 2.1 【確定要件】
- HP（0〜100）と負傷段階を管理する。
- 徒歩中の車両衝突・高所からの落下で負傷する。
- 乗車中の衝突・横転でも負傷する（シートベルトは常時着用扱い）。
- 軽傷は自然回復し、中傷・重傷は休息や病院で回復する。
- 重傷時は運転できない。
- HP 0 で行動不能となり、病院へ自動搬送・緊急治療後に HP 100 まで回復する。
- 部位別の詳細医療シミュレーションは **【今回対象外】** とする。

### 2.2 【暫定パラメータ】負傷段階と機能制限

| HP 範囲 | 状態 (`InjuryStage`) | 徒歩移動への影響 | 運転への影響 | 回復手段 |
| :--- | :--- | :--- | :--- | :--- |
| `100` | `HEALTHY`（健康） | 制限なし（歩行 `4.5` / 走行 `12.0 km/h` / ジャンプ `0.40 m`） | 制限なし | — |
| `70〜99` | `LIGHT`（軽傷） | 制限なし（将来微調整可） | 制限なし | 自然回復・休息・病院 |
| `30〜69` | `MODERATE`（中傷） | 走行速度低下（`12.0 -> 8.5 km/h`）、ジャンプ低下（`0.40 -> 0.24 m`） | 運転可（HUD 警告のみ） | 休息・病院（自然回復は上限 `69` 止まり、または停止） |
| `1〜29` | `SEVERE`（重傷） | 走行不可（歩行 `3.6 km/h` のみ）、ジャンプ不可 | **新規乗車・発進・再発進を禁止**。走行中に重傷化した場合は **安全停止猶予モード** | 病院（全快）・簡易休息（**上限 HP 50 まで**） |
| `0` | `INCAPACITATED`（行動不能） | 操作不能（自動搬送フローへ移行） | 操作不能 | 緊急搬送・治療のみ（HP 100 へ全快） |

### 2.3 【実装提案】走行中の重傷化における「安全停止猶予モード」
確定要件「重傷時は運転できない」と「走行中に突然すべての操作を無効化して二次事故を発生させない」の両立設計：
1. 乗車走行中にダメージを受けて `SEVERE`（`HP 1..29`）へ遷移した場合：
   - **操舵（`steer`）・フットブレーキ（`foot_brake`）・パーキングブレーキ（`drive_handbrake`）・シフトの `P/N` 側操作・ハザード（`H`）は引き続き有効**。
   - **アクセルは安全停止用に上限制限**（速度 `> 10 km/h` では強制 `0.0`、`<= 10 km/h` 路肩寄せ用に最大 `0.20` のみ許可、あるいは自動減速・惰行可。`P` へ入れた後の再発進・`P` 解除・エンジン再始動は完全ロック）。
   - HUD に緊急警告バナー（`HUD_SEVERE_STOP_VEHICLE`:「重傷！安全な場所に停車してください」）を表示。
   - 車両が停止（`is_stationary()`）し `P` または PB が作動した時点で、以降は通常の重傷運転制限（発進・再乗車不可）へ移行する。

### 2.4 ダメージ計算モデル（【暫定パラメータ】）

#### A. 乗車中衝突・横転（シートベルト着用補正込み）
- 衝突有効速度 $v_{\text{eff}} = \max(\Delta v,\ 0.7 \cdot v_{\text{close}})$ [m/s]（1 m/s = 3.6 km/h）。
- 閾値 $v_{\text{safe,seat}} = 4.2\text{ m/s}$（約 `15.1 km/h`）：シートベルト着用扱いのため低速接触では無傷。
- 乗車時基本ダメージ式：
  $$\text{damage}_{\text{mount}} = \operatorname{roundi}\!\left(\operatorname{clamp}\!\left((v_{\text{eff}} - 4.2)^{1.45} \times 1.9,\ 0,\ 85\right)\right)$$
  - 参考値: `25 km/h`（`6.9 m/s`）$\rightarrow$ 約 `8 HP`（軽傷）、`50 km/h`（`13.9 m/s`）$\rightarrow$ 約 `51 HP`（中〜重傷）、`80 km/h`（`22.2 m/s`）$\rightarrow$ `85 HP`（一撃即死は極力避けつつ瀕死、二次衝突や高速度で `HP 0`）。
- 横転イベント発生時: 一律 `12 HP` + 発生時車速に応じた追加分（最大 `35 HP`）。

#### B. 徒歩中の車両接触
- 車両と徒歩プレイヤーの相対接近速度 $v_{\text{rel}} \ge 2.5\text{ m/s}$（`9.0 km/h`）で発火：
  $$\text{damage}_{\text{ped}} = \operatorname{roundi}\!\left(\operatorname{clamp}\!\left((v_{\text{rel}} - 2.5)^{1.35} \times 4.2,\ 2,\ 100\right)\right)$$
  - クールダウン `0.8 s` ＋プレイヤーを衝突法線方向へ軽くノックバック。

#### C. 高所からの落下（徒歩中）
- 接地判定 `false -> true` 時の直前垂直下向き速度 $v_{\text{fall}} = -\text{prev\_velocity.y}$ [m/s] で判定。
- 閾値 $v_{\text{fall,safe}} = 5.0\text{ m/s}$（落下高さ約 `1.28 m` 相当；`0.40 m` ジャンプ着地は約 `2.80 m/s` なので完全に無傷）：
  $$\text{damage}_{\text{fall}} = \operatorname{roundi}\!\left(\operatorname{clamp}\!\left((v_{\text{fall}} - 5.0)^{1.5} \times 3.5,\ 1,\ 100\right)\right)$$
  - 参考値: `4.5 m` 高台（`GentleSlopeCourse` 頂上 `y=4.5 m`）からの落下着地時 $v_{\text{fall}} \approx 9.39\text{ m/s}$ $\rightarrow$ 約 `32 HP`（中傷）。

### 2.5 ゲーム内時間連動の回復と整合性（【実装提案】）
- `PlayerHealthSystem` は **`GameClock.get_total_elapsed_game_seconds()` を基準に時間差分を計算**する（フレーム `delta` への直接乗算や `Engine.time_scale` 依存を禁止）。
- **自然回復（`LIGHT` `70..99` のみ対象）**:
  - 回復速度（暫定）: **`+1 HP / 900 ゲーム秒（15 ゲーム分）`**（4 倍速時は現実約 `3.75 分` で `1 HP`、休まず走り続けても自然に少しずつ癒える）。
  - 端数累積 `regen_accumulator_game_sec` を保持し、セーブデータへも保存する。
  - ポーズ中は `GameClock` が停止するため回復量 `0`。`GameClock` 倍率（`F12`）変更時も「ゲーム内 15 分 = 1 HP」の比率が完全に維持される。
  - **時間スキップとの整合**: `GameClock.time_skipped(skipped_game_sec, reason)` を購読し、`reason` が `"rest"` / `"hospital"` / `"repair"` 等の明示イベント時は専用の回復ロジック（休息回復など）を使用し、二重加算を防ぐため `last_synced_game_sec` を更新する。
- **休息による回復（【確定仕様】）**:
  - 中傷・重傷は休息または病院で回復できる。
  - 簡易休息による回復上限は **HP 50** とする（既に HP 50 以上の場合は現在 HP を維持し減少させない）。HP 50 を超えて回復・全快するには病院治療または軽傷時の自然回復を利用する。
  - 通常の休息・治療による時間スキップは **所有車両のエンジン停止を条件** とし、エンジン稼働中の長時間スキップによる燃料不整合を防ぐ。

### 2.6 【Phase 9-B からの将来接続用観測契約】
§1.2 に追加する歩行者・落下イベントに備え、`PlayerController` は Phase 9-B 時点で以下の状態取得メソッド/シグナルを提供する（Phase 9-B ではダメージ未適用）：
- `get_velocity() -> Vector3` / `is_grounded() -> bool` / `get_last_pre_landing_vertical_speed_mps() -> float`
- `get_last_slide_contacts() -> Array[Dictionary]`（接触ノード・法線・相対速度）
- `landed_with_impact(pre_landing_vy_mps: float)` シグナル

---

## 3. 車両損傷システム設計（Phase 9-E）

### 3.1 【確定要件】
- 8 分類の損傷対象（車体・エンジン・駆動系・ステアリング・サスペンション・タイヤ 4 輪個別・ブレーキ・灯火類個別）を健全度 `0〜100%`（float/int、`100.0 = 健全`）で管理する。
- 健全度 `100%` では（Phase 9-G の高速操舵改善箇所を除き）**v0.0.8 と同等の車両物理性能を維持**する。
- 車種固有の基準パラメータ（`.tres`）と、個体ごとの損傷状態を完全分離し、**Resource 共有による別車両への損傷伝播を禁止**する。
- 損傷係数の重複適用を防止し、修理後に基準性能へ復帰できる。
- `P`・`PB`・フットブレーキの独立性を維持し、極端な損傷値（`0%`）でも `NaN` / `Inf` / 物理発散を起こさない。
- 外観変化: パンクしたタイヤの外観、故障した灯火類の消灯、HUD・診断画面での表示（車体メッシュ変形・ソフトボディ・燃料漏れ・火災は **【今回対象外】**）。
- 事故損傷と経年劣化/消耗品整備は区別し、オイル交換等の日常整備は導入しない。

### 3.2 【実装提案】`VehicleDamageState` と `VehicleDamageModifiers`

#### 個体状態の分離設計
- `VehicleDamageState`（`RefCounted`、所有車両 1 台につき 1 インスタンス、セーブ復元対象）：
  - `body_health: float = 100.0`
  - `engine_health: float = 100.0`
  - `drivetrain_health: float = 100.0`
  - `steering_health: float = 100.0`
  - `suspension_health: float = 100.0`（および 4 輪個別のサスペンション基準オフセット `suspension_corners: [100, 100, 100, 100]` を将来/診断対応で保持するか単一 `suspension_health` とするか → 実装簡素化と診断明細の両立のため **`suspension_health` 1 本 + `tire_health: Array[float] = [100, 100, 100, 100]` + `tire_punctured: Array[bool] = [false, false, false, false]`** を推奨）
  - `brakes_health: float = 100.0`
  - `lights_health: Dictionary`（キー: `"headlight_l"`, `"headlight_r"`, `"tail_l"`, `"tail_r"`, `"brake_l"`, `"brake_r"`, `"high_mount"`, `"blinker_fl"`, `"blinker_fr"`, `"blinker_rl"`, `"blinker_rr"`, `"reverse"`、各 `100.0`）
  - `steering_pull_bias: float = 0.0`（`-1.0 .. +1.0`、左右衝突により直進性がずれるアライメント狂い用。修理で `0.0` リセット）

#### 物理モジュールへの単一経路適用（重複適用防止）
`VehicleDamageState.compute_modifiers() -> VehicleDamageModifiers` が各物理係数（健全度 `100%` のときは厳密に `1.0` または `0.0`）を 1 回だけ算出し、`IntegratedVehiclePhysics` へ渡す：

| 損傷部位 | 健全度 `h` (`0..100`) による性能変化（【暫定パラメータ】） | 100% 時 | 0%（極端値）安全ガード |
| :--- | :--- | :--- | :--- |
| **車体 (`body`)** | 空力抵抗 `aero_drag_scale = 1.0 + 0.35 * (1.0 - h/100)`。重大閾値（`< 20%`）でフレーム損傷警告。 | `1.0` | `aero_drag` は上限クランプ済み（既存の `max_passive_n` で受動性維持） |
| **エンジン (`engine`)** | WOT トルク倍率 `engine_torque_scale = clampf(0.25 + 0.75 * (h/100), 0.25, 1.0)`。`h < 15%` で **始動不能 / 自動ストール**（`is_engine_operable() == false`）。燃費悪化（摩擦損失最大 `+30%`）。 | `1.0` | `engine_torque_scale >= 0.25`（または停止）、`inertia` は不変で除算ゼロ安全 |
| **駆動系 (`drivetrain`)** | 伝達効率倍率 `drivetrain_efficiency_scale = clampf(0.30 + 0.70 * (h/100), 0.30, 1.0)`。`h < 15%` で **動力伝達不能**（`axle = 0`、空ぶかしのみ）。`P` レンジ機械ロックは原則維持（最悪時は PB で保持可能）。 | `1.0` | `efficiency >= 0.01` クランプ維持 |
| **ステアリング (`steering`)** | 操舵応答速度倍率 `steer_rate_scale = clampf(0.35 + 0.65 * (h/100), 0.35, 1.0)`、最大舵角倍率 `max_steer_scale = clampf(0.55 + 0.45 * (h/100), 0.55, 1.0)`。アライメント狂い `steer_pull_rad = steering_pull_bias * (1.0 - h/100) * deg_to_rad(4.5)`（直進性の悪化）。 | `1.0` / `0.0` | `steer_rate >= 0.1`、`angle <= 89°` クランプ維持 |
| **サスペンション (`suspension`)** | ばね剛性倍率 `spring_scale = clampf(0.55 + 0.45 * (h/100), 0.55, 1.0)`（車高沈下）、ダンパー減衰倍率 `damper_scale = clampf(0.35 + 0.65 * (h/100), 0.35, 1.0)`（バウンド・安定性低下）。 | `1.0` | `spring_scale >= 0.55` により底突き過大発散を防止。パッシブダンパー上限ガード維持 |
| **タイヤ 4 輪 (`tires[i]`)** | 摩擦係数倍率 `mu_scale[i] = clampf(0.50 + 0.50 * (h_i/100), 0.50, 1.0)`（パンク時: `mu_scale = 0.32`、転がり抵抗 `rr_scale = 4.5`、車輪有効半径 `-0.045 m` 相当の車高傾き、操舵引っ張り）。 | `1.0` | `radius >= 0.1`、`mu > 0.25` により NaN/ゼロ除算なし |
| **ブレーキ (`brakes`)** | サービスブレーキ容量倍率 `brake_torque_scale = clampf(0.25 + 0.75 * (h/100), 0.25, 1.0)`。**PB・P ロック容量は独立維持**。 | `1.0` | `brake_torque_scale >= 0.25` で完全無反応を防止 |
| **灯火類 (`lights`)** | 各灯火 `health < 40%`（または閾値未満）で `broken = true` → `VehicleLightController` / `VehicleVisuals` 側で物理的消灯（`SpotLight3D` や emission を強制 `false`）。 | 全灯正常 | UI 操作フラグ自体は保持しても実灯火が消灯 |

- **走行不能判定（`VehicleDamageState.is_drivable()`）**:
  - 以下のいずれかに該当する場合、車両は **走行不能（レッカー搬送推奨/対象）** とみなす：
    - `engine_health < 15.0`（始動不能）
    - `drivetrain_health < 15.0`（動力伝達不能）
    - `body_health < 10.0`（大破）
    - パンクタイヤが 2 輪以上、または駆動輪のパンク＋著しい損傷（※1 輪パンクのみなら超低速で自走可とし、プレイヤーが自力で整備工場へ向かうかレッカーを呼ぶか選択可能にするのが自然）。
- **LegacyVehicleControllerV007 との互換性**:
  - `PlayableVehicle` に `get_damage_state() -> VehicleDamageState` 等のメソッドを追加し、通常起動の `VehicleController` へフル適用、テスト用の `--legacy-physics`（`LegacyVehicleControllerV007`）は最低限の状態保持＋エラーなし動作とする。

### 3.3 部位へのダメージ配分ロジック（`AccidentEvent` → 損傷）
1. **衝突方向 (`impact_direction_local`) と接触位置 (`contact_point_local`) に応じた配分**:
   - **前方衝突 (`local_z > +0.9 m`)**: `body`（1.0）、`engine`（0.85）、`headlight_l/r` & `blinker_fl/fr`（左右 X 位置で重み付け）、`suspension`（0.4）、前輪 `tires[0/1]`（側面寄りならパンク判定）。
   - **後方衝突 (`local_z < -0.9 m`)**: `body`（0.9）、`tail_l/r`・`brake_l/r`・`reverse`・`blinker_rl/rr`、後輪 `tires[2/3]`、`suspension`（0.3）。
   - **側面衝突 (`abs(local_x) > 0.55 m`)**: `body`（0.8）、該当側前後の `tires`（パンク高確率）・`steering`（前輪側ヒット時 + `steering_pull_bias` 付与）・`suspension`（0.6）・`brakes`（0.35）。
   - **底突き高衝撃 / 横転**: `body`（0.7）、`suspension`（0.8）、`high_mount` / 屋根、軽微な `drivetrain`（0.3）。
2. **パンク判定**:
   - 該当タイヤに一定以上の単発ダメージ（例: `>= 18%`）または `tire_health[i] < 45%` に到達した時点で `tire_punctured[i] = true` に遷移。
3. **簡易外観変化（Phase 9-E）**:
   - **パンクしたタイヤ**: `VehicleVisuals` にて該当輪の `TireMesh` 垂直スケール圧縮またはハブ高さ・見た目半径低下（`-0.04 m` 分車体が沈む＋視覚メッシュ少し扁平＋タイヤ側面色/ハブ警告リング）で明確に視認可能にする。
   - **故障した灯火類**: `VehicleVisuals.apply_light_state()` で `broken` フラグが立った灯火の `SpotLight3D.visible = false` および `StandardMaterial3D.emission_enabled = false` を強制し、レンズの色味も暗くして故障を視認可能にする。

---

## 4. Phase 9-E 実装結果の要点（2026-12-10）

§1〜§3 の提案に対し、実装で確定した値・挙動をまとめる（詳細はコードと `Game/tests/phase9e_damage_traffic_test.gd`）。交通 AI・歩行者・駐車車両は [TRAFFIC_SYSTEM.md](TRAFFIC_SYSTEM.md)。

- **事故判定の時間基準**: 抑止（スポーン 0.5 s・R/テレポート 0.25 s・R 操作 0.6 s・ロード 0.8 s）、ペアのクールダウン（車両 0.40 s・人 0.8 s）、人との衝突除外（0.8 s）はすべて **物理フレーム数（シミュレーション時間）** で数える。
  - 途中版は実時間（ミリ秒）も併用していたため、固定 FPS の早送りや処理落ちで抑止が長くなり、テレポート直後の衝突を取りこぼしていた（9-E テスト作成時に判明・修正）。
- **車両の事故閾値**（【暫定】§1.2 のとおり）: 接近速度 2.8 m/s 以上かつ（力積 1,800 N·s 以上 または Δv 2.2 m/s 以上）。同じ衝突の双方の報告は 1 件の `AccidentEvent` にまとめ、双方の車両へ損傷を配信する。
- **人と車両**: 車体箱とカプセルの近接判定。**車両側が人へ向かう速度**が 2.5 m/s 以上で負傷（はね飛ばし）、0.4 m/s 以上で押し出し（事故にしない）。
  - 途中版は相対速度で判定していたため、人が止まっている車へ歩いて（走って）当たっても「押された・はねられた」扱いになっていた（歩行者が車の前で振動、走って当たると事故になる誤検知）。9-E 仕上げで修正。
- **ダメージ式**（【暫定】`HumanHealth`）: 乗車中 `round((v_eff − 4.2)^1.45 × 1.9)`（上限 85）、歩行者 `round((v − 2.5)^1.35 × 4.2)`、落下 `round((v − 5.0)^1.5 × 3.5)`。段階は 70 / 30 / 1 / 0 を境に 軽傷 / 中等傷 / 重傷 / 行動不能。
- **R・ロード**: 事故判定だけを止め、HP・車両損傷・パンク・灯火故障は変えない（テストで確認）。
- **重傷・行動不能**: 走行中の重傷は SAFE_STOP（10 km/h 超でスロットル遮断、操舵・ブレーキ・PB は有効）、停車して P または PB で LOCKED（P から出せない・エンジン始動不可・乗車不可）。HP 0 は INCAPACITATED（スロットル・操舵 0、フルブレーキ、徒歩移動不可）。

### 5. 継続接触（事故にしない接触）の扱い

#### 5.1 現象（途中版）
- 交通 8 台 / 歩行者 12 人 / 駐車 6 台のプローブで、閾値未満として棄却した接触報告（`rejected_minor`）が開始約 20 秒後から毎秒約 15 件ずつ増え続けた。事故イベントは 2 件だけだった。

#### 5.2 調査方法
- 棄却した接触をペア単位で記録する集約表を `AccidentManager` に追加した（`get_minor_contact_summary()`）。記録する項目は次のとおり。
  - 相手の ID と種類（車両・駐車車両・固定物の名前）
  - 位置と法線、相対速度
  - 最大接近速度、最大力積、最大 Δv
  - 報告数、継続フレーム数
  - 分類（`ground` 路面 / `static_side` 固定物の側面 / `vehicle_vehicle` 車両同士）
- 調査用の開発プローブ `Game/tests/dev_probe_traffic.gd --contacts` で表示する。

#### 5.3 根本原因
途中版の AI 車体寸法（下端 0.185 m・中央レイ 1 本）で再現した結果:

| 接触 | 分類 | 位置 | 法線 | 相対速度 | 窓の力積 | 継続 |
| :--- | :--- | :--- | :--- | :---: | :---: | :--- |
| `ai_005` ～ `RampDown` | static_side | (-74.0, 0.23, 76.7) | (-1, 0, 0) | 0.00 m/s | 3,810 N·s | 開始後ずっと（60 秒で 2,264 フレーム） |
| `ai_004` ～ `ai_005` | vehicle_vehicle | (-77.7, 0.37, 77.3) | (-1, 0, 0) | 0.02 m/s | 354 N·s | 同上 |

- 発生頻度はペアごとに約 15 件/秒。どちらも静止した押し付けで、停止して接触が続く間、検出器が 3 フレームごとに新しい窓として報告していた。
- **段差（物理形状の問題）**: 坂道コース `RampDown` の下端が東行き車線上に段差として張り出していた（TRAFFIC_SYSTEM.md §8）。
  - AI 車がその側面に衝突して「中程度の事故」で停止し、後続車が接したまま停止した。
  - 通常の路面接触や駐車車両と車止めの接触ではなく、AI の判断の問題でもない。
- **報告方式**: 止まったままの接触でも 3 フレームごとに 1 件報告するため、接触が続く限り報告数が増え続ける。

#### 5.4 修正
1. **道路形状**: 坂道の下端を歩道・車道の手前で地面に下ろした（TRAFFIC_SYSTEM.md §8）。坂道試験の面は不変。
2. **静止継続接触の集約（早期除外）**: `AccidentDetector` は、事故の最低接近速度より十分低い窓（接近速度 1.0 m/s 未満かつ Δv 1.0 m/s 未満）が同じ相手と途切れずに続く場合、2 回目以降を窓ごとには報告しない。
   - 代わりに、1 秒ごとと接触終了時に要約（窓数・継続フレーム・最大接近速度・最大力積・位置）を `AccidentManager.note_resting_contact()` へ送る。
   - 事故になり得る窓（高い接近速度）は常にそのまま報告する。閾値の引き上げやログの非表示はしていない。
3. **履歴の上限**: ペアのクールダウン履歴は 10 秒後、集約表は 10 分後に削除する。集約表は最大 256 ペアとする。長時間の交通でも辞書が増え続けない。

#### 5.5 修正結果
- 途中版寸法での再現でも、`rejected_minor` は 60 秒で 1,132 件から 3 件に減った。接触はそれぞれ 1 件ずつ集約表に残り、継続フレームも記録される。
- 修正後の 8 / 12 / 6 交通では、90〜120 秒のプローブで `rejected_minor` 0 件。長時間の結果は TRAFFIC_SYSTEM.md §10。
- 回帰テスト（`p9e`）では次を確認している。
  - 停車した AI 車へ別の AI 車を押し付けたまま 5 秒置くと、報告は 4 件以下にとどまり、集約（`vehicle_vehicle`、継続 240 フレーム以上）に記録される。
  - 駐車車両は 4 秒間の静止で報告が増えない。

---

## 6. HUD の状態表示（Phase 9-E 実機フィードバック補修、2026-12-10）

### 6.1 人体 HP ゲージ
- 左上（日時・所持金パネルの下）に常時表示。徒歩中・運転中とも出し、HP 0（行動不能）でも消さない。
- 表示: `人体 HP` ＋ `HP / 100` ＋ 負傷段階名 ＋ ゲージ。段階の定義は §2.2 のまま（健康 100 / 軽傷 70〜99 / 中等傷 30〜69 / 重傷 1〜29 / 行動不能 0）。
- 段階色: 健康 緑・軽傷 黄緑・中等傷 橙・重傷 赤・行動不能 暗赤。色だけに頼らず段階名を必ず併記する。
- 正本は `PlayerHealthSystem`（HP）。HUD は 0.25 秒ごとに読み直すだけで値を保持しない。

### 6.2 車両総合状態ゲージ（運転中のみ）
- **独立した車両 HP は持たない。** 部位別損傷（`VehicleDamageState`）を唯一の正本とし、`VehicleConditionSummary.compute()` が毎回導出する。
- 算出方法（重み付き平均＋走行不能の上限）:

| 部位 | 重み | 値 |
| :--- | :---: | :--- |
| エンジン | 0.20 | `engine_health` |
| 駆動系 | 0.15 | `drivetrain_health` |
| ボディ | 0.15 | `body_health` |
| ブレーキ | 0.12 | `brakes_health` |
| タイヤ | 0.12 | 4 輪の平均（パンクした輪は 0 として数える） |
| ステアリング | 0.10 | `steering_health` |
| サスペンション | 0.10 | `suspension_health` |
| 灯火類 | 0.06 | 全灯火の健全度の平均 |

  - 走行不能（§3 の判定: エンジン・駆動系停止、ボディ大破、2 輪以上パンク）のときは上限 20%。
  - 段階: 良好 ≥85% / 軽い損傷 ≥60% / 損傷 ≥30% / 重度の損傷 <30% / 走行不能。
  - 理由: 走行に直結する部位（エンジン・駆動系・ブレーキ・タイヤ）を重く、見た目寄りの灯火を軽くした。平均だけでは 1 輪パンクや 1 部位の故障が埋もれるため、次の個別警告を必ず併記する。
- 個別警告（ゲージの下、重要度順）: 走行不能 / パンク（輪の位置）/ 主要部位（エンジン・駆動系・ブレーキ・ステアリング・サスペンション・ボディ）が 40% 未満の「〇〇 故障」/ 灯火故障の数。
  - 例: ほかの部位がすべて正常で 1 輪だけパンクした場合、タイヤ平均 75% → 総合 97%（= 100 − 0.12 × 25、良好）のままだが「(!) パンク: 左後」が出る（`p9eui` ではエンジン 50% の状態からのパンクで総合 87%・良好・警告表示を確認）。
- 徒歩中は HP だけを表示する（通常 HUD を占有しないため）。部位ごとの数値は F3 の詳細表示で確認する。
- 重みと閾値は【暫定パラメータ】（事故・負傷の式と同じく実機での調整対象）。
