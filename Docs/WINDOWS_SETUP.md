# WINDOWS_SETUP.md — Windows PC 側セットアップ・プレイテスト手順

本ドキュメントは、Windows PC に Linux 開発サーバーと完全に同じバージョンの Godot Engine を導入し、GitHub プライベートリポジトリから `driving-game` を取得してプレイテストするための手順書です。

> **基本運用方針**:
> - **実装・仕様管理・AI コード生成・ヘッドレステスト**: Linux 開発サーバーで行う
> - **ゲームの実行・3D 描画・プレイテスト**: Windows PC で行う
> - **同期方式**: 現時点では **Git（GitHub プライベートリポジトリ + Git LFS）のみ** を使用する（Syncthing は未導入）

---

## 1. 必要なソフトウェア

Windows PC に以下を導入してください。

| ソフトウェア | 用途 | 導入方法（例） |
| :--- | :--- | :--- |
| **Git for Windows** | リポジトリの clone / pull / push | `winget install --id Git.Git -e` または公式サイト |
| **Git LFS** | 大容量アセット管理（Git for Windows 同梱可） | `winget install --id GitHub.GitLFS -e` または公式サイト |
| **GitHub CLI (`gh`)** | GitHub 認証・リポジトリ操作（推奨） | `winget install --id GitHub.cli -e` または公式サイト |
| **Godot Engine `4.7.2-stable` (Standard 版)** | ゲームの実行・3D 描画・プレイテスト | 次節の公式リリースから手動取得（**Linux 側と完全一致のバージョンを使用**） |

---

## 2. Linux 側と完全に同じ Godot バージョンの入手方法

Linux 開発サーバーには **Godot Engine `4.7.2-stable`（Standard 版・非 .NET 版）** を導入しています。シーンやプロジェクト設定の互換性を保つため、Windows 側も必ず同一バージョンを使用してください。

1. 公式 GitHub リリースページを開く:
   - `https://github.com/godotengine/godot/releases/tag/4.7.2-stable`
2. 以下の **Standard 版（非 .NET 版）** をダウンロードする:
   - ファイル名: `Godot_v4.7.2-stable_win64.exe.zip`
   - ※ `mono` と付く .NET 版ではない方を選んでください。
3. （推奨）PowerShell で SHA512 チェックサムを検証する:
   ```powershell
   Get-FileHash .\Godot_v4.7.2-stable_win64.exe.zip -Algorithm SHA512
   ```
   先頭・末尾が公式 `SHA512-SUMS.txt` の値と一致することを確認します:
   `83decd58fdf67b9d657958a1ae6bf1929c20785315a81effe245874cdc57acb709bf868e00778a96984338c1b29dafdb453c6847747694621c6ecf5da2259993`
4. ZIP を展開し、任意のツール用フォルダ（例: `C:\Tools\Godot\4.7.2-stable\`）に配置します。
   - **重要**: 展開した実行ファイルを `driving-game` リポジトリ内には置かないでください。
   - 同梱の `Godot_v4.7.2-stable_win64_console.exe` を使うと、エラーログをコンソールで確認しやすくなります。

---

## 3. GitHub 認証と Git LFS の設定

### 3.1 GitHub 認証（初回のみ）

本リポジトリは Private リポジトリのため認証が必要です。

```powershell
gh auth login
```

対話プロンプトでは `GitHub.com` → `HTTPS` → `Yes`（Authenticate Git）→ `Login with a web browser` を選択し、`SakuraMochi17` でログインします。

```powershell
gh auth status
```

### 3.2 Git LFS の有効化（clone 前に初回のみ）

```powershell
git lfs install
git lfs version
```

---

## 4. GitHub からの clone と Git LFS アセット取得

日本語やスペースを含まない短いパス（例: `C:\dev\`）への clone を推奨します。

```powershell
mkdir C:\dev
cd C:\dev

# Private リポジトリを clone
gh repo clone SakuraMochi17/driving-game
# または: git clone https://github.com/SakuraMochi17/driving-game.git

