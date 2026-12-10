# Phase 9-D 完了記録・Phase 9-E 引き継ぎ

2026-12-10。Phase 9-D（施設・HOME・位置案内）を **完了** とした。最終補修版 `f4c0193` の Windows 実機テストは **16 OK / 0 NG / 0 未確認**、施設 UI・道路接続テスト（`07dc107`）は **20 / 20 OK**。経緯と各テストの詳細は `Docs/PROTOTYPE_TEST.md` の Phase 9-D 各節を参照。**Phase 9-E は未開始**（新規セッションで開始する）。

## ブランチ・状態

- 完了ブランチ: `fix/phase9-d-playtest-feedback` @ `f4c0193`（＋本記録コミット）、origin へ push 済み。系譜: `fix/phase9-c-parking-brake-input` @ `75b2981` → `feature/phase9-d-facility-system` @ `afad5cc` → 本ブランチ。
- `main` / `develop` へは未統合。バージョン表記 `v0.0.9-dev`（`AppVersion`）、セーブ `SAVE_SCHEMA_VERSION = 1`、ライセンス All Rights Reserved（いずれも無変更）。
- Phase 9-E は本ブランチ先端から新ブランチ（例: `feature/phase9-e-damage`）を作成して開始する。

## 現在の実装状態（v0.0.9 系・9-D 時点）

| 領域 | 主なクラス / ファイル | 状態 |
| :--- | :--- | :--- |
| 車両物理 | `VehicleController`（統合物理・既定）/ `LegacyVehicleControllerV007`（`--legacy-physics`）、`PlayableVehicle`（両者の共通窓口） | v0.0.8 同等。損傷なし |
| 徒歩・カメラ | `PlayerController`（`CharacterBody3D`、1P/3P）、`PlayerLookInput`、`PlayerVisuals` | 9-B 完了。ダメージ未適用 |
| 乗降・入力 | `BoardingService`、`InputModeManager`（DRIVING / ON_FOOT / MODAL_UI / PAUSED）、`VehicleInputHandler` | 9-C 完了。自動 PB、入力持ち越し防止 |
| 施設 | `FacilityDefinition` / `FacilityCatalog`（`resources/facilities/main_test_world_facilities.tres`）/ `FacilityRegistry` / `FacilityWorldBuilder` | 7 施設（HOME・病院・宿泊・コンビニ・整備工場・配送センター・ガソリンスタンド）。情報パネルのみ（サービスは未実装表示） |
| HOME | `HomeService`（`get_player_spawn()` / `get_vehicle_park()` / `validate_park_transform()`） | 初期 HOME `home_test_01`。セーブ対象外 |
| 位置案内 | `WorldLocatorService`（POI 照会）、`FacilityHud`（プロンプト・所有車両案内・施設パネル） | 徒歩中のみ表示 |
| インタラクション | `InteractableTarget` / `InteractionScanner`、アクション `interact`（`F` / Pad `A`） | 徒歩中のみ |
| 道路 | `TestWorldBuilder`（道路区間＋32 m 空間グリッド、施設進入路 `add_access_road()`） | 進入路は `approach`・道路復帰対象外 |
| 道路復帰 `R` | `RoadRecoveryPlanner`（新旧共通） | 近隣道路（60 m）→ 最後の安全地点 → 初期スポーン |
| 給油 | `FuelStation`、`WorldManager.get_refuel_menu_gate()` | 運転中は給油レーン内で停車・P・エンジン停止時のみメニュー（満タン・残高不足はメニュー内で案内） |
| 経済・時間・保存 | `EconomySystem`（`balance_changed` / `transaction_recorded`）、`GameClock`、`SaveManager`（v1） | 負残高・`pending_tx` は未実装（9-F） |

## 既知の制約

1. 衝突・事故の検出は未実装。車両の剛体は `contact_monitor` 未使用、プレイヤーは `CharacterBody3D` のスライド接触のみ記録。
2. 移動中の車両と徒歩プレイヤーの動的接触テストは未実装。
3. 徒歩状態の手動セーブは暫定 v1 仕様（ロード時は運転席へ安全復帰）。HOME・徒歩位置・損傷の保存は 9-G（スキーマ v2）。
4. 施設のサービス（治療・休息・修理・配送・宿泊・購入）は未実装表示のみ（9-F）。
5. 実描画スクリーンショットは開発環境に表示サーバーが無く取得不可。UI はヘッドレスで Control の実矩形を検証している。
6. 道路復帰は半径 60 m 外では最後の安全地点へ戻るため、記録地点が遠いと移動距離が大きい（仕様どおり。大規模マップでは半径の再調整が必要）。
7. Linux ヘッドレス終了時の `AudioStreamGeneratorPlayback` 1 件リーク警告（既知・増加なし）。

