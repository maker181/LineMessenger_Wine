#!/bin/bash

# ==============================================================================
# LINE on Wine Floating Shadow / Black Border Auto-Fix Tool (v1.0)
# Supported: All X11 desktops, Wayland desktops (Wine default XWayland mode)
# Project:   https://github.com/maker181/LineMessenger_Wine
# ==============================================================================

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

BASE_WINE_DIR="$HOME/Wine"
HELPER_DIR="$HOME/.local/bin"
HELPER_SCRIPT="$HELPER_DIR/line-hide-shadow.py"
AUTOSTART_DIR="$HOME/.config/autostart"
AUTOSTART_FILE="$AUTOSTART_DIR/line-hide-shadow.desktop"
MARKER_BEGIN="# >>> LineMessenger_Wine shadow-fix >>>"
MARKER_END="# <<< LineMessenger_Wine shadow-fix <<<"

HAS_ZENITY=false
if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v zenity &> /dev/null; then
    HAS_ZENITY=true
fi

echo -e "${BLUE}====================================================${NC}"
echo -e "${BLUE}  LINE on Wine Shadow / Black Border Auto-Fix v1.0  ${NC}"
echo -e "${BLUE}====================================================${NC}\n"

# ------------------------------------------------------------------------------
# Display server environment detection (X11 / Wayland + XWayland)
# ------------------------------------------------------------------------------
SESSION_TYPE="${XDG_SESSION_TYPE:-unknown}"
echo -e "${CYAN}System Environment Check:${NC}"
echo -e "  Session Type (XDG_SESSION_TYPE): ${YELLOW}${SESSION_TYPE}${NC}"
echo -e "  X11 / XWayland (DISPLAY):        ${YELLOW}${DISPLAY:-not set}${NC}"

if [ "$SESSION_TYPE" = "wayland" ]; then
    if [ -n "${DISPLAY:-}" ]; then
        echo -e "${GREEN}✓ Wayland + XWayland detected. Compatible with Wine default mode!${NC}\n"
    else
        echo -e "${YELLOW}⚠ Pure Wayland detected (no DISPLAY). Not needed for Wine native Wayland driver; if LINE runs via XWayland, this fix activates automatically.${NC}\n"
    fi
elif [ -n "${DISPLAY:-}" ]; then
    echo -e "${GREEN}✓ X11 session detected. Ready to apply!${NC}\n"
else
    echo -e "${YELLOW}⚠ No graphical DISPLAY detected right now; you can still patch startup scripts.${NC}\n"
fi

# ------------------------------------------------------------------------------
# Dependency check (only python3 + libX11.so.6; no xdotool / wmctrl required)
# ------------------------------------------------------------------------------
check_deps() {
    if ! command -v python3 &> /dev/null; then
        echo -e "${RED}Error: python3 not found. Please install python3 first.${NC}"
        exit 1
    fi
    if ! python3 -c 'import ctypes; ctypes.CDLL("libX11.so.6")' 2>/dev/null; then
        echo -e "${RED}Error: System library libX11.so.6 not found.${NC}"
        echo -e "Please install the X11 library first, for example:"
        echo -e "  Debian / Ubuntu / Mint:  ${YELLOW}sudo apt install libx11-6${NC}"
        echo -e "  Fedora:                  ${YELLOW}sudo dnf install libX11${NC}"
        echo -e "  Arch Linux / Steam Deck: ${YELLOW}sudo pacman -S libx11${NC}"
        exit 1
    fi
}

