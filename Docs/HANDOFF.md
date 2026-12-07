# Phase 9-A 完了記録・Phase 9-B 引き継ぎ

2026-12-07。v0.0.8 正式安定版（`develop` / `main` = `cc94d7629d978e989c33dd9384fc85f279d53891`）を基点として設計ブランチ `feature/phase9-a-design` を作成し、v0.0.9（Player, Damage & Mobility Update）の現状調査および詳細設計（Phase 9-A）を完了した。

## Phase 9-A 成果物（設計ドキュメント正本）

- [PLAYER_SYSTEM.md](PLAYER_SYSTEM.md): プレイヤー（`CharacterBody3D` / `PlayerSpecs` / `PlayerVisuals`）、一人称/三人称カメラ統合、乗降システム（`BoardingService` / `-X` 運転席側優先安全探索）、`InputMap` 競合解消・`PlayMode` 状態遷移、共通インタラクション基盤、車両位置案内（`WorldLocatorService`）
- [DAMAGE_SYSTEM.md](DAMAGE_SYSTEM.md): 共通事故イベント（`AccidentDetector` / `contact_monitor = true` / 誤検知・重複防止）、人体損傷（`PlayerHealthSystem` / `GameClock` 連動自然回復 / 重傷安全停止猶予）、車両 8 部位損傷（`VehicleDamageState` / `.tres` 非汚染 / パンク・灯火故障外観）
- [RECOVERY_SYSTEM.md](RECOVERY_SYSTEM.md): 仮設病院・休息・HP0 8 ステップ緊急搬送、仮設整備工場・レッカー、負残高許可の救済決済分離、`pending_tx` 原子実行による二重適用防止、進行不能対策
- [VEHICLE_SYSTEM.md §5](VEHICLE_SYSTEM.md): 車両損傷接続方針・高速域ステアリング改善（`compute_speed_sensitive_max_steer_rad` のスリップ角未考慮＋ステアレート飽和の分析と 40/60/80/100 km/h 比較計画）
- [TECHNICAL_DESIGN.md §6](TECHNICAL_DESIGN.md): v0.0.9 全体アーキテクチャ・責務分離・セーブスキーマ `schema_version = 2`・v1→v2 自動移行・HUD/多言語拡張
- [GAME_DESIGN.md §3](GAME_DESIGN.md): 確定要件・対象外・ユーザー判断待ち未決事項
- [DEVELOPMENT_ROADMAP.md](DEVELOPMENT_ROADMAP.md): Phase 9-A〜9-M ロードマップ、依存関係調整提案、受け入れ条件、テスト計画

## ユーザー承認が必要な未決事項（Phase 9-B 開始前確認推奨）

1. **徒歩中 HP0 時の遠方無傷車両の搬送**: 常に整備工場へ搬送（確定要件基準） vs 損傷/近接時のみ搬送。
2. **重傷（HP 1..29）の簡易休息での回復可否**: 簡易休息で中傷上限（HP 50）まで回復可とするか、病院治療必須とするか。
3. **休息・治療時間スキップ中の車両エンジン扱い**: 時間スキップ時に所有車両のエンジンを自動停止とするか。
4. **仕事システム未実装間の進行不能対策**: 救済債務（緊急最低給油 `5 L` `¥1,000`）のみで運用するか、暫定的な簡易配送報酬スタブを併設するか。
5. **乗車中のマウス視点方針**: 従来どおり固定（`MOUSE_MODE_VISIBLE`）を維持し、徒歩中のみ `MOUSE_MODE_CAPTURED` とするか。

## 次フェーズ（Phase 9-B）開始手順

- **前提**: 本設計報告に対するユーザー承認取得後、新セッションで `feature/phase9-a-design`（またはユーザー指定の `feature/phase9-b-player`）を起点に開始する。
- **対象**: `PlayerSpecs` / `PlayerController` (`CharacterBody3D`) / `PlayerVisuals` / 一人称・三人称カメラ切替 / `InputModeManager` 基盤、および Phase 9-B ヘッドレス単体テスト。
- **省トークン運用**: 全過去会話ではなく本ファイルと [PLAYER_SYSTEM.md](PLAYER_SYSTEM.md) の該当節のみを参照して実装すること。旧 Antigravity 作業ツリー（`driving-game`、`feature/physics-integration` @ `c56bce2` / 保全コミット `3ced8d4`）には引き続き手を触れないこと。