## Phase 9-E（事故判定・人体／車両ダメージ・パンク・灯火損傷）との接続箇所

設計の正本は `Docs/DAMAGE_SYSTEM.md`（§1 事故イベント、§2 人体、§3 車両損傷）。

- **事故検出の入力**
  - 車両: `VehicleController` / `LegacyVehicleControllerV007` の剛体（`PlayableVehicle.body`）。`contact_monitor` / `max_contacts_reported` の有効化と接触シグナルの接続はここ。衝突レイヤー: ワールド 1・車両 2・プレイヤー 4（プレイヤーのマスク 3）。
  - 徒歩: `PlayerController` の観測契約（`DAMAGE_SYSTEM.md` §2.6）— `landed_with_impact(pre_landing_vy_mps)` シグナル、`get_last_pre_landing_vertical_speed_mps()`、`get_last_slide_contacts()`、`get_velocity()` / `is_grounded()`。`out_of_bounds_recovered` は落下リセット時に発火。
  - 誤検知除外: テレポート中（`_physics.is_teleport_pending()`）、`R` 直後（`vehicle_reset_completed` シグナル）、ロード直後、スポーン直後は判定しない（`DAMAGE_SYSTEM.md` §1 の猶予時間）。
- **車両損傷の適用先**: 統合物理は `IntegratedVehiclePhysics`・`RaycastWheelSuspension`・`TireForceModel`・`GasolineAtPowertrain` / `GasolineEngine`、旧物理は `LegacyVehicleControllerV007`。基準パラメータ（`VehicleSpecs` / `TireDynamicsSpecs` / `ChassisSuspensionSpecs` 等の `.tres`）を書き換えず、個体ごとの損傷状態から係数を掛ける（Resource 共有による伝播禁止）。両物理モデルで同じ損傷状態を扱えるよう `PlayableVehicle` を窓口にする。
- **灯火損傷**: `VehicleLightController` / `VehicleLightProfile`（`light_profile`）、表示は `VehicleVisuals`。
- **道路復帰と損傷**: `reset_vehicle()` は位置・P・PB だけを変更し、燃料・所持金・時刻・走行距離を変えない。**損傷も回復させない**（`RoadRecoveryPlanner` は位置のみ決定）。損傷状態を `reset_vehicle()` や `_compute_safe_recovery_transform()` で初期化しないこと。
- **人体ダメージと UI / 入力**: HUD は `DrivingHud`（シーン）＋コード生成の `FacilityHud`。HUD 部品をコード生成する場合は `set_anchors_and_offsets_preset()` を使い、テストで `get_global_rect()` を検証する。運転不能・重傷時の入力制御は `InputModeManager` と `WorldManager._sync_vehicle_input_block()` を経由する。
- **9-F への準備（参照のみ）**: 搬送先は `FacilityRegistry.get_by_type("hospital" / "repair_shop")`、`HomeService.get_vehicle_park()`、施設の `get_vehicle_park_transform()` と `HomeService.validate_park_transform()`。車両の安全な移動は `RoadRecoveryPlanner` / `TestWorldBuilder.find_recovery_candidates()` と既存の安全テレポートを使う。施設座標は直接書かない。

## テスト・運用メモ

- 関連スイート: `./Tools/run-headless-tests.sh syntax|boot|smoke|p9b|p9c|pb|p9d|e1`（全回帰は `all`、9-G で実施）。p9d / p9c / pb は新旧物理の両方を実行する。
- 入力を伴う検証は `Input.parse_input_event()` を使う（注入イベントであり実デバイス入力ではない点を記録する）。入力ガードの解除は押下イベント内で判定せず、解放イベント＋毎フレーム監視で行う（9-C PB 不具合の教訓）。
- メインワールドにコリジョンを追加する場合は既存テスト座標（`phase9d_facility_test.gd` の `EXISTING_TEST_POINTS`）と施設進入路を避ける。
- コミットメッセージは日本語。push・`main` / `develop` 統合・タグ・リリース・ブログ更新はユーザー承認が必要。旧保全作業ディレクトリ（`c56bce2` / `3ced8d4`）は変更しない。