# ------------------------------------------------------------------------------
# Install embedded X11 / XWayland shadow-hiding helper script
# ------------------------------------------------------------------------------
install_helper() {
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
        ("x", ctypes.c_int),
        ("y", ctypes.c_int),
        ("width", ctypes.c_int),
        ("height", ctypes.c_int),
        ("border_width", ctypes.c_int),
        ("depth", ctypes.c_int),
        ("visual", ctypes.c_void_p),
        ("root", ctypes.c_ulong),
        ("c_class", ctypes.c_int),
        ("bit_gravity", ctypes.c_int),
        ("win_gravity", ctypes.c_int),
        ("backing_store", ctypes.c_int),
        ("backing_planes", ctypes.c_ulong),
        ("backing_pixel", ctypes.c_ulong),
        ("save_under", ctypes.c_int),
        ("colormap", ctypes.c_ulong),
        ("map_installed", ctypes.c_int),
        ("map_state", ctypes.c_int),
        ("all_event_masks", ctypes.c_long),
        ("your_event_mask", ctypes.c_long),
        ("do_not_propagate_mask", ctypes.c_long),
        ("override_redirect", ctypes.c_int),
        ("screen", ctypes.c_void_p),
    ]


class XClassHint(ctypes.Structure):
    _fields_ = [
        ("res_name", ctypes.c_void_p),
        ("res_class", ctypes.c_void_p),
    ]


class XMapOrConfigureEvent(ctypes.Structure):
    _fields_ = [
        ("type", ctypes.c_int),
        ("serial", ctypes.c_ulong),
        ("send_event", ctypes.c_int),
        ("display", ctypes.c_void_p),
        ("event", ctypes.c_ulong),
        ("window", ctypes.c_ulong),
    ]


class XEvent(ctypes.Union):
    _fields_ = [
        ("type", ctypes.c_int),
        ("xmap", XMapOrConfigureEvent),
        ("pad", ctypes.c_long * 24),
    ]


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
        ctypes.c_void_p,
        ctypes.c_ulong,
        ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.POINTER(ctypes.c_ulong)),
        ctypes.POINTER(ctypes.c_uint),
    ]
    x11.XQueryTree.restype = ctypes.c_int
    x11.XGetWindowAttributes.argtypes = [
        ctypes.c_void_p,
        ctypes.c_ulong,
        ctypes.POINTER(XWindowAttributes),
    ]
    x11.XGetWindowAttributes.restype = ctypes.c_int
    x11.XGetClassHint.argtypes = [
        ctypes.c_void_p,
        ctypes.c_ulong,
        ctypes.POINTER(XClassHint),
    ]
    x11.XGetClassHint.restype = ctypes.c_int
    x11.XFetchName.argtypes = [
        ctypes.c_void_p,
        ctypes.c_ulong,
        ctypes.POINTER(ctypes.c_void_p),
    ]
    x11.XFetchName.restype = ctypes.c_int
    x11.XGetTransientForHint.argtypes = [
        ctypes.c_void_p,
        ctypes.c_ulong,
        ctypes.POINTER(ctypes.c_ulong),
    ]
    x11.XGetTransientForHint.restype = ctypes.c_int
    x11.XInternAtom.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    x11.XInternAtom.restype = ctypes.c_ulong
    x11.XGetWindowProperty.argtypes = [
        ctypes.c_void_p,
        ctypes.c_ulong,
        ctypes.c_ulong,
        ctypes.c_long,
        ctypes.c_long,
        ctypes.c_int,
        ctypes.c_ulong,
        ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.c_int),
        ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.c_void_p),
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
        dpy,
        wid,
        net_wm_name_atom,
        0,
        256,
        0,
        ANY_PROPERTY_TYPE,
        ctypes.byref(actual_type),
        ctypes.byref(actual_fmt),
        ctypes.byref(nitems),
        ctypes.byref(bytes_after),
        ctypes.byref(prop_ptr),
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
        dpy,
        root,
        ctypes.byref(root_ret),
        ctypes.byref(parent_ret),
        ctypes.byref(children_ptr),
        ctypes.byref(nchildren),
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
    parser.add_argument(
        "--daemon",
        action="store_true",
        help="Stay running in background even when LINE is closed (useful for Bottles/autostart)",
    )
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
    echo -e "${GREEN}✓ Installed shadow-hiding helper script: $HELPER_SCRIPT${NC}"
}

