# Phase 9-E 完了記録・Phase 9-F 引き継ぎ（2026-12-11）

Phase 9-E（事故判定・人体／車両損傷・パンク・灯火損傷・交通 AI・歩行者・駐車車両）を **正式完了** とした。**Phase 9-F は未開始**。次の新規セッションで開始する（具体的な実装指示は別途）。
これまでの詳細な引き継ぎ（9-D 完了記録・9-E 各段階）は `67a8fcc` 以前の本ファイルと `Docs/PROTOTYPE_TEST.md` を参照。

## 1. ブランチ・状態
- 完了ブランチ: `fix/phase9-e-playtest-feedback`（origin へ push 済み）。系譜: `fix/phase9-d-playtest-feedback` @ `f4c0193` → `feature/phase9-e-damage-and-traffic` @ `f747f97` → 本ブランチ。
- `main` / `develop` は未統合、タグなし。バージョン表記 `v0.0.9-dev`、セーブ `SAVE_SCHEMA_VERSION = 1`（変更なし）。
- 9-F は本ブランチの先端から新しいブランチを作って開始する。

## 2. 9-E の合格記録（PROTOTYPE_TEST.md 冒頭）
| 段階 | コミット | Windows 実機 | 自動テスト（新旧物理） |
| :--- | :--- | :--- | :--- |
| 本体 | `f747f97` | 12/12 OK（FPS 標準 60 / 高交通量 59） | `p9e` 104/104 |
| UI 補修 | `6605779` | 14/14 OK（昼夜 60 FPS） | `p9eui` 193/193 |
| 最終補修 | `67a8fcc` | 6/6 OK | `p9efix` 52/52 |
- 全回帰 `./Tools/run-headless-tests.sh all` はすべて PASS（最終コード時点）。

## 3. 9-F の設計候補（実装指示は別途）
- 病院での治療
- HOME・宿泊施設での休息
- HP0 時の救急搬送
- 車両の搬送・修理
- 緊急給油
- 救済目的の負債
- 配送バイト
- ミニマップ・全体地図
- 施設マーカー・目的地表示

設計の下書きは `RECOVERY_SYSTEM.md`（治療・休息・搬送・修理・経済・配送）と `DEVELOPMENT_ROADMAP.md` の 9-F 行、地図は同 §12・`TRAFFIC_SYSTEM.md` §11 を参照する。

## 4. 9-F の接続箇所
- **人体**: `PlayerHealthSystem`（`DamageTrafficCoordinator.health`）。HP0 の情報は `DamageTrafficCoordinator.get_phase9f_snapshot()`。`dt.debug_heal_player()` は開発用で、本番の治療には使わない。
- **車両損傷**: `VehicleDamageController`（`dt.owned_damage`）。修理の入口は `repair_all(reason)`。総合状態の表示は `VehicleConditionSummary`（DAMAGE_SYSTEM.md §6）。
- **施設・HOME**: `FacilityRegistry.get_by_type("hospital" / "repair_shop" / ...)`、`HomeService.get_player_spawn()` / `get_vehicle_park()` / `validate_park_transform()`。施設の座標はコードに直接書かない。
- **車両のテレポート（搬送）**: `RoadRecoveryPlanner` と既存の安全テレポートを使う。移動先は必ず `RoadRecoveryPlanner.traffic_block_reason()` で、交通（AI 車両・駐車車両・事故車・歩行者）の占有と接近を確認する。テレポートしたときだけ `AccidentManager.suppress_vehicle()` で短く抑止する（長時間の無効化はしない）。
- **経済**: `EconomySystem`。負残高と `pending_tx`（二重適用の防止）は未実装（RECOVERY_SYSTEM.md §4）。
- **UI・入力**
  - 新しいパネルはモーダル UI として `InputModeManager` に登録する（F5 パネルと同じ方式）。
  - 操作案内は `InputPromptRow` / `InputPromptDb` を使い、デバイスごとに出し分ける。
  - 条件が足りないことは、プレイヤーが操作したときだけ通知する（PLAYER_SYSTEM.md §6.1）。
- **描画レイヤー**: 用途は `RenderLayers` と TECHNICAL_DESIGN.md 末尾。新しいモデルで自分を隠したい部品には `mark_self_hidden()` で印を付ける。

## 5. 9-G へ引き継ぐ既知事項
- `AccidentDetector._emit_window()`: 衝突判定の途中で相手車両が解放されると「freed object」のスクリプトエラーが出る（動作は継続）。
- HP・車両損傷のセーブ（永続化）。スキーマ v2 で対応する。
- 高速操舵の改善（40〜100 km/h の比較）。
- 継続中の暫定・制約
  - 事故・負傷の計算式と車両総合状態の重みは【暫定】。
  - 道路復帰の接近予測は等速が前提（許容済み）。
  - AI 車両は軽量物理で、坂道は走らない前提。
  - キー割り当ての変更 UI はない。
  - PlayStation 系パッドの表記は未対応。
  - Linux ヘッドレス終了時に `AudioStreamGeneratorPlayback` のリーク警告が 1 件出る（既知）。

## 6. テスト・運用メモ
- スイート: `./Tools/run-headless-tests.sh all|syntax|boot|smoke|b|c|d|e1|e2|p9b|p9c|pb|p9d|p9e|p9eui|p9efix`。9-x 系のスイートは新旧物理の両方で実行する。
- 新しい `class_name` を追加したら、先に `--import` でクラスキャッシュを更新する（ランナーは自動で行う）。
- ヘッドレスでは実描画を確認できない。表示は Control の実矩形や `layers` / `cull_mask` の整合で検証し、実描画は Windows 実機で確認する。
- コミットメッセージは日本語で書く。
- push・`main` / `develop` への統合・タグ・リリース・ブログ更新には、ユーザーの承認が必要。
- 旧保全作業ディレクトリ（`c56bce2` / `3ced8d4`）は変更しない。
