# Phase 9-F 実装完了記録・Phase 9-G 引き継ぎ（2026-12-11）

Phase 9-F（生活・経済・施設・復旧・地図・配送・統一デバッグコンソール）の **実装・自動テスト・文書・ローカルコミットが完了**。Windows 実機確認は未実施（`PROTOTYPE_TEST.md` の 9-F 実機チェックリスト）。**ユーザー承認まで push・統合・9-G 開始はしない。**
設計判断と暫定値の全体像は [LIFE_ECONOMY_SYSTEM.md](LIFE_ECONOMY_SYSTEM.md)。9-E までの記録は `38668fb` 以前の本ファイルと `PROTOTYPE_TEST.md` を参照。

## 1. ブランチ・状態
- ブランチ: `feature/phase9-f-life-and-economy`（起点 `fix/phase9-e-playtest-feedback` @ `38668fb`、**未 push**、main / develop 未統合、タグなし）。
- バージョン表記 `v0.0.9-dev`、`SAVE_SCHEMA_VERSION = 1`（変更なし）。

## 2. 9-F で入ったもの（モジュール）
| 領域 | 主なファイル（`Game/scripts/`） | 要点 |
| :--- | :--- | :--- |
| データ | `life/life_data.gd`, `resources/life/life_balance.json` | 商品・料金・消費量・案件・積載容量をすべて JSON（暫定値）。コードへ数値を直書きしない |
| 生活状態 | `life/life_stats.gd`, `life/life_system.gd` | 満腹度・水分量・疲労度。時計の経過とスキップ理由別の活動（idle/walk/run/drive/rest/sleep）で変動。欠乏は HP 減少（**HP 30 を下回らない**）、疲労は歩行・走行・ジャンプ倍率のみ（居眠り・操舵介入なし） |
| 持ち物・積載 | `life/item_inventory.gd`, `life/cargo_hold.gd` | 個人インベントリ（8 スロット / 10 kg）と車両積載（重量・容積、車両 ID 別）は完全に別。操作は原子的 |
| 配送 | `life/delivery_job_system.gd` | 同時 1 案件・複数荷物・複数配送先。staged→cargo→carried→delivered。報酬は納品ごと 1 回（`delivery_<parcel_id>`） |
| サービス | `life/facility_services.gd`, `life/service_quotes.gd` | 買い物・睡眠・治療・救急搬送・修理・レッカー・緊急給油・納品。見積り（純粋計算）と実行（決済・時間・回復）を分離 |
| 室内 | `life/interior_manager.gd` | 施設ごとの簡易室内を世界の外（`x=3000` 起点、間隔 40 m）に生成。入口で入館、出口で退館。将来マップ拡張でも施設座標に依存しない |
| 統合 | `life/life_coordinator.gd`, `life/life_actions.gd`, `life/life_view_models.gd`, `life/service_panel.gd` | WorldManager からは `setup()` と数個のフックのみ。UI は 1 つの共通パネル（カード・バー・リスト）をビューモデルで切替 |
| 地図 | `map/map_service.gd`, `map/map_view.gd`, `map/map_panel.gd` | 既存の道路区間・施設・目的地・配送先から生成。ミニマップ（3 段ズーム・ノース／ヘディングアップ）と全体地図（ズーム・スクロール・目的地設定） |
| 経済 | `systems/economy_system.gd` | `record_rescue_expense()`（許可種別のみ負債可）、`pending_tx`、負残高の保存・復元 |
| 車両 | `vehicle/*controller*.gd`, `playable_vehicle.gd` | `service_relocate()`（搬送・レッカー用の安全な再配置。R とは別経路。損傷・燃料・走行距離は不変） |
| 損傷 | `damage/vehicle_damage_state.gd` | `repair_part()`（部位別修理） |
| デバッグ | `debug/debug_console*.gd` | 統一コンソール（F5）。F3/F4/F6〜F12 とアクション `hud_debug_toggle` は廃止 |