# ------------------------------------------------------------------------------
# Add / remove hook in run-line.sh (idempotent & cleanly reversible)
# ------------------------------------------------------------------------------
remove_hook_from_script() {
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

patch_run_script() {
    local target="$1"
    if [ ! -f "$target" ]; then
        echo -e "${RED}Error: File not found: $target${NC}"
        return 1
    fi

    remove_hook_from_script "$target"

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
        END {
            if (!inserted) {
                print b
                print "nohup python3 \"" h "\" </dev/null >/dev/null 2>&1 &"
                print e
            }
        }
    ' "$target" > "$tmp_file"
    mv "$tmp_file" "$target"
    chmod +x "$target"
    echo -e "${GREEN}✓ Patched shadow-fix hook into: $target${NC}"
}

start_helper_now() {
    local mode="${1:-normal}"
    pkill -f "line-hide-shadow.py" 2>/dev/null || true
    sleep 0.2
    if [ -n "${DISPLAY:-}" ]; then
        if [ "$mode" = "daemon" ]; then
            nohup python3 "$HELPER_SCRIPT" --daemon </dev/null >/dev/null 2>&1 &
        else
            nohup python3 "$HELPER_SCRIPT" </dev/null >/dev/null 2>&1 &
        fi
        echo -e "${GREEN}✓ Background watcher started. Already-open LINE windows are fixed immediately!${NC}"
    fi
}

# ------------------------------------------------------------------------------
# Main Menu
# ------------------------------------------------------------------------------
CHOICE=""
if [ "$HAS_ZENITY" = true ]; then
    CHOICE=$(zenity --list --radiolist \
        --title="LINE Shadow / Black Border Auto-Fix Tool" \
        --width=680 --height=330 \
        --column="Select" --column="No." --column="Action" \
        TRUE  "1" "Auto-scan ~/Wine/*/run-line.sh and apply fix (Recommended for Native users)" \
        FALSE "2" "Manually select a custom run-line.sh script to patch" \
        FALSE "3" "Enable autostart background daemon for Flatpak Bottles users" \
        FALSE "4" "Completely uninstall / restore original settings" 2>/dev/null || true)
else
    echo "Please select an action:"
    echo " [1] Auto-scan ~/Wine/*/run-line.sh and apply fix (Recommended for Native users)"
    echo " [2] Manually select a custom run-line.sh script to patch"
    echo " [3] Enable autostart background daemon for Flatpak Bottles users"
    echo " [4] Completely uninstall / restore original settings"
    read -p "Enter your choice [1-4]: " CHOICE
fi

if [ -z "$CHOICE" ]; then
    echo -e "${YELLOW}Operation cancelled.${NC}"
    exit 0
fi

# ------------------------------------------------------------------------------
# Option 1: Auto-scan ~/Wine/*/run-line.sh
# ------------------------------------------------------------------------------
if [ "$CHOICE" = "1" ]; then
    check_deps
    install_helper

    FOUND_SCRIPTS=()
    if [ -d "$BASE_WINE_DIR" ]; then
        while IFS= read -r script_path; do
            FOUND_SCRIPTS+=("$script_path")
        done < <(find "$BASE_WINE_DIR" -maxdepth 2 -type f -name "run-line.sh" 2>/dev/null | sort)
    fi

    if [ ${#FOUND_SCRIPTS[@]} -eq 0 ]; then
        echo -e "${YELLOW}No run-line.sh scripts found under $BASE_WINE_DIR.${NC}"
        echo -e "If LINE is installed elsewhere, re-run and choose [2]; for Flatpak Bottles, choose [3]."
        exit 0
    fi

    for s in "${FOUND_SCRIPTS[@]}"; do
        patch_run_script "$s"
    done

    start_helper_now normal
    echo -e "\n${GREEN}====================================================${NC}"
    echo -e "${GREEN} Done! Updated ${#FOUND_SCRIPTS[@]} LINE launch script(s).${NC}"
    echo -e "${GREEN} Floating shadows & black borders will now auto-hide.${NC}"
    echo -e "${GREEN}====================================================${NC}"

# ------------------------------------------------------------------------------
# Option 2: Manually specify run-line.sh
# ------------------------------------------------------------------------------
elif [ "$CHOICE" = "2" ]; then
    check_deps
    install_helper

    TARGET_SCRIPT=""
    if [ "$HAS_ZENITY" = true ]; then
        TARGET_SCRIPT=$(zenity --file-selection --title="Select your run-line.sh script" --filename="$HOME/" 2>/dev/null || true)
    else
        read -p "Enter full path to run-line.sh: " TARGET_SCRIPT
    fi

    TARGET_SCRIPT=$(echo "$TARGET_SCRIPT" | tr -d "'" | tr -d '"')
    TARGET_SCRIPT="${TARGET_SCRIPT/#\~/$HOME}"

    if [ -z "$TARGET_SCRIPT" ] || [ ! -f "$TARGET_SCRIPT" ]; then
        echo -e "${RED}Error: Specified script file not found!${NC}"
        exit 1
    fi

    patch_run_script "$TARGET_SCRIPT"
    start_helper_now normal
    echo -e "\n${GREEN}Fix applied successfully!${NC}"

# ------------------------------------------------------------------------------
# Option 3: Flatpak Bottles users (XDG autostart daemon)
# ------------------------------------------------------------------------------
elif [ "$CHOICE" = "3" ]; then
    check_deps
    install_helper

    mkdir -p "$AUTOSTART_DIR"
    cat << EOF > "$AUTOSTART_FILE"
[Desktop Entry]
Type=Application
Name=LINE Wine Shadow Fix
Comment=Auto-hide LINE (Wine) floating override-redirect shadow windows
Exec=python3 "$HELPER_SCRIPT" --daemon
Terminal=false
Hidden=false
X-GNOME-Autostart-enabled=true
EOF
    echo -e "${GREEN}✓ Created autostart entry: $AUTOSTART_FILE${NC}"
    start_helper_now daemon

    echo -e "\n${GREEN}====================================================${NC}"
    echo -e "${GREEN} Setup complete! LINE launched via Bottles is covered.${NC}"
    echo -e "${GREEN}====================================================${NC}"

# ------------------------------------------------------------------------------
# Option 4: Uninstall / restore
# ------------------------------------------------------------------------------
elif [ "$CHOICE" = "4" ]; then
    pkill -f "line-hide-shadow.py" 2>/dev/null || true

    if [ -d "$BASE_WINE_DIR" ]; then
        while IFS= read -r script_path; do
            if grep -qF "$MARKER_BEGIN" "$script_path"; then
                remove_hook_from_script "$script_path"
                echo -e "${GREEN}✓ Removed hook from: $script_path${NC}"
            fi
        done < <(find "$BASE_WINE_DIR" -maxdepth 2 -type f -name "run-line.sh" 2>/dev/null)
    fi

    if [ -f "$AUTOSTART_FILE" ]; then
        rm -f "$AUTOSTART_FILE"
        echo -e "${GREEN}✓ Removed autostart entry: $AUTOSTART_FILE${NC}"
    fi

    if [ -f "$HELPER_SCRIPT" ]; then
        rm -f "$HELPER_SCRIPT"
        echo -e "${GREEN}✓ Removed helper script: $HELPER_SCRIPT${NC}"
    fi

    echo -e "\n${GREEN}====================================================${NC}"
    echo -e "${GREEN} Shadow fix completely uninstalled and restored!${NC}"
    echo -e "${GREEN}====================================================${NC}"
else
    echo -e "${RED}Invalid selection.${NC}"
    exit 1
fi
