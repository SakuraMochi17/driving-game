# Phase 9-D（施設・HOME・位置案内）完了記録・Phase 9-E 引き継ぎ

2026-12-10。Phase 9-C PB 補修版の Windows 結果（13 OK / 0 NG / 4 未確認、ゲームパッド未確認）を受け、未確認事項を残したまま Phase 9-D を実施した。あわせて v0.0.9 のフェーズを 9-A〜9-H に再編した（`Docs/DEVELOPMENT_ROADMAP.md`）。テストの詳細は `Docs/PROTOTYPE_TEST.md` 冒頭の「Phase 9-D」節。

## ブランチ

- 作業ブランチ: `feature/phase9-d-facility-system`（起点 `fix/phase9-c-parking-brake-input` @ `75b2981`）。**ローカルコミットのみ・未 push**。
- 旧保全作業ディレクトリ（`c56bce2` / `3ced8d4`）は非変更。

## 成果物

- **施設データ**: `Game/scripts/facilities/facility_definition.gd`（`FacilityDefinition`）・`facility_catalog.gd`（`FacilityCatalog`）・`facility_registry.gd`（`FacilityRegistry`）、データ `Game/resources/facilities/main_test_world_facilities.tres`（7 施設・初期 HOME `home_test_01`）。
- **HOME / 位置案内**: `home_service.gd`（`HomeService`）・`world_locator_service.gd`（`WorldLocatorService`）。
- **生成**: `facility_world_builder.gd`（`FacilityWorldBuilder`：簡易建物・入口・看板・駐車枠・操作点）。
- **インタラクション**: `Game/scripts/interaction/interactable_target.gd`・`interaction_scanner.gd`、`project.godot` に `interact`（`F` / Pad `A`）。
- **UI**: `Game/scripts/ui/facility_hud.gd`（プロンプト・所有車両案内・施設情報パネル）、`DrivingHud` は生成と委譲のみ。
- **統合**: `WorldManager`（`_setup_facilities()`・`_update_interaction_and_locator()`・`try_interact_focused()`・`open_facility_info()`・`_is_modal_ui_open()`）、`PlayerController.set_input_blocked()`（UI 解除時のジャンプ持ち越し防止）、翻訳 39 キー追加。
- **テスト**: `Game/tests/phase9d_facility_test.gd`（`./Tools/run-headless-tests.sh p9d`）。

## 検証結果（2026-12-10・最終コード編集後実行）

- `p9d` **統合 93/93・旧物理 93/93 PASS**（入力イベント注入）。
- `syntax` **65/65** / `boot` **4/4** / `smoke` **125/125** / `p9b` **57/57** / `p9c` **新旧 71/71** / `pb` **新旧 43/43** / `e1` **新 19/19・旧 17/17** PASS。
- `b` / `c` / `d` / `e2` はメインワールド非使用・変更点と無関係のため未実施（9-G の全回帰で実施）。
- Windows 実機は未確認（確認項目は `PROTOTYPE_TEST.md` Phase 9-D 節 4）。

## 暫定仕様・設計判断

1. 施設は情報パネル表示のみ。治療・休息・修理・配送・宿泊・購入は「未実装」と明示し、金銭・時間を消費しない（9-F で実装）。
2. 9-A の配置案から、既存テスト座標と道路を避けるよう座標を調整（`RECOVERY_SYSTEM.md` §1.1）。HOME ID は `home_kaze_01` 案から `home_test_01` に変更。
3. `InteractionScanner` は設計案の「`PlayerController` 配下」ではなく `WorldManager` 保持（プレイヤー本体を無変更に保つため）。
4. 範囲判定は選択開始 3.0 m・保持 3.35 m。押下時は保持条件で再検証するため、プロンプト表示中なら 3.35 m まで操作できる。
5. 営業時間は `FacilityDefinition.open_hour` / `close_hour`（全施設 24 時間）。営業時間外でも情報パネルは開け、状態欄に「営業時間外」と出す。
6. HOME はセーブ対象外（毎起動時に施設データの初期 HOME）。セーブスキーマ v2 での保存は 9-G。
7. ガソリンスタンドは施設として登録・情報パネル表示のみ。給油は従来どおり運転中の `F / Pad A`。
8. 看板（`Label3D`）は翻訳キーを自動翻訳で表示。

## 既知の制限事項（継続）

1. Linux ヘッドレス終了時の `AudioStreamGeneratorPlayback` 1 件リーク警告（既知・増加なし）。
2. 徒歩状態での手動セーブは暫定 `v1` 仕様（ロード時は運転席着座へ安全復帰、9-G で `v2` 対応予定）。
3. 移動中車両と徒歩プレイヤーの動的接触テストは未実装（9-E で実装検証予定）。
4. ポーズ中・施設パネル表示中の `Space` は `ui_accept` としてフォーカス中のボタンを決定する（解放時）。
5. **実機未確認**: 9-C のゲームパッド 4 項目・徒歩方向補修版のゲームパッド徒歩方向、9-D 全項目。

## 次フェーズ（Phase 9-E）開始手順

- **前提**: 9-D の Windows 実機確認とユーザー承認取得後、push・次ブランチ（例: `feature/phase9-e-damage`）作成の順で開始する。**Phase 9-E は未開始。**
- **Phase 9-E の対象**: 事故判定・人体／車両ダメージ・パンク・灯火損傷（旧 9-E / 9-F / 9-G、`DAMAGE_SYSTEM.md`）。
- **9-D から使える基盤**: 搬送先の判定・配置は 9-F だが、`FacilityRegistry.get_by_type("hospital" / "repair_shop")`・`HomeService.get_vehicle_park()` / `validate_vehicle_park()`・`WorldLocatorService` を利用できる。施設座標を直接書かないこと。
- **引き継ぎ注意**: 入力ガードの解除は押下イベント内で判定しない（解放イベント＋毎フレーム監視）。UI・モード遷移を含む入力は `Input.parse_input_event()` で検証する。`set_external_input()` は乗車ガードを解除する。メインワールドへコリジョンを追加する場合は既存テスト座標（`phase9d_facility_test.gd` の `EXISTING_TEST_POINTS`）を避ける。
- **厳守事項**: `main`/`develop` 変更禁止、旧保全作業ディレクトリ（`c56bce2` / `3ced8d4`）非変更。
