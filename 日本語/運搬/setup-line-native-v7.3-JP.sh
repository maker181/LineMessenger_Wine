#!/bin/bash

# ==============================================================================
# LINE Native 移行・署名分離 + 複数Prefix共有 + 正方形アイコン修復 + 影の自動非表示 (v7.3)
# ==============================================================================

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

BASE_WINE_DIR="$HOME/Wine"
PRIMARY_LINE_DIR="$BASE_WINE_DIR/LINE"
BOTTLES_BASE="$HOME/.var/app/com.usebottles.bottles/data/bottles"
HELPER_DIR="$HOME/.local/bin"
HELPER_SCRIPT="$HELPER_DIR/line-hide-shadow.py"
MARKER_BEGIN="# >>> LineMessenger_Wine shadow-fix >>>"
MARKER_END="# <<< LineMessenger_Wine shadow-fix <<<"

HAS_ZENITY=false
if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v zenity &> /dev/null; then
    HAS_ZENITY=true
fi

# ------------------------------------------------------------------------------
# 共通関数：LINE の最前面固定影・黒枠を自動非表示にするスクリプト (X11 / XWayland 対応)
# ------------------------------------------------------------------------------
install_shadow_helper() {
    if ! command -v python3 &> /dev/null || ! python3 -c 'import ctypes; ctypes.CDLL("libX11.so.6")' 2>/dev/null; then
        echo -e "${YELLOW}ヒント: python3 または libX11.so.6 が見つからないため、影非表示スクリプトの導入をスキップします。${NC}"
        return 1
    fi

    mkdir -p "$HELPER_DIR"
    cat << 'PYEOF' > "$HELPER_SCRIPT"
#!/usr/bin/env python3
"""
Automatically hide LINE (Wine) floating override-redirect shadow windows.
Works on X11 and Wayland (XWayland, which Wine uses by default).
Solves Wine Bug #43030 without requiring a Wine virtual desktop.
"""

import argparse
import ctypes
import fcntl
import os
import select
import signal
import sys
import time

SUBSTRUCTURE_NOTIFY_MASK = 1 << 19
IS_VIEWABLE = 2
MAP_NOTIFY = 19
CONFIGURE_NOTIFY = 22
ANY_PROPERTY_TYPE = 0


class XWindowAttributes(ctypes.Structure):
    _fields_ = [
        ("x", ctypes.c_int), ("y", ctypes.c_int),
        ("width", ctypes.c_int), ("height", ctypes.c_int),
        ("border_width", ctypes.c_int), ("depth", ctypes.c_int),
        ("visual", ctypes.c_void_p), ("root", ctypes.c_ulong),
        ("c_class", ctypes.c_int), ("bit_gravity", ctypes.c_int),
        ("win_gravity", ctypes.c_int), ("backing_store", ctypes.c_int),
        ("backing_planes", ctypes.c_ulong), ("backing_pixel", ctypes.c_ulong),
        ("save_under", ctypes.c_int), ("colormap", ctypes.c_ulong),
        ("map_installed", ctypes.c_int), ("map_state", ctypes.c_int),
        ("all_event_masks", ctypes.c_long), ("your_event_mask", ctypes.c_long),
        ("do_not_propagate_mask", ctypes.c_long), ("override_redirect", ctypes.c_int),
        ("screen", ctypes.c_void_p),
    ]


class XClassHint(ctypes.Structure):
    _fields_ = [("res_name", ctypes.c_void_p), ("res_class", ctypes.c_void_p)]


class XMapOrConfigureEvent(ctypes.Structure):
    _fields_ = [
        ("type", ctypes.c_int), ("serial", ctypes.c_ulong),
        ("send_event", ctypes.c_int), ("display", ctypes.c_void_p),
        ("event", ctypes.c_ulong), ("window", ctypes.c_ulong),
    ]


class XEvent(ctypes.Union):
    _fields_ = [("type", ctypes.c_int), ("xmap", XMapOrConfigureEvent), ("pad", ctypes.c_long * 24)]


ERROR_HANDLER_TYPE = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p)


def _ignore_x11_error(_dpy, _err):
    return 0


