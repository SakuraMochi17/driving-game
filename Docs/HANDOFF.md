# Phase 9-C 緊急補修（PB 入力不具合）完了記録・Phase 9-D 引き継ぎ

2026-12-10。`fix/phase9-c-playtest-feedback`（`06dae3d`）の Windows 実機確認で、Space による PB 解除が一切できない重大不具合が報告された（徒歩方向・モデル向き・`v0.0.9-dev` 表示・既存セーブ/設定維持は正常）。`fix/phase9-c-parking-brake-input` ブランチで原因を特定・修正し、入力イベント経由の回帰テストを追加した。詳細は `Docs/PROTOTYPE_TEST.md` 冒頭の「Phase 9-C 緊急補修：PB 入力不具合」節。

## ブランチ

- 作業ブランチ: `fix/phase9-c-parking-brake-input`（起点 `fix/phase9-c-playtest-feedback` @ `06dae3d`）。**ローカルコミットのみ・未 push**。
- 作業ディレクトリ: 補修用 worktree（Phase 9-C 補修と同じ）。旧保全作業ディレクトリ（`c56bce2` / `3ced8d4`）は非変更。

## 原因と修正

- **根本原因**: `VehicleInputHandler.consume_handbrake_mount_guard()`（`d8d79f2` で追加）が、乗車時の「PB キーを一度離すまで無視」フラグの解除を PB 押下イベント処理の中だけで判定していた。押下中は `Input.is_action_pressed("drive_handbrake")` が必ず `true` のため解除されず、一度乗車するとそのワールド内では Space / Pad X による PB トグルが永久に無視された（`R` リセット・ポーズ・ロード後も継続、新旧物理共通）。
- **修正**: `Game/scripts/vehicle/vehicle_input_handler.gd` のみ。解除検出を `_input()` の解放イベントと `sample_input()` の毎フレーム非押下判定へ移し、`consume_handbrake_mount_guard()` は持ち越し入力とガード時間中のみ無視するよう変更。車両物理・PB 保持力・徒歩方向・`AppVersion`・セーブ保存先は無変更。
- **「ゲーム開始直後」NG**: 新規ワールドでは注入テストで再現せず。同一ワールドで乗車後にロード / `R` を挟んだ状態だった可能性が高い（推定、Windows 再確認で確定させる）。

## 検証結果（2026-12-10・最終コード編集後実行）

- **新規** `pb`（`Game/tests/phase9c_pb_input_test.gd`、`Input.parse_input_event()` による入力イベント注入）: **統合 43/43・旧物理 43/43 PASS**。修正前ハンドラーでは 32/43（FAIL 11）で不具合を検出。
- `syntax` **55/55** / `boot` **4/4** / `smoke` **125/125** / `p9b` **57/57** / `p9c` **統合 71/71・旧物理 71/71** / `e1` **統合 19/19・旧物理 17/17** すべて PASS。
- `b` / `c` / `d` / `e2` は変更点（実入力経路のガード解除）と無関係のため未実施（`d8d79f2` 時点で PASS 済み）。
- 物理デバイスからの実入力（キーボード・Xbox パッド）は未確認。Windows 再確認項目は `Docs/PROTOTYPE_TEST.md` の同節 7 を参照。

## 既知の制限事項（継続）

1. Linux ヘッドレス終了時の `AudioStreamGeneratorPlayback` 1 件リーク警告（Dummy AudioDriver 既知挙動・増加なし）。
2. 徒歩状態での手動セーブは暫定 `v1` 仕様（ロード時は運転席着座へ安全復帰、Phase 9-K で `v2` 対応予定）。
3. 移動中車両と徒歩プレイヤーの動的接触テストは未実装（Phase 9-E で実装検証予定）。
4. ポーズ中の Space は `ui_accept` としてフォーカス中の「再開」ボタンを決定する（PB は変化しない。UI 操作として現仕様のまま）。
5. ライセンス: ルート `LICENSE` は **All Rights Reserved (`Copyright (c) 2026 SakuraMochi17`)**（外部素材は各ライセンスに従う）。

## 次フェーズ（Phase 9-D）開始手順

- **前提**: 本補修の Windows 再確認（PB 入力）とユーザー承認取得後、push・次ブランチ（例: `feature/phase9-d-interaction-home`）作成の順で開始する。**Phase 9-D は未開始。**
- **Phase 9-D の対象**: 汎用インタラクション基盤（`InteractableTarget` / `InteractionScanner`、`F / Pad A`）、`WorldLocatorService`（徒歩中所有車両方向・距離 HUD）、仮設 `HomeBase` 拠点登録。
- **引き継ぎ注意**: 新しい入力ガードを追加する場合は、解除判定を押下イベント内で行わないこと。乗降・UI 遷移を含む入力は `phase9c_pb_input_test.gd` と同様に `Input.parse_input_event()` で検証し、`set_external_input()` がガードを解除する点に注意する。
- **厳守事項**: `main`/`develop` 変更禁止、旧保全作業ディレクトリ（`c56bce2` / `3ced8d4`）非変更。