cd C:\dev\driving-game

# リポジトリローカルの Git ユーザー設定（グローバル設定を変更しない場合）
git config --local user.name "SakuraMochi17"
git config --local user.email "127027577+SakuraMochi17@users.noreply.github.com"

# Windows 側の標準追跡ブランチ（develop）へ切り替え
git fetch origin --tags
git checkout -b develop origin/develop

# Git LFS 管理対象アセットを取得・確認
git lfs pull
git lfs status
```

---

## 5. `Game/project.godot` のインポートとエディタからの実行

1. `Godot_v4.7.2-stable_win64.exe`（またはログ確認用 `Godot_v4.7.2-stable_win64_console.exe`）を起動します。
2. プロジェクトマネージャー画面で **「インポート (Import)」** をクリックします。
3. `C:\dev\driving-game\Game\project.godot` を選択し、**「インポートして編集 (Import & Edit)」** をクリックします。
4. 初回読み込み時に `Game/.godot/` キャッシュが自動生成されます（`.gitignore` により Git 追跡対象外です）。
5. エディタが開いたら、右上の **再生ボタン（▶）** または **`F5` キー** を押してメインシーン（`res://scenes/world/main_test_world.tscn`）を実行します。

---

## 6. 操作方法（v0.0.5）

初期状態は **`P` レンジ・エンジン停止（`OFF`）** です。走り出すには **`I`（またはゲームパッド `Y`）でエンジン始動 → `S`（または `LT`）を押しながら `E`（または `RB`）を 3 回押して `D` レンジへ** 切り替えてください。

キーボードとゲームパッド（Xbox 系コントローラー基準）はシームレスに自動切替されます。コントローラー切断時は入力が即座にゼロリセットされます（ステアリングコントローラーの本格対応は将来課題）。

### 6.1 通常操作（キーボード / Xbox 系ゲームパッド）

| 動作 | キーボード | ゲームパッド（Xbox 基準） | 備考 |
| :--- | :--- | :--- | :--- |
| エンジン始動 / 停止 | `I` | `Y` | 燃料切れ時・給油中は始動不可 |
| シフト操作（P 方向 / D 方向） | `Q` / `E` | `LB` / `RB` | `P <-> R <-> N <-> D` |
| アクセル | `W`（または `↑`） | `RT`（アナログ） | デッドゾーン `0.06`、P/N で空ぶかし |
| フットブレーキ | `S`（または `↓`） | `LT`（アナログ） | デッドゾーン `0.06`、P 解除時は保持必須 |
| ステアリング（左 / 右） | `A` / `D`（または `←` / `→`） | 左スティック（アナログ） | デッドゾーン `0.12` |
| パーキングブレーキ | `Space` | `X` | P レンジのパーキングロックとは独立 |
| 給油メニュー開閉 / 施設利用 | `F` | `A` | 給油エリア内で開閉（給油中は閉じない） |
| 給油キャンセル / メニューを閉じる | （UI ボタン） | `B` | 給油中は途中キャンセル、非給油中は閉じる |
| カメラ視点切り替え | `C` | 右スティック押し込み | 後方追従 `Chase` ↔ 運転席 `Driver` |
| 車両リセット | `R` | — | 初期位置へ復帰（**燃料残量は回復しない**） |
| ポーズ / 再開 | `Esc` | `Start (Menu)` | ポーズ中は物理・燃料消費・給油すべて停止 |

### 6.2 開発用テストキー（通常プレイでは未押下なら影響なし）

| キー | 動作 |
| :--- | :--- |
| `F6` | 燃料残量を `5 L`（残量低下警告 `LOW FUEL` 確認用）に設定 |
| `F7` | 燃料消費倍率を切替（`1x -> 20x -> 100x`、1x 以外では HUD に `[DEV Fuel xN]` 表示） |
| `F8` | 燃料切れ（`0 L`・自動エンジン停止）を再現 |
| `F9` | 開発用緊急給油（`+10 L`） |