def setup_x11():
    x11 = ctypes.CDLL("libX11.so.6")
    x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
    x11.XOpenDisplay.restype = ctypes.c_void_p
    x11.XCloseDisplay.argtypes = [ctypes.c_void_p]
    x11.XCloseDisplay.restype = ctypes.c_int
    x11.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
    x11.XDefaultRootWindow.restype = ctypes.c_ulong
    x11.XConnectionNumber.argtypes = [ctypes.c_void_p]
    x11.XConnectionNumber.restype = ctypes.c_int
    x11.XSelectInput.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_long]
    x11.XSelectInput.restype = ctypes.c_int
    x11.XPending.argtypes = [ctypes.c_void_p]
    x11.XPending.restype = ctypes.c_int
    x11.XNextEvent.argtypes = [ctypes.c_void_p, ctypes.POINTER(XEvent)]
    x11.XNextEvent.restype = ctypes.c_int
    x11.XQueryTree.argtypes = [
        ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.POINTER(ctypes.c_ulong)),
        ctypes.POINTER(ctypes.c_uint),
    ]
    x11.XQueryTree.restype = ctypes.c_int
    x11.XGetWindowAttributes.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(XWindowAttributes)]
    x11.XGetWindowAttributes.restype = ctypes.c_int
    x11.XGetClassHint.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(XClassHint)]
    x11.XGetClassHint.restype = ctypes.c_int
    x11.XFetchName.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_void_p)]
    x11.XFetchName.restype = ctypes.c_int
    x11.XGetTransientForHint.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong)]
    x11.XGetTransientForHint.restype = ctypes.c_int
    x11.XInternAtom.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    x11.XInternAtom.restype = ctypes.c_ulong
    x11.XGetWindowProperty.argtypes = [
        ctypes.c_void_p, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_long, ctypes.c_long,
        ctypes.c_int, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_int),
        ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_void_p),
    ]
    x11.XGetWindowProperty.restype = ctypes.c_int
    x11.XUnmapWindow.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
    x11.XUnmapWindow.restype = ctypes.c_int
    x11.XFlush.argtypes = [ctypes.c_void_p]
    x11.XFlush.restype = ctypes.c_int
    x11.XFree.argtypes = [ctypes.c_void_p]
    x11.XFree.restype = ctypes.c_int
    x11.XSetErrorHandler.argtypes = [ERROR_HANDLER_TYPE]
    x11.XSetErrorHandler.restype = ctypes.c_void_p
    return x11


def get_wm_class(x11, dpy, wid):
    hint = XClassHint()
    if not x11.XGetClassHint(dpy, wid, ctypes.byref(hint)):
        return "", ""
    name = ctypes.string_at(hint.res_name).decode("utf-8", "ignore") if hint.res_name else ""
    cls = ctypes.string_at(hint.res_class).decode("utf-8", "ignore") if hint.res_class else ""
    if hint.res_name:
        x11.XFree(hint.res_name)
    if hint.res_class:
        x11.XFree(hint.res_class)
    return name, cls


def has_window_title(x11, dpy, wid, net_wm_name_atom):
    name_ptr = ctypes.c_void_p()
    if x11.XFetchName(dpy, wid, ctypes.byref(name_ptr)) and name_ptr.value:
        title = ctypes.string_at(name_ptr.value).decode("utf-8", "ignore").strip()
        x11.XFree(name_ptr.value)
        if title:
            return True
    actual_type = ctypes.c_ulong()
    actual_fmt = ctypes.c_int()
    nitems = ctypes.c_ulong()
    bytes_after = ctypes.c_ulong()
    prop_ptr = ctypes.c_void_p()
    rc = x11.XGetWindowProperty(
        dpy, wid, net_wm_name_atom, 0, 256, 0, ANY_PROPERTY_TYPE,
        ctypes.byref(actual_type), ctypes.byref(actual_fmt),
        ctypes.byref(nitems), ctypes.byref(bytes_after), ctypes.byref(prop_ptr),
    )
    if rc == 0 and prop_ptr.value:
        title = ""
        if nitems.value > 0:
            title = ctypes.string_at(prop_ptr.value, nitems.value).decode("utf-8", "ignore").strip()
        x11.XFree(prop_ptr.value)
        if title:
            return True
    return False


