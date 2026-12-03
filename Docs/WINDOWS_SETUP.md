# WINDOWS_SETUP.md — Windows PC 側セットアップ・連携手順

本ドキュメントは、Windows PC から本プロジェクト（`driving-game`）を clone し、Linux 開発サーバーと GitHub（プライベートリポジトリ + Git LFS）経由で連携するための手順書です。

> **基本運用方針**:
> - **実装・仕様管理・AI コード生成**: Linux 開発サーバーで行う
> - **ゲームの実行・3D 描画・プレイテスト**: Windows PC で行う
> - **同期方式**: 現時点では **Git（GitHub プライベートリポジトリ + Git LFS）のみ** を使用する（Syncthing は未導入）
> - **ゲームエンジン（Unity / Godot）・.NET SDK**: 次のフェーズで選定・導入予定のため、本手順書では対象外とする

---

## 1. 必要なソフトウェア

Windows PC に以下を導入してください。

| ソフトウェア | 用途 | 導入方法（例） |
| :--- | :--- | :--- |
| **Git for Windows** | リポジトリの clone / pull / push（Git Credential Manager および Git LFS 同梱） | `winget install --id Git.Git -e` または公式サイト |
| **Git LFS** | 3D モデル・テクスチャ・音声等の大容量アセット管理（Git for Windows インストール時に同梱選択可） | `winget install --id GitHub.GitLFS -e` または公式サイト |
| **GitHub CLI (`gh`)** | GitHub 認証・リポジトリ操作の簡略化（推奨） | `winget install --id GitHub.cli -e` または公式サイト |
| **VS Code**（任意） | ドキュメント確認・軽微な設定確認・Remote-SSH によるサーバー接続 | `winget install --id Microsoft.VisualStudioCode -e` |

インストール後、PowerShell またはコマンドプロンプトを再起動し、バージョンを確認します。

```powershell
git --version
git lfs version
gh --version
```

---

## 2. GitHub 認証手順

本リポジトリは **Private リポジトリ** であるため、clone 前に GitHub 認証が必要です。

### 方法 A: GitHub CLI（`gh`）を使う方法（推奨）

```powershell
gh auth login
```

対話プロンプトでは以下を選択してください。

1. Account: `GitHub.com`
2. Preferred protocol for Git operations: `HTTPS`
3. Authenticate Git with your GitHub credentials?: `Yes`
4. How would you like to authenticate?: `Login with a web browser`

認証後、以下でログイン状態を確認します（アカウント名が `SakuraMochi17` であること）。

```powershell
gh auth status
```

### 方法 B: Git Credential Manager（GCM）を使う方法

`gh` を使用しない場合でも、Git for Windows に同梱の Git Credential Manager が `git clone` 実行時にブラウザ認証画面を自動で開きます。`SakuraMochi17` アカウントでサインインしてください。

> **注意**: パーソナルアクセストークン（PAT）や認証情報をプロジェクト内のファイルやドキュメントに保存しないでください。

---

## 3. Git LFS の設定

clone を実行する **前に**、Windows PC 側で Git LFS を有効化します（初回のみ）。

```powershell
git lfs install
```

`Git LFS initialized.` と表示されれば完了です。以下でフィルター設定が有効になっていることを確認できます。

```powershell
git lfs env
```

---

## 4. プロジェクトの clone 方法

日本語やスペースを含まない短いパス（例: `C:\dev\` や `D:\projects\`）への clone を推奨します（Windows の最大パス長制限やゲームエンジンのビルドトラブルを防ぐため）。

```powershell
mkdir C:\dev
cd C:\dev

# GitHub CLI を使う場合
gh repo clone SakuraMochi17/driving-game

# または git コマンドを直接使う場合
git clone https://github.com/SakuraMochi17/driving-game.git
```

clone 後、プロジェクトディレクトリへ移動し、リポジトリローカルの Git ユーザー設定と LFS 状態を確認します。

```powershell
cd C:\dev\driving-game

# リポジトリローカルにコミット用ユーザー情報を設定（グローバル設定を変更しない場合）
git config --local user.name "SakuraMochi17"
git config --local user.email "127027577+SakuraMochi17@users.noreply.github.com"

# Git LFS の追跡対象と状態を確認
git lfs status
git status
```

---

## 5. Linux サーバーから push された変更を取得する方法

Linux 開発サーバー側で実装・push された変更を Windows PC に取り込み、プレイテストを行う基本手順です。

```powershell
cd C:\dev\driving-game