---

## 7. プレイテスト項目（v0.0.5）

Linux サーバーのヘッドレステスト（全 80 アサーション PASS）では確認できない **実機の音質・音量・運転感覚・AT 変速フィール・実ゲームパッド操作感・給油 UI 視認性・Godot 終了後の Git 差分** を中心に確認してください。

1. **起動直後・バージョン表示・デバッグ入力 HUD**:
   - HUD 左上に `v0.0.5 (Godot 4.7.2)`、燃料計（`40.0 / 40.0 L (100%)`）・推定航続距離（約 `740 km`）・デバッグ入力表示（`Input [Keyboard]: Thr 0% | Brk 0% | Str 0.00`）が重なりなく見やすく表示されるか。
2. **AT 変速制御の改善（v0.0.4 要望対応）**:
   - **通常走行**: ハーフスロットル（ゲームパッド `RT` 25〜50%）またはキーボードの緩やかな操作で、高回転まで引っ張りすぎず早めにシフトアップするか。
   - **全開加速**: `W` または `RT 100%` で滑らかに加速（2 秒約 35〜37 km/h 相当）し、70 km/h 付近で `D3` へ上がりハンチング（ギアのバタつき）が起きないか。
   - **60〜70 km/h 平坦路 4 速巡航**: 平坦直線で 60〜70 km/h 程度を維持すると `D4`（約 `2000〜2200 rpm`）へ入り安定巡航できるか（アナログ巡航・キーボード `W` 断続操作の双方）。
   - **キックダウン＆急停車後発進**: `D4` 巡航から全開保持すると `D3` へキックダウンするか。また高速走行から急停車した直後に `D1` へ即復帰し、違和感なく再発進できるか。
3. **燃料消費・燃費・燃料カット・燃料切れ・ポーズ制御**:
   - アイドリング時に `INST: 0.70 L/h` 程度で消費し、P/N 空ぶかしや全開加速で消費が増えるか。
   - 高速走行中にアクセルを離すとエンジンブレーキ中に `INST: FUEL CUT` 表示になり消費が止まるか。
   - `F7` で `20x` / `100x` 倍率にして走行し、平均燃費・推定航続距離が急激に暴れず滑らかに変化するか。
   - `F6` で `LOW FUEL` 警告、`F8` で燃料切れ自動停止＋`EMPTY FUEL` 警告＋再始動拒否メッセージが出るか。`R` リセットで燃料が回復しないか。
   - `Esc`（または `Start`）でポーズ中に燃料消費および給油進行が完全に止まるか。`F9` で緊急給油できるか。
4. **ガソリンスタンド＆給油システム**:
   - スタート地点から南東・南北道路の東側ロードサイド（`x=22, z=58` 付近）の `Kaze Central Gas Station` の 3D 見た目（キャノピー・給油機 2 台・価格看板 `¥175 / L`）と進入しやすさを確認する。
   - 給油エリア進入時に案内バナーが他 HUD と重ならず表示され、未達条件（走行中・D レンジ・エンジン ON・満タン）が分かりやすく表示されるか。
   - 停車・`P` レンジ・エンジン `OFF`・残量減少の状態で `F`（または `A`）から給油 UI を開き、`+5L / +10L / +20L / Full Tank` の給油進行・仮料金表示・給油中の操作ロック（始動/シフト/発進不可）・途中キャンセル（途中分保持）が自然に動作するか。
5. **ゲームパッド実機操作（Xbox 系コントローラー接続時）**:
   - `RT` / `LT` / 左スティックのデッドゾーンに引っ掛かりやドリフトがなく、25% / 50% / 75% / 100% のアクセル開度で加速・変速・燃費の差を体感できるか（デバッグ入力 HUD の数値と一致するか）。
   - `LB/RB`（シフト）、`Y`（エンジン）、`X`（パーキングブレーキ）、`A/B`（給油メニュー/キャンセル）、`右スティック押し込み`（カメラ）、`Start`（ポーズ）が快適に動作するか。
   - キーボードとゲームパッドを交互に操作した際、およびコントローラーを切断した際に安全にゼロリセット・切替されるか。