def is_line_shadow(x11, dpy, wid, net_wm_name_atom):
    attr = XWindowAttributes()
    if not x11.XGetWindowAttributes(dpy, wid, ctypes.byref(attr)):
        return False
    if attr.map_state != IS_VIEWABLE or not attr.override_redirect:
        return False
    min_dim = min(attr.width, attr.height)
    max_dim = max(attr.width, attr.height)
    if min_dim > 40 or max_dim < 8:
        return False
    res_name, res_class = get_wm_class(x11, dpy, wid)
    if res_name.lower() != "line.exe" and res_class.lower() != "line.exe":
        return False
    if has_window_title(x11, dpy, wid, net_wm_name_atom):
        return False
    transient = ctypes.c_ulong(0)
    if not x11.XGetTransientForHint(dpy, wid, ctypes.byref(transient)) or transient.value == 0:
        return False
    return True


def is_line_process_running():
    try:
        for entry in os.scandir("/proc"):
            if not entry.name.isdigit():
                continue
            try:
                with open(f"/proc/{entry.name}/cmdline", "rb") as fp:
                    cmd = fp.read().lower()
                if b"line.exe" in cmd or b"linelauncher.exe" in cmd:
                    return True
            except OSError:
                continue
    except OSError:
        return False
    return False


def scan_root_children(x11, dpy, root, net_wm_name_atom):
    root_ret = ctypes.c_ulong()
    parent_ret = ctypes.c_ulong()
    children_ptr = ctypes.POINTER(ctypes.c_ulong)()
    nchildren = ctypes.c_uint(0)
    if not x11.XQueryTree(
        dpy, root, ctypes.byref(root_ret), ctypes.byref(parent_ret),
        ctypes.byref(children_ptr), ctypes.byref(nchildren),
    ):
        return False, 0
    found_line = False
    unmapped = 0
    try:
        for i in range(nchildren.value):
            wid = children_ptr[i]
            res_name, res_class = get_wm_class(x11, dpy, wid)
            if res_name.lower() == "line.exe" or res_class.lower() == "line.exe":
                found_line = True
                if is_line_shadow(x11, dpy, wid, net_wm_name_atom):
                    x11.XUnmapWindow(dpy, wid)
                    unmapped += 1
    finally:
        if children_ptr:
            x11.XFree(children_ptr)
    if unmapped:
        x11.XFlush(dpy)
    return found_line, unmapped


def acquire_lock():
    runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
    lock_path = os.path.join(runtime_dir, f"line-hide-shadow-{os.getuid()}.lock")
    fp = open(lock_path, "w")
    try:
        fcntl.flock(fp.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        fp.close()
        return None
    fp.write(f"{os.getpid()}\n")
    fp.flush()
    return fp


def main():
    parser = argparse.ArgumentParser(description="Hide LINE (Wine) floating shadow windows")
    parser.add_argument("--daemon", action="store_true")
    args = parser.parse_args()
    if not os.environ.get("DISPLAY"):
        return 0
    lock_fp = acquire_lock()
    if lock_fp is None:
        return 0
    running = True

    def _stop(_sig, _frame):
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)
    try:
        x11 = setup_x11()
    except OSError:
        lock_fp.close()
        return 0
    err_cb = ERROR_HANDLER_TYPE(_ignore_x11_error)
    x11.XSetErrorHandler(err_cb)
    dpy = x11.XOpenDisplay(None)
    if not dpy:
        lock_fp.close()
        return 0
    root = x11.XDefaultRootWindow(dpy)
    net_wm_name_atom = x11.XInternAtom(dpy, b"_NET_WM_NAME", 0)
    x11.XSelectInput(dpy, root, SUBSTRUCTURE_NOTIFY_MASK)
    x11.XFlush(dpy)
    xfd = x11.XConnectionNumber(dpy)
    ev = XEvent()
    scan_root_children(x11, dpy, root, net_wm_name_atom)
    last_line_seen = time.monotonic()
    last_scan = last_line_seen
    while running:
        try:
            readable, _, _ = select.select([xfd], [], [], 3.0)
        except InterruptedError:
            continue
        if readable:
            while x11.XPending(dpy) > 0:
                x11.XNextEvent(dpy, ctypes.byref(ev))
                if ev.type in (MAP_NOTIFY, CONFIGURE_NOTIFY):
                    wid = ev.xmap.window
                    if is_line_shadow(x11, dpy, wid, net_wm_name_atom):
                        x11.XUnmapWindow(dpy, wid)
                        x11.XFlush(dpy)
                        last_line_seen = time.monotonic()
        now = time.monotonic()
        if now - last_scan >= 5.0:
            found_line, _ = scan_root_children(x11, dpy, root, net_wm_name_atom)
            last_scan = now
            if found_line or is_line_process_running():
                last_line_seen = now
            elif not args.daemon and (now - last_line_seen >= 60.0):
                break
    x11.XCloseDisplay(dpy)
    lock_fp.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
