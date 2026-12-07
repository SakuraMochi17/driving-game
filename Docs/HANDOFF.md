# Phase 9-B 完了記録・Phase 9-C 引き継ぎ

2026-12-07。`feature/phase9-a-design`（`7ee1d3c`）を基点とした `feature/phase9-b-player` ブランチにて、最終承認仕様（HOME・簡易配送・乗車中見回し・休息上限 HP 50・エンジン停止時間スキップ・`9-A..9-N` ロードマップ）の設計資料反映と、Phase 9-B（徒歩プレイヤー基盤・人型モデル・カメラ・`InputModeManager`・検証環境・自動テスト）を完了した。

## Phase 9-B 成果物

- **設計資料反映コミット**: `a6a8231`（`PLAYER_SYSTEM.md` / `DAMAGE_SYSTEM.md` / `RECOVERY_SYSTEM.md` / `WORLD_DESIGN.md` / `VEHICLE_SYSTEM.md` / `TECHNICAL_DESIGN.md` / `GAME_DESIGN.md` / `DEVELOPMENT_ROADMAP.md`）
- **新規コード・リソース・シーン**:
  - `Game/scripts/systems/input_mode_manager.gd`（`InputModeManager`: `DRIVING / ON_FOOT / MODAL_UI / PAUSED / INCAPACITATED`・マウスキャプチャ制御・遷移ガード）
  - `Game/scripts/player/player_specs.gd` + `Game/resources/player/default_player_specs.tres`（`PlayerSpecs` Resource）
  - `Game/scripts/player/player_look_input.gd`（`PlayerLookInput`: マウス＋右スティック共通視点入力）
  - `Game/scripts/player/player_visuals.gd`（`PlayerVisuals`: プリミティブ簡易人型・Layer 1/2 分離・WAIT/WALK/RUN/JUMP/FALL モーション）
  - `Game/scripts/player/player_controller.gd` + `Game/scenes/player/player_character.tscn`（`PlayerController extends CharacterBody3D`・1人称/3人称 `SpringArm3D`・小段差アシスト・Phase 9-E 用観測 API）
  - `Game/scripts/world/player_walk_test_world.gd` + `Game/scenes/world/player_walk_test_world.tscn`（独立徒歩テストシーン、実セーブ/設定非干渉）
  - `Game/tests/phase9b_player_test.gd`（47/47 PASS）
- **既存更新**: `Game/project.godot`（`walk_*` アクション・物理レイヤー名）、`Game/scripts/world/world_manager.gd`（`InputModeManager` 基盤接続）、`Tools/run-headless-tests.sh`（`boot` に `walk-world`、`p9b` スイート追加）

## 検証結果（2026-12-07）

- `syntax` 51/51 PASS、`boot` 4/4 PASS、`p9b` **47/47 PASS**（歩行 `1.2500 m/s`、走行 `3.3330 m/s`、ジャンプ `0.4028 m`、車両非押出し `0.000000 m`）、`smoke` **125/125 PASS**、`e1` **19/19 (新) & 17/17 (旧) PASS**。
- Windows 実機描画・実マウス/ゲームパッド操作感は未確認（引き継ぎ）。

## 次フェーズ（Phase 9-C）開始手順

- **前提**: 本完了報告に対するユーザー承認取得後、新セッションで `feature/phase9-b-player` から次ブランチ（例: `feature/phase9-c-boarding`）を作成して開始する。
- **Phase 9-C の対象**:
  1. `BoardingService` と `PlayableVehicle` 乗降アンカー（運転席 `-X` 優先 → 助手席 `+X` → 後 `-Z` → 前 `+Z`、停止・P/PB・安全位置チェック、降車時 PB 自動 ON、再乗車時 PB 維持、車両状態・物理/燃料継続）。
  2. `WorldManager` / `InputModeManager` による `G / Pad B`（UI 戻る非競合・持ち越し防止）入力切替と `DrivingHud` の徒歩/乗車表示切替。
  3. 乗車中のマウス・右スティック自由見回し（`PlayerLookInput` 活用、`FollowCamera` / `DriverCameraRig` 統合、既存固定操作・UI 操作競合防止）。
- **省トークン運用**: [HANDOFF.md](HANDOFF.md)・[PLAYER_SYSTEM.md §2〜4](PLAYER_SYSTEM.md)・[DEVELOPMENT_ROADMAP.md](DEVELOPMENT_ROADMAP.md) を正本とし、旧 Antigravity 作業ツリー（`c56bce2` / `3ced8d4`）には触れないこと。
