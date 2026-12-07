# Phase 9-C 完了記録・Phase 9-D 引き継ぎ

2026-12-07。`feature/phase9-b-player`（`0a783d3`）を基点とした `feature/phase9-c-vehicle-entry` ブランチにて、Phase 9-C（乗降システム・自動パーキングブレーキ・操作モード切替・乗車中自由見回し・統合ワールド連携・自動テスト）を完了した。

## Phase 9-C 成果物

- **新規モジュール・テスト**:
  - `Game/scripts/systems/boarding_service.gd`（`BoardingService`: 停止・姿勢・接地・`P`/`PB`・給油/ポーズ/モーダル検証、右ハンドル `-X` 優先の 6 候補安全降車位置探索・貫通/傾斜/カプセル空間チェック、原子的乗降トランザクション・自動 PB・`can_drive_validator` 拡張フック）
  - `Game/tests/phase9c_vehicle_entry_test.gd`（統合物理 63/63・`--legacy-physics` 63/63 PASS）
- **主要更新ファイル**:
  - `Game/project.godot`（`vehicle_enter_exit` [`G` / `Pad B`]・`camera_recenter` [`V` / `Middle Mouse`] 追加）
  - `Game/scripts/systems/input_mode_manager.gd`（`DRIVING` / `ON_FOOT` 両モードマウスキャプチャ、`trigger_boarding_guard` / `is_boarding_toggle_allowed` / `is_driving_look_allowed`）
  - `Game/scripts/vehicle/playable_vehicle.gd` / `vehicle_input_handler.gd` / `vehicle_controller.gd` / `legacy_vehicle_controller_v007.gd`（共通乗降アンカー・姿勢/角速度/PB 操作・乗車直後入力持ち越しガード、旧物理の P/フットブレーキ停車微振動抑制整合）
  - `Game/scripts/player/follow_camera.gd`（`PlayerLookInput` 統合による `DRIVER` 首振り `±105°` / `CHASE` 360° オービット・障害物回避・2 秒自動復帰・正面復帰、`ON_FOOT` 時カメラ非アクティブ化）
  - `Game/scripts/player/player_controller.gd`（徒歩中 `camera_recenter` 対応）
  - `Game/scripts/world/world_manager.gd`（独立 `PlayerCharacter` 常駐管理、`BoardingService`・`FollowCamera`・`InputModeManager`・`DrivingHud` 統合、`G/B` 乗降・`Pad B` 優先制御・徒歩中 `R`/`F` 制御・ロード時安全復帰）
  - `Game/scenes/ui/driving_hud.tscn` / `Game/scripts/ui/driving_hud.gd` / `Game/assets/i18n/translations.csv`（`BoardingPromptPanel`・乗車/徒歩ヘルプ切替・日英 208 キー整合）
  - `Tools/run-headless-tests.sh`（`p9c` スイート追加: 統合＋旧物理）

## 検証結果（2026-12-07・最終編集後実行）

- `syntax`: **53/53 PASS** / `boot`: **4/4 PASS**
- `p9c`: **統合物理 63/63 PASS・旧物理 (`--legacy-physics`) 63/63 PASS**
- `p9b`: **47/47 PASS** / `smoke`: **125/125 PASS** / `b`: **100/100** / `c`: **76/76** / `d`: **40/40**
- `e1`: **integrated 19/19・legacy 17/17 PASS** / `e2`: **integrated (114) / legacy / hold (391) failures=0**
- 既知事項: Linux ヘッドレス終了時の `AudioStreamGeneratorPlayback` 1 件リーク警告は従来どおり（非増加）。Windows 実機描画・マウスキャプチャ・ゲームパッド実操縦は未確認（引き継ぎ）。

## 次フェーズ（Phase 9-D）開始手順

- **前提**: 本完了報告に対するユーザー承認取得後、`feature/phase9-c-vehicle-entry` から次ブランチ（例: `feature/phase9-d-interaction-home`）を作成して開始する。
- **Phase 9-D の対象**:
  1. 汎用インタラクション基盤（`InteractableTarget` / `InteractionScanner`、`F / Pad A` 徒歩インタラクション）。
  2. `WorldLocatorService`（所有車両・HOME・各施設の共通 POI 管理）と徒歩中 HUD 所有車両方向・距離ガイド。
  3. 仮設 `HomeBase` 拠点登録（以降の休息・HP0 非車両事故搬送・セーブ基盤向け）。
- **厳守事項**: `main`/`develop` 変更禁止、旧保全作業ディレクトリ（`c56bce2` / `3ced8d4`）非変更。