PYEOF
    chmod +x "$HELPER_SCRIPT"
    echo -e "${GREEN}✓ 影非表示コアスクリプトをインストールしました: $HELPER_SCRIPT${NC}"
    return 0
}

remove_shadow_hook() {
    local target="$1"
    [ -f "$target" ] || return 0
    if grep -qF "$MARKER_BEGIN" "$target"; then
        local tmp_file
        tmp_file=$(mktemp)
        awk -v b="$MARKER_BEGIN" -v e="$MARKER_END" '
            $0 == b { skip = 1; next }
            $0 == e { skip = 0; next }
            !skip { print }
        ' "$target" > "$tmp_file"
        mv "$tmp_file" "$target"
        chmod +x "$target"
    fi
}

patch_shadow_hook() {
    local target="$1"
    [ -f "$target" ] || return 1
    remove_shadow_hook "$target"
    local tmp_file
    tmp_file=$(mktemp)
    awk -v b="$MARKER_BEGIN" -v e="$MARKER_END" -v h="$HELPER_SCRIPT" '
        !inserted && !/^[[:space:]]*#/ && /LineLauncher\.exe|LINE\.exe|bin\/wine/ {
            print b
            print "nohup python3 \"" h "\" </dev/null >/dev/null 2>&1 &"
            print e
            inserted = 1
        }
        { print }
    ' "$target" > "$tmp_file"
    mv "$tmp_file" "$target"
    chmod +x "$target"
}

echo -e "${BLUE}====================================================${NC}"
echo -e "${BLUE}  LINE Native 管理ツール v7.3 (影の自動非表示対応)  ${NC}"
echo -e "${BLUE}====================================================${NC}\n"

# ------------------------------------------------------------------------------
# メインメニュー
# ------------------------------------------------------------------------------
CHOICE=""
if [ "$HAS_ZENITY" = true ]; then
    CHOICE=$(zenity --list --radiolist \
        --title="LINE Native 管理ツール v7.3" \
        --width=680 --height=330 \
        --column="選択" --column="番号" --column="処理内容" \
        TRUE  "1" "Prefix の移行と設定 (手順1: コピー、ホーム/スタンプ共有、影の自動非表示組込)" \
        FALSE "2" "DLL デジタル署名の実行 (手順2: LINE 初期化後、Prefix の DLL を署名)" \
        FALSE "3" "LINE 影・黒枠の最前面固定修復を適用 / 解除 (X11 / XWayland 対応)" 2>/dev/null || true)
else
    echo "実行する機能を選択してください："
    echo " [1] Prefix の移行と設定 (Bottle コピー + 共有リンク + 影の自動非表示)"
    echo " [2] DLL デジタル署名の実行 (LINE を正常起動させるための署名)"
    echo " [3] LINE 影・黒枠の最前面固定修復を適用 / 解除 (既存 Prefix 向け)"
    read -p "番号を入力してください [1/2/3]: " CHOICE
fi

if [ -z "$CHOICE" ]; then
    echo -e "${RED}操作がキャンセルされました。${NC}"
    exit 0
fi

