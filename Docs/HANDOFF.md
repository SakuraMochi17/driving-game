# Phase 9-C 完了記録・Windows 実機補修・Phase 9-D 引き継ぎ

2026-12-07。`feature/phase9-c-vehicle-entry`（`d8d79f2`）での Windows 中間実機テスト（**31/31 OK・NG 0・未確認 0・昼夜 60 FPS・主観評価全項目 5/5**）で得られたフィードバックを受け、`fix/phase9-c-playtest-feedback` ブランチにて徒歩移動方向の修正、バージョン表記の一元化（`v0.0.9-dev`）、および方向別回帰テスト追加を実施した。

## Phase 9-C および補修の成果物

- **新規モジュール・テスト**:
  - `Game/scripts/systems/boarding_service.gd`（`BoardingService`: 乗降条件検証・RHD `-X` 優先 6 候補安全位置・原子的トランザクション・自動 PB、降車時 `PlayerController` 本体は `Basis.IDENTITY` 配置＋`CameraPivot` へ初期 `yaw` 適用）
  - `Game/scripts/systems/app_version.gd`（`AppVersion`: `project.godot` の `config/version` を正本とするバージョン一元管理）
  - `Game/tests/phase9c_vehicle_entry_test.gd`（統合物理 **71/71**・`--legacy-physics` **71/71 PASS**）
- **今回の主な補修ファイル（`fix/phase9-c-playtest-feedback`）**:
  - `Game/scripts/systems/boarding_service.gd` / `Game/scripts/player/player_controller.gd` / `Game/scripts/player/player_visuals.gd`: 降車時の二重回転を除去し、`_camera_pivot.global_transform.basis` の水平投影から `W/S/A/D` および左スティックの画面基準移動と `PlayerVisuals` ローカル向きを算出するよう統一。
  - `Game/project.godot` / `Game/assets/i18n/translations.csv` / `Game/scripts/ui/title_screen.gd` / `title_screen.tscn` / `Game/scripts/ui/driving_hud.gd` / `driving_hud.tscn` / `Game/scripts/systems/save_manager.gd`: 表示バージョンを **`v0.0.9-dev`**（正式版時は `config/version="0.0.9"` のみ変更）へ統一し、ポーズメニューに `PauseVersionLabel` を追加。**`user://` 保存先互換維持のため `config/name="driving-game (v0.0.7)"` は変更せず保持**。
  - `Game/tests/phase9b_player_test.gd`（**57/57 PASS**）・`Game/tests/phase9c_vehicle_entry_test.gd`（**71/71 PASS**）: 3P/1P × `0°/90°/180°/270°` 方向検証・ピッチ `±65°`＋親回転耐性・降車直後実 `W/S/D` 検証・`v0.0.9-dev` UI/`user://` 互換検証を追加。

## 検証結果（2026-12-07・最終コード編集後実行）

- `syntax`: **54/54 PASS** / `boot`: **4/4 PASS**
- `p9b`: **57/57 PASS（`FAIL=0`）**
- `p9c`: **統合物理 71/71 PASS（`FAIL=0`）・旧物理（`--legacy-physics`）71/71 PASS（`FAIL=0`）**
- `smoke`: **125/125 PASS（`failures=0`）** / `e1`: **統合 19/19・旧物理 17/17 PASS**
- （`b` 100 / `c` 76 / `d` 40 / `e2` 561 は `d8d79f2` 時点で全 938 件中無変更のまま PASS 済み）
- Windows 中間実機結果（`d8d79f2`）: **31/31 OK・NG 0・未確認 0・昼夜 60 FPS・主観 5/5**（補修分の徒歩方向・`v0.0.9-dev` UI 表示・セーブ維持のみ再確認待ち）。

## 引き継ぎ・既知の制限事項

1. Linux ヘッドレス終了時の `AudioStreamGeneratorPlayback` 1 件リーク警告（Dummy AudioDriver 既知挙動・増加なし）。
2. 徒歩状態での手動セーブは暫定 `v1` 仕様（ロード時は運転席着座へ安全復帰、Phase 9-K で `v2` 対応予定）。
3. 移動中車両と徒歩プレイヤーの動的接触テストは未実装（静止車両接触は検証済み・動的衝突は Phase 9-E で実装検証予定）。
4. ライセンス確認結果: ルート `LICENSE` は **All Rights Reserved (`Copyright (c) 2026 SakuraMochi17`)**（フォント等の外部素材は `OFL.txt` 等に従う）。

## 次フェーズ（Phase 9-D）開始手順

- **前提**: 本補修報告および Windows 再確認に対するユーザー承認取得後、次ブランチ（例: `feature/phase9-d-interaction-home`）を作成して開始する。
- **Phase 9-D の対象**: 汎用インタラクション基盤（`InteractableTarget` / `InteractionScanner`、`F / Pad A`）、`WorldLocatorService`（徒歩中所有車両方向・距離 HUD）、仮設 `HomeBase` 拠点登録。
- **厳守事項**: `main`/`develop` 変更禁止、旧保全作業ディレクトリ（`c56bce2` / `3ced8d4`）非変更。
