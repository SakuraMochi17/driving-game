# WINDOWS_SETUP.md — Windows PC 側セットアップ・プレイテスト手順

本ドキュメントは、Windows PC に開発環境と完全に同じバージョンの Godot Engine を導入し、GitHub リポジトリ（`SakuraMochi17/driving-game`）からソースと Git LFS アセットを取得してプレイテストするための手順書です。

> **基本運用方針**:
> - **実装・仕様管理・AI コード生成・ヘッドレステスト**: Linux 開発環境で行う
> - **ゲームの実行・3D 描画・プレイテスト**: Windows PC で行う
> - **同期方式**: 現時点では **Git（GitHub リポジトリ + Git LFS）のみ** を使用する（Syncthing は未導入）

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

## 3. GitHub 認証（必要時）と Git LFS の設定

### 3.1 GitHub 認証（push・PR を行う場合のみ）

公開リポジトリの閲覧・clone のみであれば認証は不要です。push や Pull Request を行う場合のみ GitHub CLI で認証してください。

```powershell
gh auth login
```

対話プロンプトでは `GitHub.com` → `HTTPS` → `Yes`（Authenticate Git）→ `Login with a web browser` を選択し、ご自身の GitHub アカウントでログインします。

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

# リポジトリを clone
git clone https://github.com/SakuraMochi17/driving-game.git
# または GitHub CLI: gh repo clone SakuraMochi17/driving-game

cd C:\dev\driving-game

# （コミットを行う場合のみ）リポジトリローカルの Git ユーザー設定
git config --local user.name "<your-github-username>"
git config --local user.email "<your-email>"

# 最新開発版（develop）をプレイテストする場合（安定版 v0.0.4 を確認する場合は main のまま）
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
5. エディタが開いたら、右上の **再生ボタン（▶）** または **`F5` キー** を押してメインシーン（`res://scenes/ui/title_screen.tscn`）を実行します。タイトル画面から **「はじめから」**（または保存済みデータがある場合は **「つづきから」**）を選んでテストワールドへ入場してください。

---

## 6. 操作方法（v0.0.7）

初期言語は **日本語（JA）** です（タイトル画面またはポーズ画面の **「設定」** から日本語 / English をいつでも切り替え可能）。走行開始時の車両初期状態は **`P` レンジ・エンジン停止（`OFF`）** です。走り出すには **停車中・`P` レンジで `S`（または `LT`）を押しながら `I`（または `Y`）でエンジン始動 → `S`（`LT`）を押しながら `E`（`RB`）を 3 回押して `D` レンジへ** 切り替えてください（エンジン停止も停車中・`P` レンジが必要です）。

キーボードとゲームパッド（Xbox 系コントローラー基準）はシームレスに自動切替されます。キーボード `W` / `↑` のみ滑らかなアクセル開度補正が働き、ゲームパッド `RT` はアナログ入力そのまま反映されます。コントローラー切断時は入力が即座にゼロリセットされ、ポーズ・設定・給油メニュー開放中は運転入力が自動的に遮断されます（ステアリングコントローラーの本格対応は将来課題）。

### 6.1 通常操作（キーボード / Xbox 系ゲームパッド）