# ==============================================================================
# 機能 1：Prefix の移行と設定
# ==============================================================================
if [ "$CHOICE" = "1" ]; then
    echo -e "\n${YELLOW}>>> [機能 1] Prefix の移行と設定${NC}"

    SELECTED_BOTTLE=""
    [ "$HAS_ZENITY" = true ] && SELECTED_BOTTLE=$(zenity --file-selection --directory --title="【ステップ 1】Bottle コンテナのルートフォルダを選択してください" --filename="$BOTTLES_BASE/bottles/" 2>/dev/null || true)
    [ -z "$SELECTED_BOTTLE" ] && read -p "Bottle コンテナのパスを入力してください: " SELECTED_BOTTLE

    if [ ! -f "$SELECTED_BOTTLE/system.reg" ]; then
        echo -e "${RED}エラー: 有効な Wine Prefix ではありません！${NC}"; exit 1
    fi

    WINE_RUNNER_PATH=""
    [ "$HAS_ZENITY" = true ] && WINE_RUNNER_PATH=$(zenity --file-selection --directory --title="【ステップ 2】Wine Runner フォルダを選択してください" --filename="$BOTTLES_BASE/runners/" 2>/dev/null || true)
    [ -z "$WINE_RUNNER_PATH" ] && read -p "Wine Runner のパスを入力してください: " WINE_RUNNER_PATH

    TARGET_NAME="LINE"
    TARGET_DIR="$BASE_WINE_DIR/$TARGET_NAME"
    IS_SECONDARY=false

    if [ -d "$TARGET_DIR" ]; then
        COUNTER=2
        NEW_NAME="LINE_$COUNTER"
        while [ -d "$BASE_WINE_DIR/$NEW_NAME" ]; do
            COUNTER=$((COUNTER + 1))
            NEW_NAME="LINE_$COUNTER"
        done

        MSG="メイン Prefix ($TARGET_DIR) は既に存在します！\n新しい Prefix: $NEW_NAME を作成しますか？\n(「いいえ」を選ぶと既存のメイン Prefix を上書きします)"
        if [ "$HAS_ZENITY" = true ]; then
            if zenity --question --title="新規 Prefix の作成" --text="$MSG" --ok-label="$NEW_NAME を新規作成" --cancel-label="$TARGET_NAME を上書き"; then
                ACTION="rename"
            else
                ACTION="overwrite"
            fi
        else
            read -p "新規 Prefix $NEW_NAME を作成しますか？ (y: 新規作成 / n: 上書き): " C_ANS
            case "$C_ANS" in [Yy]*) ACTION="rename" ;; *) ACTION="overwrite" ;; esac
        fi

        if [ "$ACTION" = "rename" ]; then
            TARGET_NAME="$NEW_NAME"
            TARGET_DIR="$BASE_WINE_DIR/$TARGET_NAME"
            IS_SECONDARY=true
        fi
    fi

    echo -e "${YELLOW}Prefix を $TARGET_DIR にコピーしています...${NC}"
    mkdir -p "$TARGET_DIR"
    rm -rf "${TARGET_DIR:?}"/*
    cp -a "$SELECTED_BOTTLE"/* "$TARGET_DIR/"

    LAUNCHER_PATH=$(find "$TARGET_DIR/drive_c/users" -type f -name "LineLauncher.exe" 2>/dev/null | head -n 1)
    INTERNAL_USER=$(echo "$LAUNCHER_PATH" | sed -n 's|.*/drive_c/users/\([^/]*\)/.*|\1|p')

    # ホームフォルダ (Home) のシンボリックリンク作成
    echo -e "${YELLOW}ユーザーフォルダ (Home) のシンボリックリンクを作成中...${NC}"
    WINE_USER_DIR="$TARGET_DIR/drive_c/users/$INTERNAL_USER"
    if [ -d "$WINE_USER_DIR" ]; then
        LINUX_DOWNLOADS="$(xdg-user-dir DOWNLOAD 2>/dev/null || echo "$HOME/Downloads")"
        LINUX_DOCUMENTS="$(xdg-user-dir DOCUMENTS 2>/dev/null || echo "$HOME/Documents")"
        LINUX_PICTURES="$(xdg-user-dir PICTURES 2>/dev/null || echo "$HOME/Pictures")"

        declare -A MAPS=( ["Downloads"]="$LINUX_DOWNLOADS" ["Documents"]="$LINUX_DOCUMENTS" ["Pictures"]="$LINUX_PICTURES" )
        for win_folder in "${!MAPS[@]}"; do
            target_linux_path="${MAPS[$win_folder]}"
            wine_target_path="$WINE_USER_DIR/$win_folder"
            mkdir -p "$target_linux_path"
            rm -rf "$wine_target_path" 2>/dev/null || true
            ln -s "$target_linux_path" "$wine_target_path"
        done
        echo -e "${GREEN}✓ 個人フォルダのリンクが完了しました${NC}"
    fi

    # サブ Prefix 用のスタンプ共有リンク作成
    if [ "$IS_SECONDARY" = true ] && [ -d "$PRIMARY_LINE_DIR" ]; then
        echo -e "${YELLOW}スタンプ共有リンクを作成中...${NC}"
        PRIMARY_DATA_DIR="$PRIMARY_LINE_DIR/drive_c/users/$INTERNAL_USER/AppData/Local/LINE/Data"
        TARGET_DATA_DIR="$TARGET_DIR/drive_c/users/$INTERNAL_USER/AppData/Local/LINE/Data"

        mkdir -p "$PRIMARY_DATA_DIR/Sticker" "$PRIMARY_DATA_DIR/Sticon"
        mkdir -p "$TARGET_DATA_DIR"

        rm -rf "$TARGET_DATA_DIR/Sticker"
        ln -s "$PRIMARY_DATA_DIR/Sticker" "$TARGET_DATA_DIR/Sticker"

        rm -rf "$TARGET_DATA_DIR/Sticon"
        ln -s "$PRIMARY_DATA_DIR/Sticon" "$TARGET_DATA_DIR/Sticon"

        echo -e "${GREEN}✓ Sticker (スタンプ) と Sticon (絵文字) の共有リンクを完了しました${NC}"
    fi

    # 影非表示ヘルパーのインストール
    SHADOW_ENABLED=false
    if install_shadow_helper; then
        SHADOW_ENABLED=true
    fi

    # 起動スクリプトとショートカットの作成 (正方形アイコン + 影の自動非表示対応)
    RUN_SCRIPT="$TARGET_DIR/run-line.sh"
    cat << EOF > "$RUN_SCRIPT"
