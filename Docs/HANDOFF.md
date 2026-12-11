# Phase 9-E 最終補修 引き継ぎ（2026-12-10、ヘッドレス検証完了／Windows 再確認待ち）

## 1. 状態
- ブランチ `fix/phase9-e-playtest-feedback`。UI 補修は `6605779` まで origin へ push 済みで、Windows 再確認 **14/14 OK**（昼夜 60 FPS）。
- その上に最終補修（不具合 2 件）を**ローカルコミットのみ**で追加した（未 push）。main / develop へは未統合、タグなし。Phase 9-F は未開始。
- A. 道路復帰（R）の交通安全検査: `RoadRecoveryPlanner.traffic_block_reason()` を追加し、新旧物理で共通に使う。全候補で、AI 車両（走行・駐車・事故車）・歩行者の占有と 3 秒以内の接近を確認する。安全な地点がなければテレポートせず通知する。抑止はテレポートしたときだけかける。
- B. 描画レイヤーの整理（`scripts/render/render_layers.gd`）: 「自分を隠す」部品に印を付け、所有者だけが専用レイヤーへ移す方式。これで NPC の頭部と他車のガラスが運転席から見えるようになった。用途の表は TECHNICAL_DESIGN.md 末尾。
- テスト: `./Tools/run-headless-tests.sh p9efix`（新旧各 52/52）。詳細・Windows 再確認 6 項目は PROTOTYPE_TEST.md 冒頭。
- 残課題
  - `AccidentDetector._emit_window()` には既存の問題がある。衝突判定の途中で相手の AI 車両を消すと、「freed object」のスクリプトエラーがログに出る（動作は継続）。今回の範囲外なので未修正。**Phase 9-G の修正対象**（DEVELOPMENT_ROADMAP.md の 9-G 行）。
  - 復帰の安全検査は等速予測のため、急加速する車両は考慮しない。

---

# Phase 9-E 実機フィードバック補修 引き継ぎ（2026-12-10、`6605779` で Windows 再確認 14/14 OK・push 済み）

## 1. 状態
- Phase 9-E 本体: `feature/phase9-e-damage-and-traffic` @ `f747f97`（origin へ push 済み）。Windows 実機 **12/12 OK**、FPS 標準 60 / 高交通量 59、主観平均 4.0/5（記録は PROTOTYPE_TEST.md 冒頭）。
- 補修ブランチ: `fix/phase9-e-playtest-feedback`（`f747f97` から作成）。`6605779` まで origin へ push 済み、Windows 再確認 14/14 OK。main / develop へは未統合、タグなし。Phase 9-F は未開始。
- 物理パラメータ・事故判定閾値は変更していない。

## 2. 変更点（詳細は PROTOTYPE_TEST.md「Phase 9-E Windows 実機結果と実機フィードバック補修」）
- 人体 HP ゲージ・車両総合状態ゲージ＋個別警告（`DamageHud`、`VehicleConditionSummary`。算出は DAMAGE_SYSTEM.md §6）
- 通知の原則「条件不足は明示的な操作時だけ通知」: 給油所外の F / Pad A は無通知、停車だけでは降車条件を出さない（PLAYER_SYSTEM.md §6.1）
- 入力デバイス別の操作案内（`scripts/ui/input_prompt/`、設定「操作案内」自動 / キーボード / ゲームパッド）（PLAYER_SYSTEM.md §6.2）
- F5 デバッグパネルをモーダル UI 化（カーソル表示・入力遮断・閉じた後の復帰）（PLAYER_SYSTEM.md §6.3）

## 3. 検証
- 新規 `p9eui` 新旧各 193/193 PASS。`p9c`・`p9d` は新仕様に合わせて 2 か所更新。全回帰（`all`）の結果は PROTOTYPE_TEST.md 同節 §2。

## 4. 既知事項・残課題（継続）
- 事故・負傷の計算式と車両総合状態の重みは【暫定】。高交通量 16 / 24 で AI 同士の事故 1 件（経緯未追跡、長時間未実施）。AI 車は軽量物理で坂道を走らない前提。HP・車両損傷はセーブ未対応（9-G）。治療・修理は 9-F。
- キー割り当ての変更 UI（リバインド）はなし。案内は InputMap を読むだけ。
- Steam Deck / PlayStation 系パッドのボタン表記は Xbox 表記のまま（将来課題）。