6. **サウンド・既存機能回帰・Godot 終了後の Git 差分**:
   - 始動・アイドル・走行・停止・ロードノイズ・風切り音に音割れ・音飛びがないか（エンジン音の人工的質感の本格改善は将来フェーズ予定）。
   - 横転対策、運転席カメラ固定、ステアリング非貫通、ブレーキ/バックランプ、パーキングブレーキ警告灯に回帰がないか。
   - Godot エディタ終了後に PowerShell で `git status` を実行し、`Game/project.godot` 等に不要な差分が出ていないか確認する。

---

## 8. エラーログの取得方法

問題やエラーが発生した場合は、以下のいずれかでログを取得して Linux 側での修正に共有してください。

1. **Godot エディタ内のパネル**:
   - エディタ下部の **「出力 (Output)」** タブおよび **「デバッガ (Debugger) → エラー (Errors)」** タブの内容をコピーする。
2. **コンソール付き実行ファイルで起動**:
   - `Godot_v4.7.2-stable_win64_console.exe` から起動すると、黒いコンソールウィンドウに標準出力・エラーがリアルタイム表示される。
3. **ログファイルから直接取得**:
   - Godot の既定ログ出力先:
     `%APPDATA%\Godot\app_userdata\driving-game (v0.0.5)\logs\godot.log`（バージョンによりフォルダ名の末尾が変化します）

---

## 9. Linux 側からの変更を反映する方法（`develop` 運用・バッチファイル対応）

本プロジェクトのブランチ運用は以下のとおりです。

- **`main`**: 動作確認済みの安定版
- **`develop`**: Windows PC でプレイテストする最新開発版（**Windows 側の標準追跡ブランチ**）
- **`feature/*`**: 個別機能の実装・検証用ブランチ
- **`v*` タグ**: バージョンごとの記録（例: `v0.0.1`）

### 方法 A: バッチファイルでワンクリック更新（推奨）

1. Godot エディタを閉じる。
2. エクスプローラーで `C:\dev\driving-game\Tools\update-windows.bat` をダブルクリックする（未コミット変更がある場合は自動停止するため安全です）。
3. `Update complete!` と最新コミットが表示されたら、Godot を開いて `F5` でプレイテストする。

### 方法 B: PowerShell で手動更新する場合

初回のみ（`prototype/godot` 等から `develop` へ切り替える場合）:

```powershell
cd C:\dev\driving-game
git fetch origin --tags
git checkout -b develop origin/develop
git lfs pull
```

2 回目以降（すでに `develop` ブランチにいる場合）:

```powershell
cd C:\dev\driving-game
git status
git pull --ff-only origin develop
git lfs pull
```

※ Windows 側で変更を行いたい場合や、安定版を確認したい場合（`git checkout main`）も、必ず `git status` で作業ツリーがクリーンであることを確認してください。

---

## 10. Windows 側での変更反映と競合防止ルール

- **基本運用**: 原則として **Linux サーバー（実装）→ GitHub → Windows PC（pull・プレイテスト）** の片方向ワークフローとし、両環境での同時編集を行わない。
- **Windows 側で修正した場合**: `git status` / `git diff` で機密情報や不要ファイルがないことを確認 → `git add` → `git commit` → `git push origin <作業ブランチ名>` 後、Linux 側で `git pull --ff-only` を実行する。
- **Godot / Unity キャッシュを Git 管理しない理由**: `Game/.godot/`（Godot）や `Library/`・`Temp/`（Unity）は、元アセットから自動再生成される大容量かつ OS/GPU 環境依存の派生データであり、Git 管理するとリポジトリ肥大化・頻繁なバイナリ競合・他環境での破損原因になるため `.gitignore` で除外している。一方、リソース参照維持に必要な `*.gd.uid` 等は Git で管理する。