| 動作 | キーボード | ゲームパッド（Xbox 基準） | 備考 |
| :--- | :--- | :--- | :--- |
| エンジン始動 / 停止 | `I` | `Y` | 始動: 停車＋`P`＋ブレーキ必須 / 停止: 停車＋`P`必須 |
| シフト操作（P 方向 / D 方向） | `Q` / `E` | `LB` / `RB` | `P <-> R <-> N <-> D` |
| アクセル | `W`（または `↑`） | `RT`（アナログ） | キーボード開度補正あり / RT はアナログ（dz `0.06`） |
| フットブレーキ | `S`（または `↓`） | `LT`（アナログ） | デッドゾーン `0.06`、P 解除・始動時は保持必須 |
| ステアリング（左 / 右） | `A` / `D`（または `←` / `→`） | 左スティック（アナログ） | デッドゾーン `0.12` |
| パーキングブレーキ（トグル） | `Space` | `X` | 押下ごとに ON/OFF 切替（長押し非反転・P ロック独立） |
| ヘッドライト・テールランプ切替 | `L` | `D-Pad Up`（十字キー上） | ブレーキ/ハイマウント/バック/ウインカーと独立 |
| 左ウインカー / 右ウインカー | `Z` / `X` | `D-Pad Left` / `Right` | 独立点滅・反対側切替・同方向再押下で消灯 |
| ハザードランプ | `H` | `D-Pad Down`（十字キー下） | 左右同時点滅の ON/OFF |
| 給油メニュー開閉 / 施設利用・決定 | `F` | `A` | 給油エリア内で開閉、メニュー決定 |
| 給油キャンセル / 戻る・閉じる | （UI ボタン） | `B` | 給油中は途中キャンセル、非給油中は閉じる |
| カメラ視点切り替え | `C` | 右スティック押し込み | 後方追従 `Chase` ↔ 運転席 `Driver` |
| 道路復帰リセット | `R` | — | 最後の安全な道路地点（未記録時は初期地点）へ水平復帰・`P`＆PB ON（**燃料・所持金は回復しない**） |
| ポーズ / 再開 | `Esc` | `Start (Menu)` | ポーズ中は物理・燃料・給油・時計すべて停止 |
| 開発用詳細 HUD 表示切替 | `F3` | — | 通常時非表示。右上の FPS・入力・太陽/夜間・道路復帰デバッグ表示を切替 |
| 道路判定範囲可視化（開発用） | `F4` | — | 通常時非表示。内部道路判定セグメントの半透明オーバーレイを切替 |

※ タイトル画面・確認ダイアログ・ポーズ画面・設定画面（スライダー左右調整含む）・給油画面はすべてキーボード・マウス・ゲームパッド（十字キー/左スティック選択・`A` 決定・`B` 戻る/キャンセル・`Start` ポーズ）で操作可能です。

### 6.2 開発用テストキー（通常プレイでは未押下なら影響なし）

| キー | 動作 |
| :--- | :--- |
| `F3` | 開発用詳細 HUD（FPS・入力・太陽/夜間・道路復帰デバッグ情報）の表示 / 非表示を切替（初期非表示） |
| `F4` | 道路判定範囲可視化オーバーレイの表示 / 非表示を切替（初期非表示・追加コリジョンなし） |
| `F6` | 燃料残量を `5 L`（残量低下警告 `LOW FUEL` 確認用）に設定 |
| `F7` | 燃料消費倍率を切替（`1x -> 20x -> 100x`、1x 以外では詳細 HUD に表示） |
| `F8` | 燃料切れ（`0 L`・自動エンジン停止）を再現 |
| `F9` | 開発用緊急給油（`+10 L`） |
| `F10` / `Shift+F10` | 所持金 `+10,000 円` / 所持金を `500 円` に設定（残高不足テスト用、取引履歴非汚染） |
| `F11` / `Shift+F11` | ゲーム内時刻 `+2 時間` / 日付 `+1 日` |
| `F12` | 時間倍率を切替（`4x -> 60x -> 300x -> 4x`） |

---

## 7. プレイテスト項目（v0.0.7 リリース前修正・Windows 再実機検証チェックリスト）

v0.0.7 初回実機検証では **28 / 31 項目正常・昼夜 60 FPS 維持・Godot 終了後不要 Git 差分なし** を確認済みです。リリース前修正（Linux ヘッドレス自動テスト全 **125 / 125 アサーション PASS**）後の **再実機検証待ち項目（不具合 A/B/C および未確認の横転復帰）** を中心に確認してください。

