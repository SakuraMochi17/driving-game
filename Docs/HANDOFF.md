# Phase 9-E 中断・引き継ぎ（2026-12-10）

Phase 9-E は**実装途中で中断**している。以下で「確認済み」と書いたもの以外は未検証として扱うこと。
（下の「Phase 9-D 完了記録」節は 9-D 時点の記録で、そのまま残している）

## 1. コミットと変更状態
- ブランチ `feature/phase9-e-damage-and-traffic`（基点 `338c824`）。ローカルのみ・未 push
- `2b7e7fb` Phase 9-E 作業途中（WIP）: 実装一式。歩行者の判断と移動を分ける直前の修正も含む
- 続く引き継ぎコミット: 本節の追記、誤ってリポジトリ直下に作成した `HANDOFF.md` の削除、開発用プローブ `Game/tests/dev_probe_traffic.gd` の追加
- 未コミット差分なし。残っている Godot プロセスなし（中断したプローブ実行は残存していないことを確認）

## 2. 実装済みの機能と主要クラス（実装のみ。動作確認の範囲は §3）
- 事故判定 `Game/scripts/accident/`: `AccidentEvent`, `AccidentDetector`（剛体ごと、接触インパルス・Δv・横転・着地）, `AccidentManager`（集約・二重計上防止・人との接触判定・ログ）
- 人体損傷 `Game/scripts/damage/`: `HumanHealth`（HP 0〜100・5 段階・自然回復）, `PlayerHealthSystem`（移動制限・重傷時の安全停止・行動不能イベント・9-F 向け照会）, `DriverRestriction`
  - `PlayerController` に負傷制限・行動不能・ノックバックを追加
- 車両損傷: `VehicleDamageState`, `VehicleDamageModifiers`, `VehicleDamageController`
  - 新旧物理・タイヤモデル・サスペンション・灯火（灯火ごとの実点灯）・パンク表示へ係数で反映（共有 Resource は不変）
- 交通 `Game/scripts/traffic/`
  - 車線・交差点: `LaneNetwork`（道路区間から自動生成）, `IntersectionController`, `TrafficSignalProvider`
  - 車両: `AIVehicle`（軽量剛体）, `AIDriver`（IDM・pure pursuit・交差点予約・歩行者譲り・事故車追い越し）, `TrafficManager`, `TrafficSettings`, `SpatialHash2D`
  - 歩行者・駐車: `PedestrianNetwork`, `PedestrianNPC`, `PedestrianManager`, `ParkedVehicleManager`
- データ: `Game/resources/traffic/main_test_world_traffic.tres`（交差点・歩行経路・既定交通量）、施設定義の `npc_parking_slots`
- 統合: `Game/scripts/world/damage_traffic_coordinator.gd`
  - WorldManager の `_setup_damage_and_traffic()` から生成
  - R とロードでは事故判定を抑止し、HP・損傷を変えない
  - 重傷では乗車不可
  - 9-F 向けに `get_phase9f_snapshot()`、9-G 向けに `export_state()`/`restore_state()`（セーブには未統合）
- UI: `Game/scripts/ui/damage_hud.gd`（状態行・F3 詳細・F5 デバッグパネル）、`translations.csv` に日英キーを追加
- 既存変更
  - `PlayerVisuals` に色の export を追加（既定値は不変）
  - 交差点停止線の表示を左側通行側へ移動
- `--script` 実行（ヘッドレステスト）では交通量 0 が既定。`-- --traffic=車両,歩行者,駐車` で指定

## 3. 実行済みテストと結果
- `./Tools/run-headless-tests.sh syntax`: PASS（WIP コミット時点）
- `./Tools/run-headless-tests.sh boot`: PASS（import / title / integrated-world / legacy-world / walk-world）。ただし歩行者の修正より前に実行
- `smoke`: 出力が boot と同じ行しか確認できず、**結果は未確認**
- 開発用プローブ（8/12/6、90 秒相当）: 修正前の版で実行
  - AI 車の周回・交差点通過・停止線待ち・U ターンを目視ログで確認
  - 交差点の予約: 許可 17 / 解放 16 / タイムアウト 0
  - AI 処理時間は平均 1〜2 ms/フレーム（ヘッドレス、参考値）
- 歩行者の判断/移動分離後のプローブ: **途中で中断。結果なし**
- 既存回帰（smoke, b, c, d, e1, e2, p9b, p9c, pb, p9d、旧物理を含む）: **未実行**
- Phase 9-E 専用テスト: **未作成**

