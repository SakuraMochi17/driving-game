
## Phase 9-E 作業中断メモ（2026-12-10、使用量上限のため中断・WIP コミット）
ブランチ `feature/phase9-e-damage-and-traffic`（ローカルのみ、push なし）。

### 実装済み（syntax PASS 90 files、boot PASS）
- 事故判定: `scripts/accident/`（AccidentEvent / AccidentDetector / AccidentManager）
- 人体損傷: `scripts/damage/human_health.gd`, `player_health_system.gd`, `driver_restriction.gd`。PlayerController に負傷制限・行動不能・ノックバック
- 車両損傷: `vehicle_damage_state/modifiers/controller.gd`。新旧物理・灯火（灯火ごとの実点灯）・パンク表示に反映
- 交通: `scripts/traffic/`（LaneNetwork（道路区間から自動生成: 22 車線 / 24 接続 / 交差点 3 / U ターン 4）、IntersectionController、TrafficSignalProvider、AIVehicle、AIDriver（IDM・pure pursuit・交差点予約・歩行者譲り・事故車追い越し）、TrafficManager、PedestrianNetwork/NPC/Manager、ParkedVehicleManager、TrafficSettings）
- データ: `resources/traffic/main_test_world_traffic.tres`、施設 `npc_parking_slots`
- 統合: `scripts/world/damage_traffic_coordinator.gd`（WorldManager `_setup_damage_and_traffic()`、R/ロードで判定抑止、重傷時乗車不可）、`scripts/ui/damage_hud.gd`（状態行・F3 詳細・F5 デバッグパネル）、i18n キー追加
- 停止線の表示位置を左側通行側へ修正
- `--script` 実行時は交通量 0（`-- --traffic=8,12,6` で指定）

### 確認済み
- 8/12/6 で 90 秒走行: AI 周回・交差点通過・歩行者移動 OK。坂道 RampDown の端が東西道路に掛かる件は AI 車体下端 0.40 m＋前方レイで解消

### 未了（次にやること）
1. 歩行者の間引き更新を移動/判断に分割した直後のため、プローブ（scratchpad の `_probe_traffic.gd` 相当）で再確認。`rejected_minor` が増え続ける原因（継続接触）を調査
2. 既存回帰（smoke, b, c, d, e1, e2, p9b, p9c, pb, p9d、legacy 含む）
3. `tests/phase9e_damage_traffic_test.gd`（要件 17 の全項目）と性能比較（0 / 4+6 / 8+12 / 16+24）、run-headless-tests.sh に p9e 追加
4. 文書: TRAFFIC_SYSTEM.md 新規、DAMAGE/VEHICLE/PLAYER/RECOVERY/TECHNICAL、ROADMAP、PROTOTYPE_TEST 更新
5. 公開前監査、機能ごとの日本語コミット整理、最終報告（15 項目。新規セッションではなく同一セッションで継続した旨を明記）
- Phase 9-F は未着手（ユーザー承認待ち）
