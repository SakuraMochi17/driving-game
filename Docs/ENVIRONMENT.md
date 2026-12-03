# ENVIRONMENT.md — 開発サーバー環境・運用記録

最終確認日: 2026-12-03

> **環境固有情報の扱い**: ホスト名・内部 IP・使用ポート・既存サービス一覧・ローカル絶対パス・端末名などの環境固有情報は、ローカル専用ファイル `Docs/ENVIRONMENT.local.md`（`.gitignore` の `*.local.md` で Git 追跡対象外）に分離している。GitHub リポジトリには汎用的な構成・運用方針のみを記録する。

## 1. サーバー基本構成（概要）

| 項目 | 構成概要 |
| :--- | :--- |
| 役割 | 開発の主拠点（仕様管理・コード実装・AI 支援開発） |
| OS | Ubuntu 26.04.1 LTS (Resolute Raccoon) |
| アーキテクチャ | x86_64（4コア / 4スレッド、RAM 約 14GiB、空き容量十分） |
| 3D 描画・プレイテスト | Windows PC 側で実施（本サーバーではリアルタイム 3D 描画を行わない） |

## 2. 開発ツールの導入状況

### 2.1 基本開発ツール（すべて導入済み・動作確認済み）

| ツール | バージョン | 備考 |
| :--- | :--- | :--- |
| Git | `2.53.0` | `/usr/bin/git` |
| Git LFS | `3.7.1` | `/usr/bin/git-lfs`（ローカル有効化済み） |
| GitHub CLI (`gh`) | `2.106.0` | `/usr/bin/gh`（認証済み・HTTPS 利用） |
| curl | `8.18.0` | `/usr/bin/curl` |
| wget | `1.25.0` | `/usr/bin/wget` |
| ca-certificates | `20261130ubuntu0.26.04.1` | 導入済み |
| build-essential | `gcc 15.2.0` / `g++ 15.2.0` / `make 4.4.1` | 導入済み |
| unzip / zip | `6.00` / `3.0` | 導入済み |
| rsync | `3.5.2` | 導入済み |
| jq | `1.8.1` | 導入済み |
| tmux | `3.6` | 導入済み |
| htop | `3.4.1` | 導入済み |
| tree | `2.3.1` | 導入済み |
| Python 3 + venv | `Python 3.14.4` / `python3-venv` | `python3 -m venv` 動作確認済み（`python3-pip` は未導入） |
| Node.js (LTS) + npm | `v22.14.0` / `npm 10.9.2` | `$HOME/.local/node/bin` に配置（後述の PATH 運用方針を参照） |
| Codex CLI | `codex-cli 0.173.0` | `$HOME/.local/node/bin/codex`（実行確認済み） |
| Tailscale | `1.106.3` | 稼働中（新規外部ポート開放なしでリモート接続可能） |

### 2.2 PATH の運用方針（Node.js / Codex CLI）

- 現時点では既存のホームディレクトリ設定（`~/.profile` 等）を変更しない。
- 対話シェルでは `$HOME/.local/node/bin` が `PATH` に含まれるが、非対話シェル（`bash -c` / `bash -lc`）ではデフォルトで含まれない。
- そのため、必要な非対話シェルやプロジェクト内スクリプト（例: `Tools/check-environment.sh`）でのみ、以下を明示する運用とする。

```bash
export PATH="$HOME/.local/node/bin:$PATH"
```

### 2.3 任意ツールの調査結果（現段階では未導入）