1. **【再検証・不具合 A】道路復帰リセット（`R`）＆ F3/F4 デバッグ表示**:
   - 通常プレイ開始時に F3 詳細 HUD および F4 道路可視化オーバーレイが **非表示** になっているか。
   - 道路上を走行してから草地（道路外）へ出て `R` を押した際、草地に残らず **道路上の左側車線中央・進行方向合わせ・水平・埋没なし** で復帰し、`P` レンジ＋PB ON・燃料/所持金/ゲーム内時刻/走行距離が保持されるか。
   - 連続 `R` 押下やカーブ走行後の脱輪でも正常復帰するか。`F3` で道路判定・安全地点・前回復帰理由が表示され、`F4` で道路判定範囲オーバーレイが描画・切替できるか。
2. **【未確認項目】横転状態からの水平道路復帰**:
   - 障害物等を利用して横転・大きく傾いた状態から `R` を押し、水平姿勢で道路上へ復帰して再走行できるか。
3. **【再検証・不具合 B】パーキングブレーキ停車保持（平坦路・坂道・走行中）**:
   - 平坦路（D/R/N・エンジン ON/OFF）および西側スロープの上り坂・下り坂で PB ON＋アクセル OFF にした際、10 秒〜30 秒待っても微速ドリフトせず静止保持されるか。
   - 走行中に PB ON を押した際、瞬間停止せず自然減速して停止し、PB 解除後に違和感なく発進できるか。
4. **【再検証・不具合 C】実機 Xbox ゲームパッドでの全画面メニュー操作**:
   - タイトル画面・確認ダイアログ・ポーズメニュー・設定画面（言語切替および音量スライダーの左右調整）・給油画面（初期フォーカス・`A` で画面が閉じず給油開始・`B` でキャンセル/閉じる）のすべてがゲームパッドで操作でき、キーボード/マウス操作も維持されているか。
5. **【回帰確認】60 FPS・灯火類・キーボードアクセル・Git 差分**:
   - 昼夜 60 FPS 維持、全灯火（`L`/`S`/`R`/`Z`/`X`/`H`）と同時点灯、キーボード `W` の滑らかな立ち上がり、Godot 終了後の `git status`（`Game/project.godot` に不要差分がないこと）を確認する。

---

## 8. エラーログの取得方法

問題やエラーが発生した場合は、以下のいずれかでログを取得して Linux 側での修正に共有してください。

1. **Godot エディタ内のパネル**:
   - エディタ下部の **「出力 (Output)」** タブおよび **「デバッガ (Debugger) → エラー (Errors)」** タブの内容をコピーする。
2. **コンソール付き実行ファイルで起動**:
   - `Godot_v4.7.2-stable_win64_console.exe` から起動すると、黒いコンソールウィンドウに標準出力・エラーがリアルタイム表示される。
3. **ログファイルから直接取得**:
   - Godot の既定ログ・セーブ・設定出力先（バージョンによりフォルダ名の末尾が変化します）:
     - ログ: `%APPDATA%\Godot\app_userdata\driving-game (v0.0.7)\logs\godot.log`
     - 進行セーブ: `%APPDATA%\Godot\app_userdata\driving-game (v0.0.7)\saves\save_slot_0.json`（バックアップ `.bak`）
     - 設定ファイル: `%APPDATA%\Godot\app_userdata\driving-game (v0.0.7)\settings.cfg`

---

## 9. Linux 側からの変更を反映する方法（`develop` 運用・バッチファイル対応）

本プロジェクトの公開リポジトリ運用は以下のとおりです。

- **`main`**: 動作確認済みの安定版（安定版の節目ごとに `v*` タグおよび GitHub Releases を整備）
- **`develop`**: Windows PC でプレイテストする最新開発版（**Windows 側の標準追跡ブランチ**）
- **`feature/*` / `fix/*`**: 個別機能・不具合修正用ブランチ
- **`v*` タグ / Releases / Issues**: バージョン記録・リリース管理・課題追跡
- **セキュリティ・LFS**: Secret scanning / Push protection を有効化し、大容量アセットは Git LFS 無料枠（月 10 GB ストレージ・10 GB 帯域・1 ファイル上限 2 GB・予算 `$0`）を意識して管理します。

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