# 1. Windows 側に未コミットの変更が残っていないか確認
git status

# 2. 最新コミットを fast-forward で取得（意図しないマージコミットを防止）
git pull --ff-only origin main

# 3. Git LFS 管理対象の大容量アセットを確実に取得
git lfs pull
```

> **重要**: 将来 Unity や Godot を導入した後は、**ゲームエンジンのエディタを閉じた状態で `git pull` を実行する** ことを推奨します。エディタを開いたままファイルが書き換わると、メタファイルやシーンの再生成で意図しない差分が発生することがあります。

---

## 6. Windows 側で変更した内容をサーバーへ反映する方法

基本は Linux サーバー側で実装しますが、Windows 側のゲームエンジン上で行ったシーン調整・インスペクタ設定・アセット調整などを反映したい場合は、以下の手順で行います。

### Windows 側の操作

```powershell
cd C:\dev\driving-game

# 1. 最新の main を取得していることを確認
git pull --ff-only origin main

# 2. 変更内容と不要ファイル・機密情報が含まれていないかを確認
git status
git diff

# 3. 大容量アセットを追加した場合は LFS 対象になっているか確認
git lfs status

# 4. 変更をステージングしてコミット
git add <対象ファイル>
git commit -m "feat: <変更内容の要約>"

# 5. GitHub へ push
git push origin main
```

※ 大きな変更や実験的な調整を行う場合は、機能ブランチ（例: `git checkout -b feat/windows-scene-tweak`）で作業して push し、確認後に `main` へ統合してください。

### Linux 開発サーバー側の操作

Windows 側から push した後、Linux サーバー側で以下を実行して同期します。

```bash
git pull --ff-only origin main
git lfs pull
```

---

## 7. Git の競合を防ぐための運用ルール

1. **片方向ワークフローを基本にする**
   - 原則として **Linux サーバー（実装・AI 編集）→ GitHub → Windows PC（取得・実行・プレイテスト）** の流れで運用します。
2. **同時編集をしない**
   - Linux サーバー側で作業している間は、Windows 側で同じファイルを編集・保存しないでください。
3. **作業開始前に必ず `git status` と `git pull --ff-only` を実行する**
   - 常に最新の履歴から作業を開始し、手元に不要な差分が残っていないか確認します。
4. **変更は機能単位で小さくコミットする**
   - 一度に大量のファイルや複数機能を混ぜてコミットしないことで、万一の競合や切り戻しを容易にします。
5. **エディタ起動中の同期を避ける**
   - Unity / Godot 導入後は、大きな変更を取り込む前にエディタを終了してください。
6. **OS 間の差異に注意する**
   - 改行コードは `.gitattributes` で統一されています（テキストは `LF`、`.bat`/`.cmd`/`.ps1` のみ `CRLF`）。
   - Linux はファイル名の大文字・小文字を区別し、Windows は区別しません。大文字小文字だけが異なる同名ファイルを作成しないでください。
   - Windows で禁止されている文字（`< > : " / \ | ? *`）や予約名（`CON`, `PRN`, `AUX`, `NUL` 等）をファイル名に使用しないでください。

---

## 8. Unity および Godot のキャッシュを Git 管理しない理由

本リポジトリの `.gitignore` では、Unity の `Library/`・`Temp/`・`Obj/`・`Logs/`・`UserSettings/` や、Godot の `.godot/`・`.import/`・`.mono/` などのキャッシュディレクトリを明示的に除外しています。これらを Git 管理しない理由は以下のとおりです。

1. **自動再生成される派生データであるため**
   - プロジェクトを開いた際に、元のアセットや設定ファイルからエンジンが自動で再構築します。ソース（元データ）ではないためバージョン管理する意味がありません。
2. **容量が非常に大きくリポジトリが肥大化するため**
   - 特に Unity の `Library/` や Godot の `.godot/` には、インポート済みテクスチャ・シェーダーキャッシュ・コンパイル成果物が大量に生成され、数 GB 以上に達することがあります。
3. **環境依存であり他環境での不具合原因になるため**
   - OS（Linux / Windows）、GPU ドライバ、エンジン小バージョン、ローカルパスに依存したデータが含まれるため、別マシンに共有すると破損や再インポートエラーの原因になります。
4. **編集のたびに大量のバイナリ差分が発生し競合するため**
   - シーンを開いただけでもキャッシュファイルが更新されるため、毎回無意味な差分や解決不能なバイナリ競合が発生します。