- **.NET SDK**: 未導入。Ubuntu 26.04 標準リポジトリに `dotnet-sdk-10.0` あり。Unity または Godot (C# 版) を採用した場合に導入を検討する（GDScript のみなら不要）。
- **ゲームエンジン（Unity / Godot）**: 次フェーズで選定・導入予定（現時点では未導入）。
- **Syncthing**: 未導入。Ubuntu 26.04 標準リポジトリに `syncthing` あり。現時点では導入・有効化・ポート開放は行っていない。

## 3. 既存サービス・ネットワークへの配慮

- 本サーバー上の既存サービス（SSH、Tailscale、その他常駐サービス）の停止・再起動、ファイアウォール設定の変更、新規ポート開放は一切行っていない。
- 固有のサービス一覧・ポート・ネットワーク情報はローカル専用の `Docs/ENVIRONMENT.local.md` で管理する。

## 4. Git / GitHub リポジトリ設定状況

- **デフォルトブランチ**: `main`
- **ローカル Git 設定（`git config --local`）**: リポジトリローカルのみに `user.name` および GitHub noreply メールアドレス（`user.email`）を設定。グローバル設定は変更していない。
- **リモートリポジトリ**: GitHub プライベートリポジトリ `SakuraMochi17/driving-game`（`origin`、HTTPS 経由）
- **Git LFS**: `git lfs install --local` でリポジトリローカルのフック・フィルターを有効化済み
- **`.gitignore`**: 機密ファイル（`.env`, `secrets/`, `private/`, `*.local.md` 等）、Unity / Godot キャッシュ、Syncthing 競合ファイル、Python / Node.js 生成物を除外
- **`.gitattributes`**: テキストの改行コード統一（`LF`、Windows スクリプトのみ `CRLF`）および 3D モデル・テクスチャ・音声・動画・フォント等の Git LFS ルールを設定済み
- **大容量バイナリアセット管理方針**: 追加前に `.gitattributes` の対象およびファイル容量を確認し、Git LFS で管理してリポジトリ本体の肥大化を防ぐ

## 5. リモート開発環境

- **SSH + Tailscale**: 鍵認証による SSH 接続と Tailscale 経由の安全なリモートアクセスが利用可能（新規ポートのインターネット公開なし）。
- **リモートエディタ / tmux**: VS Code Remote-SSH・Antigravity・`tmux` を利用し、切断耐性のある開発セッションを維持できる。

## 6. Windows PC との連携・同期方針

- **現在の標準方式**: **Git（GitHub プライベートリポジトリ + Git LFS）** による連携を採用。詳細なセットアップおよび運用手順は `Docs/WINDOWS_SETUP.md` を参照。
- **基本ワークフロー**: Linux サーバー（実装・コミット・push）→ Windows PC（pull・実行・描画・プレイテスト）。
- **Syncthing（将来検討・現時点では未導入）**: 将来リアルタイム同期が必要になった場合のみ検討する。導入時は `.git` や Unity / Godot キャッシュを `.stignore` で必ず除外し、Tailscale 経由の限定接続とする。

---

## 7. フェーズ別 構築・検証記録

### 7.1 Phase 1.5（2026-12-03 完了）

- 基本開発ツール群の動作・バージョン確認
- プロジェクトローカルでの Git LFS 有効化（`git lfs install --local`）
- `.gitignore` / `.gitattributes` の動作検証
- 対話 / 非対話シェルにおける Node.js・Codex CLI の `PATH` 差異検証
- 読み取り専用の環境チェックスクリプト `Tools/check-environment.sh` の作成・動作確認

### 7.2 Phase 2（2026-12-03 完了）

- GitHub CLI（`gh`）の認証確認と GitHub ユーザー情報確認
- 環境固有情報（ホスト名・内部 IP・ポート・既存サービス一覧・端末名等）をローカル専用の `Docs/ENVIRONMENT.local.md` に分離し、`.gitignore`（`*.local.md`）で追跡対象外に設定
- Windows 側連携手順書 `Docs/WINDOWS_SETUP.md` を新規作成
- `AGENTS.md` に拠点分担・機能単位管理・動作未確認明記・Windows テスト手順・GitHub push 方針・Git LFS 容量確認・機密送信禁止ルールを追記
- リポジトリローカルの Git ユーザー設定（`git config --local`）を実施し、初回コミット（`chore: initialize game development project`）を作成
- GitHub プライベートリポジトリ `SakuraMochi17/driving-game` を作成し、`origin` 設定・`main` ブランチ push・Private 公開範囲およびローカル/リモートコミット一致を確認

### 7.3 未実施・次フェーズ以降の事項

- **ゲームエンジン（Unity / Godot）の選定・導入および `.NET SDK` の要否判断**（次フェーズで実施）
- **Windows PC 実機での clone・`git lfs pull`・プレイテスト環境の動作確認**（`Docs/WINDOWS_SETUP.md` に従い Windows 側で実施予定）
- **外出先ネットワークからの実 SSH + Tailscale 接続テスト**（未検証）
- **Syncthing の導入**（現時点では未導入・必要時のみ将来検討）