## 4. 中断したテストの再実行方法
```
cd Game
godot --headless --path . --script res://tests/dev_probe_traffic.gd -- --traffic=8,12,6
```
- 開発環境のパスを使う。実行時間は数分
- 確認点
  - 遠方（間引き更新）の歩行者が約 1.35 m/s で移動すること
  - 向かい合った歩行者が詰まらないこと
  - `ai_00x` が長時間 `FOLLOW` / `st` 増加で止まらないこと
  - `acc` の `rejected_minor` の推移

## 5. 継続接触問題（未解決）
- 現象: 8/12/6 のプローブで、AccidentManager の `rejected_minor`（閾値未満で事故にしなかった接触報告）が開始約 20 秒後から毎秒約 15 件増え続けた。事故イベント自体は 2 件のみ
- 推定（未検証）。候補は次の 3 つ
  - 停止中の AI 車と事故車・駐車車両の押し付け
  - 駐車車両と車止め（WheelStop）・地面
  - 停止保持中の AI 車
- 次の手順
  - `AccidentManager._build_collision_event` の棄却時に、参加 ID と衝突相手名を一時的に記録する
  - どの組み合わせかを特定する
  - 実害（CPU・誤検知）がなければ、同じ組の継続接触を報告前に間引く対策を検討する

## 6. 坂道コースのはみ出しと AI 車体下端の変更
- 既存の坂道コース `RampDown`（x = -74〜-62）の低い端が、東西道路の東行き車線（z ≈ 75〜80）へ高さ約 0.2〜0.5 m ではみ出している。既存ジオメトリで、今回は変更していない
- AI 車がこの段差の側面に正面から当たり、開始直後に「中程度の事故」として停止していた
- 対策（AI 車のみ。自車・ワールドは不変）
  - `AIVehicle` の衝突箱の下端を 0.185 m から 0.40 m へ上げた（`BODY_SIZE`/`BODY_CENTER`）
  - 車高保持レイを中央・前方 2.3 m / 3.6 m・後方 1.9 m の最高路面に合わせる方式へ変更
  - 車体より高い障害物（柵の上面など）は路面とみなさない
- 結果: 同じ条件の短時間プローブ（8 台、10 秒）で衝突イベントが出ないことを確認。長時間・他の段差での確認は未実施
- 影響の確認が必要: 下端を上げたため、低い位置への衝突（自車バンパーとの接触の見た目、縁石）

## 7. 残りの作業
- テスト: `Game/tests/phase9e_damage_traffic_test.gd` を作成し、`run-headless-tests.sh` に `p9e` を追加
  - 要件 17 の全項目: 事故・人体損傷・車両損傷・AI 交通・歩行者・駐車車両
  - 新旧両物理で実行。交通量 0 での既存テストの決定性も確認する
- 性能: 0 / 4+6 / 8+12 / 16+24 で比較（駐車台数を記録）
  - 物理フレーム時間・AI 時間・ノード数・メモリ・長時間の停止/スタック/NaN
  - ヘッドレス値と Windows FPS は分けて記録する
- 文書: `TRAFFIC_SYSTEM.md` を新規作成。DAMAGE / VEHICLE / PLAYER / RECOVERY / TECHNICAL の設計文書、DEVELOPMENT_ROADMAP、PROTOTYPE_TEST、本 HANDOFF を更新
- 仕上げ
  - 公開前監査（秘密・絶対パス・内部 IP・ライセンス）
  - WIP コミットを機能ごとの日本語コミットへ整理するかを判断（ローカルのみ）
  - 最終報告 15 項目（同一セッションで継続した経緯も記載）
- 禁止事項は継続: push・main/develop へのマージ・タグ・リリース・ブログ更新・Phase 9-F の開始（ユーザー承認まで）

## 8. 新規セッションで最初に行う作業
1. `git status` と `git log --oneline -3` でこのブランチ・コミットを確認する
2. `./Tools/run-headless-tests.sh syntax` と `boot`、続けて既存回帰を交通量 0 のまま実行する。新旧物理の両方で、Phase 9-E のフックが損傷なしの状態で既存挙動を変えていないことを確かめる
3. §4 のプローブで、歩行者の判断/移動分離の修正を確認する
4. §5 の継続接触を特定する
5. そのうえで §7 のテスト作成へ進む

---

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