## 3. 9-G へ渡す永続化の準備（9-F では最低限）
- セーブスキーマは v1 のまま。9-F の状態は **`extensions.phase9f`**（`LifeCoordinator.export_save_ext()` / `restore_save_ext()`）へ保存する暫定対応:
  `life_stats` / `inventory` / `cargo` / `jobs`（案件・荷物状態・支払い済み ID・連番） / `services`（日次配給・取引連番） / `map`（目的地・向き・ズーム） / `interior`。
- 経済は `balance_yen`（負可）と `pending_tx` を既存の `economy` セクションに保存。
- **実機フィードバック 1（UI 崩れ・屋外 30 FPS）**: 原因・対応・実機での切り分け手順は [PROTOTYPE_TEST.md](PROTOTYPE_TEST.md) の「Phase 9-F 実機フィードバック 1」。要点: 施設パネルの値ラベルの折り返し潰れ・合計/購入ボタンの画面外を修正（固定フッター化）、背景を濃く。屋外の負荷は太陽の影（4 分割・約 410 サーフェス）が主因と推定し、画質設定（プリセット 軽量/標準/高品質・影・描画距離・3D 解像度・MSAA・VSync・最大 FPS・FPS 表示。既定は標準プリセット）と、F5 の「描画性能」カテゴリ、小さな車両部品の影除外、室内灯の限定点灯を追加。**GPU 時間は未測定の推定**なので実機の数値で次を決める（9-G 以降のメッシュ統合・夜間ヘッドライト等は未着手）。
- **パッド入力の方針（確定）**: 十字キーは灯火類のまま。9-F の新機能（持ち物・ロードサービス・配送状況・地図）はポーズメニュー、地図の向き・ミニマップ倍率は地図画面のボタンから使い、キーボードのショートカット（`Tab` / `K` / `N` / `B` / `M`）は維持。Back（View）は全体地図。`p9f` の `test_input_contexts_and_pause_menu` が運転・徒歩・モーダル UI の各コンテキスト内の入力重複を検出する。新しい操作を足すときはこのテストに通すこと。
- **旧セーブ（`phase9f` なし）をロードすると生活状態・持ち物・積載・案件は初期状態へ戻る**（持ち物だけ残って所持金が戻る複製を防ぐため）。壊れた値は読み込み時に正規化する（未知の商品・負数・容量超過・NaN は破棄）。
- 保存・ロード制約: **室内にいる間・救急搬送の実行中は手動セーブ不可**（`LifeCoordinator.can_save()`）。ロード時は室内状態を解除して運転席へ戻す（既存仕様）。
- 配送の荷台は車両 ID 単位（現在は所有車 1 台）。複数台所有・車種追加は `life_balance.json` の `cargo.by_vehicle` と所有車両の登録で拡張する。
- 9-G で未対応のまま残るもの: HP・車両損傷の保存（9-E からの持ち越し）、徒歩位置・車両位置の v2 化、`pending_tx` を使った中断復旧、v1→v2 移行。

## 4. 9-G 引き継ぎ（9-E からの継続 + 9-F で判明）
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
- スイート: `./Tools/run-headless-tests.sh all|syntax|boot|smoke|b|c|d|e1|e2|p9b|p9c|pb|p9d|p9e|p9eui|p9efix|p9f`。9-x 系のスイートは新旧物理の両方で実行する。
- 新しい `class_name` を追加したら、先に `--import` でクラスキャッシュを更新する（ランナーは自動で行う）。
- ヘッドレスでは実描画を確認できない。表示は Control の実矩形や `layers` / `cull_mask` の整合で検証し、実描画は Windows 実機で確認する。
- コミットメッセージは日本語で書く。
- push・`main` / `develop` への統合・タグ・リリース・ブログ更新には、ユーザーの承認が必要。
- 旧保全作業ディレクトリ（`c56bce2` / `3ced8d4`）は変更しない。