#!/bin/bash
export WINEPREFIX="$TARGET_DIR"
export XMODIFIERS="@im=fcitx"
export GTK_IM_MODULE=fcitx
export QT_IM_MODULE=fcitx
export SDL_IM_MODULE=fcitx
export INPUT_METHOD=fcitx
export LC_ALL=ja_JP.UTF-8

"$WINE_RUNNER_PATH/bin/wine" "$LAUNCHER_PATH" "\$@"
EOF
    chmod +x "$RUN_SCRIPT"

    if [ "$SHADOW_ENABLED" = true ]; then
        patch_shadow_hook "$RUN_SCRIPT"
        echo -e "${GREEN}✓ 起動スクリプトに影の自動非表示フックを組み込みました${NC}"
    fi

    # 正方形の LineLauncher.png アイコンを特定
    ICON_PATH=""
    if [ -f "$TARGET_DIR/icons/LineLauncher.png" ]; then
        ICON_PATH="$TARGET_DIR/icons/LineLauncher.png"
    elif [ -f "$TARGET_DIR/icons/LINE.png" ]; then
        ICON_PATH="$TARGET_DIR/icons/LINE.png"
    else
        ICON_PATH=$(find "$TARGET_DIR/drive_c/users/$INTERNAL_USER/AppData/Local/LINE" -type f -name "*Launcher*.png" ! -name "*banner*" 2>/dev/null | head -n 1)
    fi
    [ -z "$ICON_PATH" ] && ICON_PATH="line"

    DESKTOP_DIR="$HOME/.local/share/applications"
    DESKTOP_FILE="$DESKTOP_DIR/${TARGET_NAME}-Native.desktop"
    mkdir -p "$DESKTOP_DIR"

    cat << EOF > "$DESKTOP_FILE"
