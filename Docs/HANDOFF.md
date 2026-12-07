# Phase 8-F 準備・Windows 実機テスト引き継ぎ

2026-12-07。developを `400b91d` からE3候補 `d8c7ced` にfast-forwardした。公開用の先端はこの引き継ぎを含む直後の文書コミット。候補と同じゲーム・ツールを収録し、最終全回帰の対象コードは `60300c7`。mainと正式安定版v0.0.7は `400b91d`。

## 今回の変更・検証

- `e2721da` 車両音声のツリー離脱時停止と参照解放、再入場時の再開。短時間終了の playback 警告は残る。実時間をおいた解放の検査は[技術設計 §4.5](TECHNICAL_DESIGN.md)を参照。
- `5143e50` 道路復帰・ロード時に診断用巡航目標を破棄。`60300c7` 期待する保持条件と容量超過時の滑走を区別して検査。物理60 Hz、タイヤ・燃料係数はE2のまま。
- [最終回帰・レビュー記録](PROTOTYPE_TEST.md)にスイート別結果、8-B Minor 2件の照合、v0.0.7実コードで作ったセーブの移行、区間平均燃費を記録した。[E2実測](PHASE8_E2.md)に走行条件と87条件の明細がある。
- 公開候補の追跡ファイル・差分とdevelopからの追加履歴をローカル監査。既知形式の秘密鍵・認証トークン、認証情報入りURL、個人ホームの絶対パス・内部IP、追跡済みの実セーブ・設定・キャッシュ・ログ・配布バイナリは検出なし。ライセンスは本体All Rights Reserved、同梱フォント1点はSIL OFL 1.1、著作権表示・全文・由来を確認。Git LFS fsck 合格。統合対象のGit作成者・コミッターのメールはGitHub noreplyのみ。追加の外部素材なし。

## 次の担当者へ

1. `AGENTS.md`、本書を読み、`git worktree list`、`git status --short --branch`、`git log -1 --oneline feature/phase8-e3` で候補を特定する。元の Antigravity ツリーは `feature/physics-integration` / `c56bce2`（追跡済み変更12件・未追跡3件）、保全コミットは `3ced8d4`。
2. Linuxでの再実行は `./Tools/run-headless-tests.sh`。個別実測は末尾に `e2` を付ける。XDGは使い捨て領域。Windowsの取得・専用ユーザーでの移行・新旧切替・記録は[実機チェックリスト](WINDOWS_SETUP.md#windows-e3)を使う。
3. Windowsでは専用ユーザーで既存セーブのコピーを用意し、クリーンなリポジトリで `Tools\update-windows.bat` を実行する。`git rev-parse HEAD origin/develop` と公開報告のSHAを照合し、`git lfs fsck` を確認する。新旧の起動・判定項目は上記チェックリストを使用する。実機結果を受け取るまで安定版昇格・次バージョンの開発は保留。