## 5. 再開・確認手順
- テスト: `./Tools/run-headless-tests.sh p9eui`（全回帰は `all`）。
- Windows 再確認項目: PROTOTYPE_TEST.md 同節 §3（14 項目）。
- 禁止事項は継続: push・main/develop へのマージ・タグ・リリース・ブログ更新・Phase 9-F の開始（ユーザー承認まで）。

---

# Phase 9-E 引き継ぎ（2026-12-10、実装・ヘッドレス検証完了。その後 `f747f97` で Windows 実機 12/12 OK・push 済み）

Phase 9-E（事故判定・人体／車両損傷・パンク・灯火損傷・交通 AI・歩行者・駐車車両）は、中断後に同じブランチで再開し、検証と仕上げまで終えた。**Windows 実機確認は未実施**。Phase 9-F は未開始（ユーザー承認待ち）。

## 1. ブランチ・コミット
- `feature/phase9-e-damage-and-traffic`（基点 `338c824`）。**ローカルのみ・未 push**。main / develop へは未統合、タグなし。
- `2b7e7fb` WIP 実装一式 → `a7ab8a3` 中断時の引き継ぎ → 再開後の機能単位コミット（坂道形状 / 事故判定 / 交通 AI・歩行者 / テスト / 文書）。WIP コミットは書き換えていない。

## 2. 再開後に直したこと（詳細は PROTOTYPE_TEST.md の Phase 9-E §1）
- 継続接触の増加（根本原因は坂道 `RampDown` 下端の張り出し）。坂道形状を修正し、静止継続接触を集約した（DAMAGE_SYSTEM.md §5、TRAFFIC_SYSTEM.md §8）。
- 事故判定の抑止・クールダウンを物理フレームで数える。人との接触を車両側の速度で判定。
- 事故車の即削除、追い越し時の押し付け・対向車対応、歩行者の経由点停止・ふさがれ時の永久停止・間引き中の重力。
- AI 車体の衝突箱の下端を 0.30 m にした（見た目・自車と整合）。車高は中央と前後軸の平均で決める。

## 3. 検証結果
- `p9e` 新旧各 104/104、既存全回帰（`all`）PASS。通常プレイで 8 / 12 / 6 が生成されることを確認。
- 性能: 0 / 4+6 / 8+12 / 16+24 と 8+12+6 の 600 秒（TRAFFIC_SYSTEM.md §10）。いずれもヘッドレスの処理時間で、描画 FPS ではない。

## 4. 暫定仕様・残課題
- 事故・負傷の閾値とダメージ式は【暫定】（DAMAGE_SYSTEM.md §4）。HP・損傷はセーブ v1 に含めない（9-G）。
- AI 車は前後に傾かず横転しない（軽量物理）。坂道は走らない前提。
- 16 / 24 で AI 同士の事故 1 件（経緯は未追跡）。16 / 24 の長時間は未実施。メモリは Godot 静的メモリのみ。
- 治療・修理・搬送などのサービスは 9-F（F5 の回復・修理は開発用）。
- 9-F 以降の検討事項（ミニマップ・地図・配送目的地表示、Blender/GLB、経路探索・カーナビ）は DEVELOPMENT_ROADMAP.md の未解決事項 12〜14 と TRAFFIC_SYSTEM.md §11。

## 5. 再開・確認手順
- テスト: `./Tools/run-headless-tests.sh p9e`（全回帰は `all`）。
- 交通の様子: `cd Game && godot --headless --path . --fixed-fps 60 --script res://tests/dev_probe_traffic.gd -- --traffic=8,12,6 --seconds=90 --contacts`
- 性能: `... --script res://tests/dev_perf_traffic.gd -- --traffic=8,12,6 --seconds=600`
- Windows 実機の確認項目は PROTOTYPE_TEST.md の Phase 9-E §5。
- 禁止事項は継続: push・main/develop へのマージ・タグ・リリース・ブログ更新・Phase 9-F の開始（ユーザー承認まで）。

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