[Desktop Entry]
Name=LINE ($TARGET_NAME)
Exec="$RUN_SCRIPT"
Type=Application
StartupNotify=true
Icon=$ICON_PATH
Categories=Network;InstantMessaging;
EOF

    USER_DESKTOP="$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Desktop")"
    if [ -d "$USER_DESKTOP" ]; then
        ON_DESKTOP_FILE="$USER_DESKTOP/LINE-${TARGET_NAME}.desktop"
        cp "$DESKTOP_FILE" "$ON_DESKTOP_FILE"
        chmod +x "$ON_DESKTOP_FILE"
        gio set "$ON_DESKTOP_FILE" metadata::trusted true 2>/dev/null || true
    fi

    echo -e "\n${GREEN}====================================================${NC}"
    echo -e "${GREEN} 手順 1 が完了しました！アイコン: $ICON_PATH${NC}"
    echo -e "${GREEN} デスクトップのショートカットから一度 LINE を起動し、${NC}"
    echo -e "${GREEN} Wine の初期設定を完了させてください。${NC}"
    echo -e "${GREEN} LINE を閉じた後、再度本スクリプトで [2] を実行してください！${NC}"
    echo -e "${GREEN}====================================================${NC}"

# ==============================================================================
# 機能 2：DLL デジタル署名の実行
# ==============================================================================
elif [ "$CHOICE" = "2" ]; then
    echo -e "\n${YELLOW}>>> [機能 2] DLL デジタル署名の実行${NC}"

    MISSING_DEPS=()
    for cmd in openssl osslsigncode; do
        if ! command -v "$cmd" &> /dev/null; then MISSING_DEPS+=("$cmd"); fi
    done
    if [ ${#MISSING_DEPS[@]} -ne 0 ]; then
        echo -e "${RED}エラー: 必要なツール ${MISSING_DEPS[*]} が見つかりません。先にインストールしてください！${NC}"; exit 1
    fi

    TARGET_WIN_DIR=""
    if [ "$HAS_ZENITY" = true ]; then
        TARGET_WIN_DIR=$(zenity --file-selection --directory \
            --title="署名対象の Prefix 内 windows フォルダを選択してください (例: ~/Wine/LINE/drive_c/windows)" \
            --filename="$BASE_WINE_DIR/" 2>/dev/null || true)
    else
        read -p "Windows フォルダのフルパスを入力してください (例: ~/Wine/LINE/drive_c/windows): " TARGET_WIN_DIR
    fi

    if [ -z "$TARGET_WIN_DIR" ] || [ ! -d "$TARGET_WIN_DIR/system32" ]; then
        echo -e "${RED}エラー: 指定されたディレクトリが無効です (system32 が見つかりません)！${NC}"; exit 1
    fi

    echo -e "${GREEN}対象パス: $TARGET_WIN_DIR${NC}"
    echo -e "${YELLOW}証明書を生成し、DLL のデジタル署名を開始します...${NC}"

    WORK_DIR="$HOME/.wine_line_fix_cert"
    mkdir -p "$WORK_DIR" && cd "$WORK_DIR"

    cat << EOF > codesign.conf
[req]
prompt = no
default_md = sha256
default_bits = 2048
distinguished_name = dn
x509_extensions = v3_req
[dn]
C = US
ST = Washington
L = Redmond
O = Microsoft Corporation
CN = Microsoft Windows
[v3_req]
subjectAltName = @alt_names
[alt_names]
DNS.1 = microsoft.com
EOF

    openssl req -x509 -new -nodes -sha256 -utf8 -days 3650 -newkey rsa:2048 \
      -keyout codesign.key -out codesign.crt -config codesign.conf > /dev/null 2>&1

    SIGNED_COUNT=0
    sign_dir() {
        local target_dir="$1"
        if [ -d "$target_dir" ]; then
            for file in "$target_dir"/*.dll; do
                [ -e "$file" ] || continue
                echo -ne "署名中: $(basename "$file")\033[0K\r"
                if osslsigncode sign -h sha256 -certs codesign.crt -key codesign.key -in "$file" -out "${file}.signed" > /dev/null 2>&1; then
                    chmod +w "$file" 2>/dev/null || true
                    rm -f "$file"
                    mv "${file}.signed" "$file"
                    SIGNED_COUNT=$((SIGNED_COUNT + 1))
                else
                    rm -f "${file}.signed"
                fi
            done
        fi
    }

    sign_dir "$TARGET_WIN_DIR/system32"
    sign_dir "$TARGET_WIN_DIR/syswow64"

    echo -e "\n${GREEN}====================================================${NC}"
    echo -e "${GREEN} デジタル署名が完了しました！ 合計 $SIGNED_COUNT 個の DLL を署名しました。${NC}"
    echo -e "${GREEN} これで LINE を正常に起動できます！${NC}"
    echo -e "${GREEN}====================================================${NC}"

# ==============================================================================
# 機能 3：LINE 影・黒枠の最前面固定修復を適用 / 解除
# ==============================================================================
elif [ "$CHOICE" = "3" ]; then
    echo -e "\n${YELLOW}>>> [機能 3] LINE 影・黒枠の最前面固定修復${NC}"

    SUB_CHOICE=""
    if [ "$HAS_ZENITY" = true ]; then
        SUB_CHOICE=$(zenity --list --radiolist \
            --title="LINE 影・黒枠の最前面固定修復" \
            --width=620 --height=260 \
            --column="選択" --column="項目" --column="説明" \
            TRUE  "enable"  "~/Wine/*/run-line.sh に修復を適用し、直ちに有効化" \
            FALSE "disable" "修復を解除して起動スクリプトを元に戻す" 2>/dev/null || true)
    else
        echo " [1] ~/Wine/*/run-line.sh に修復を適用し、直ちに有効化"
        echo " [2] 修復を解除して起動スクリプトを元に戻す"
        read -p "番号を入力してください [1/2]: " S_ANS
        [ "$S_ANS" = "1" ] && SUB_CHOICE="enable"
        [ "$S_ANS" = "2" ] && SUB_CHOICE="disable"
    fi

    if [ "$SUB_CHOICE" = "enable" ]; then
        if ! install_shadow_helper; then
            echo -e "${RED}エラー: python3 または libX11.so.6 が見つからないため有効化できません。${NC}"
            exit 1
        fi
        PATCHED=0
        if [ -d "$BASE_WINE_DIR" ]; then
            while IFS= read -r script_path; do
                patch_shadow_hook "$script_path"
                echo -e "${GREEN}✓ 更新しました: $script_path${NC}"
                PATCHED=$((PATCHED + 1))
            done < <(find "$BASE_WINE_DIR" -maxdepth 2 -type f -name "run-line.sh" 2>/dev/null | sort)
        fi
        pkill -f "line-hide-shadow.py" 2>/dev/null || true
        sleep 0.2
        if [ -n "${DISPLAY:-}" ]; then
            nohup python3 "$HELPER_SCRIPT" </dev/null >/dev/null 2>&1 &
        fi
        echo -e "\n${GREEN}====================================================${NC}"
        echo -e "${GREEN} 完了！合計 $PATCHED 個の起動スクリプトを更新し、直ちに有効化しました。${NC}"
        echo -e "${GREEN}====================================================${NC}"
    elif [ "$SUB_CHOICE" = "disable" ]; then
        pkill -f "line-hide-shadow.py" 2>/dev/null || true
        if [ -d "$BASE_WINE_DIR" ]; then
            while IFS= read -r script_path; do
                if grep -qF "$MARKER_BEGIN" "$script_path"; then
                    remove_shadow_hook "$script_path"
                    echo -e "${GREEN}✓ 復元しました: $script_path${NC}"
                fi
            done < <(find "$BASE_WINE_DIR" -maxdepth 2 -type f -name "run-line.sh" 2>/dev/null)
        fi
        rm -f "$HELPER_SCRIPT"
        echo -e "\n${GREEN}影非表示の修復を解除しました！${NC}"
    else
        echo -e "${YELLOW}操作がキャンセルされました。${NC}"
    fi
fi
