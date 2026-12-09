# LineMessenger_Wine
LineMessenger_Wine

本專案是為了解決 64bit LineInst.exe 需要簽署認證的痛點進行一鍵簽署的工具，
只需要貼上 Bottles 容器的 Windows 資料夾路徑自行簽署後就可以正常執行 64bit Line Windows 程式。

執行前請先授權 sh 檔案可執行 （也可使用圖形操作)
chmod +x fix_line_wine.sh
之後直接執行
./fix_line_wine.sh

會跳出圖形界面要你選取 Windows 資料夾
(我建議關掉直接採用貼上路徑即可)

安裝 LineInst.exe 建議先安裝 cjkfonts 的相依套件
部份顯卡不支援圖形繪出（閃退）
設定酒瓶把 DXVK 停用可解。


2026/12/9更新：
---
    ## 🪟 修復 LINE 陰影／黑框永遠置頂問題（免虛擬桌面）
    
    在 Linux 下透過 Wine 執行 LINE PC 版時，LINE 會建立 8 個獨立的
    `override_redirect` 陰影子視窗（Wine Bug #43030），導致：
    - 陰影或黑框**永遠浮在瀏覽器或其他應用程式最上層**；
    - 關閉桌面合成器時，LINE 四周出現一圈**實心黑框**。
    
    更新提供**免虛擬桌面**的輕量修復工具，可保留原本的**拖曳傳檔**、**複製
    貼上圖片**與**獨立聊天視窗**操作體驗，且**免安裝額外套件**（僅需系統內建
    `python3` 與 `libX11`）。

    ### 適用環境
    - ✅ **X11 桌面環境**（XFCE、Cinnamon、MATE、KDE X11、i3 等）
    - ✅ **Wayland 桌面環境**（GNOME、KDE Plasma 6、Hyprland 等，Wine 預設
    XWayland 模式）
    - ℹ️ 使用 Wine 原生 Wayland 驅動（無 XWayland）時會自動略過，不影響啟動

    ### 使用方式
    
    #### 方式 A：新安裝使用者（推薦）
    直接使用最新版管理工具 **`setup-line-native-v7.3.sh`**：
    ```bash
    chmod +x setup-line-native-v7.3.sh
    ./setup-line-native-v7.3.sh
  • 執行 [1] 搬運與設定 Prefix 時會自動內建去除陰影功能；
  • 既有使用者也可從主選單選 [3] 一鍵啟用或移除。

  方式 B：已安裝 LINE 或仍使用 Flatpak Bottles 的使用者（獨立工具）

  下載並執行獨立修復工具 fix_line_shadow.sh：
    chmod +x fix_line_shadow.sh
    ./fix_line_shadow.sh

  提供 4 種模式：
  1. 自動掃描 ~/Wine/*/run-line.sh（支援 LINE 多開）並掛載修復，立即生效
  2. 手動指定其他路徑的 run-line.sh
  3. 為 Flatpak Bottles 使用者設定開機自動常駐（--daemon）
  4. 一鍵完整移除並還原原始腳本

    ---

    ### 🇯🇵 日本語版（README / リリースノート）
    
    ```markdown
    ## 🪟 LINE
    の影・黒枠が常に最前面に表示される問題の修正（仮想デスクトップ不要）

    Linux 上の Wine で LINE PC 版を起動すると、LINE が生成する 8 個の
    `override_redirect` 影用サブウィンドウ（Wine Bug
    #43030）により、以下の問題が発生する場合があります：
    - 影や黒枠が**ブラウザなど他アプリの最前面に常に浮かび続ける**
    - コンポジタ無効時に LINE ウィンドウの周囲に**黒い枠**が表示される

    本ツールは **Wine の仮想デスクトップを使わずに**
    影サブウィンドウだけを自動で非表示にします。**ファイルのドラッグ＆ドロッ
    プ送信**、**画像のコピー＆ペースト**、**個別トークウィンドウ**をそのまま
    快適に利用でき、追加パッケージも不要です（標準の `python3` と `libX11`
    のみ）。
    
    ### 対応環境
    - ✅ **X11 デスクトップ全般**（XFCE / Cinnamon / MATE / KDE X11 など）
    - ✅ **Wayland デスクトップ**（GNOME / KDE Plasma 6 / Hyprland 等、Wine
    既定の XWayland モード）
    - ℹ️ Wine ネイティブ Wayland 駆動（XWayland
    未使用）時は自動でスキップされ安全に動作します

    ### 使い方
    
    #### 方法 A：新規セットアップ（推奨）
    最新版管理ツール **`setup-line-native-v7.3-JP.sh`** を実行してください：
    ```bash
    chmod +x setup-line-native-v7.3-JP.sh
    ./setup-line-native-v7.3-JP.sh
  • [1] Prefix の移行と設定 で影の自動非表示が標準で組み込まれます。
  • 既存環境でもメニュー [3] からワンクリックで有効化・解除できます。

  方法 B：既存環境・Flatpak Bottles ユーザー向け（単体ツール）

  単体修復ツール fix_line_shadow-JP.sh を実行してください：
    chmod +x fix_line_shadow-JP.sh
    ./fix_line_shadow-JP.sh
  • [1] ~/Wine/*/run-line.sh
  を自動検出して適用（複数アカウント対応・即時反映）
  • [2] 任意の run-line.sh パスを手動指定して適用
  • [3] Flatpak Bottles 向けにログイン時自動起動（--daemon）を設定
  • [4] 修復の完全アンインストール・復元

    
    ---

    ### 🇺🇸 English Version (README / Release Notes)

    ```markdown
    ## 🪟 Fix Floating LINE Shadow / Black Border Always-on-Top (No Virtual
    Desktop Needed)

    When running LINE PC under Wine on Linux, LINE creates 8 separate
    `override_redirect` drop-shadow helper windows (Wine Bug #43030), which
    can cause:
    - Window shadows or outlines to **stay permanently on top of all other
    apps**;
    - A **solid black border** around LINE when desktop compositing is
    disabled.

    This fix automatically hides only those shadow helper windows **without
    requiring a Wine virtual desktop** — keeping native **drag-and-drop file
    sharing**, **image copy/paste**, and **pop-out chat windows** intact.
    Zero extra dependencies required (uses built-in `python3` and `libX11`).

    ### Supported Environments
    - ✅ **X11 desktops** (XFCE, Cinnamon, MATE, KDE X11, i3, etc.)
    - ✅ **Wayland desktops** (GNOME, KDE Plasma 6, Hyprland, etc., via
    Wine's default XWayland mode)
    - ℹ️ Automatically no-ops cleanly if Wine runs in pure native Wayland
    mode (no `DISPLAY`)

    ### Usage

    #### Option A: Fresh Setup (Recommended)
    Run the updated **`setup-line-native-v7.3-EN.sh`**:
    ```bash
    chmod +x setup-line-native-v7.3-EN.sh
    ./setup-line-native-v7.3-EN.sh

  • Option [1] automatically embeds the shadow fix into run-line.sh.
  • Existing users can also use menu option [3] to enable or remove the fix
  anytime.

  Option B: Existing Installations & Flatpak Bottles Users (Standalone Tool)

  Download and run fix_line_shadow-EN.sh:

    chmod +x fix_line_shadow-EN.sh
    ./fix_line_shadow-EN.sh

  Features:

  1. Auto-scan and patch all ~/Wine/*/run-line.sh scripts (multi-account
  supported, takes effect immediately)
  2. Manually patch a custom run-line.sh path
  3. Set up an XDG autostart background daemon (--daemon) for Flatpak
  Bottles users
  4. Clean one-click uninstall and script restoration

