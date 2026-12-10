#!/usr/bin/env bash

set -Eeuo pipefail
IFS=$'\n\t'

REPO_URL="https://github.com/TecnicalBot/modded-distro"
SKIP_PACKAGES="${SKIP_PACKAGES:-0}"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

log()  { printf '\033[1;32m%s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m%s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; exit 1; }

if [ "$(id -u)" -eq 0 ]; then
    die "Run this script as your desktop user (for example: ubuntu), not as root."
fi

if [ "$SKIP_PACKAGES" != "1" ]; then
    command -v sudo >/dev/null 2>&1 || die "sudo is not installed."
    if [ -n "${SUDO_PASS:-}" ]; then
        run_sudo() { printf '%s\n' "$SUDO_PASS" | sudo -S -p '' "$@"; }
    else
        run_sudo() { sudo "$@"; }
    fi
fi

REPO_DIR=""
TMP_REPO=""
cleanup_repo() {
    if [ -n "$TMP_REPO" ] && [ -d "$TMP_REPO" ]; then
        rm -rf "$TMP_REPO"
    fi
}
trap cleanup_repo EXIT

if [ -n "${MODDED_DISTRO_DIR:-}" ]; then
    [ -d "$MODDED_DISTRO_DIR/theme" ] || die "MODDED_DISTRO_DIR does not contain a theme directory."
    REPO_DIR="$MODDED_DISTRO_DIR"
else
    [ "$SKIP_PACKAGES" != "1" ] || die "MODDED_DISTRO_DIR is required when SKIP_PACKAGES=1."
    TMP_REPO="$(mktemp -d)"
    if ! command -v git >/dev/null 2>&1; then
        run_sudo apt-get update
        run_sudo apt-get install -y git
    fi
    git clone --depth 1 "$REPO_URL" "$TMP_REPO/repo"
    REPO_DIR="$TMP_REPO/repo"
fi

if [ "$SKIP_PACKAGES" != "1" ]; then
    log "Installing theme packages..."
    run_sudo apt-get update
    mapfile -t package_list < <(
        grep -vE '^[[:space:]]*(#|$)' "$REPO_DIR/theme/packages.txt" |
        sed 's/[[:space:]]*$//'
    )
    if [ "${#package_list[@]}" -gt 0 ]; then
        run_sudo apt-get install -y "${package_list[@]}"
    fi
fi

if ! command -v xfce4-session >/dev/null 2>&1 ||
   ! command -v xfconf-query >/dev/null 2>&1; then
    die "XFCE is not installed. From Termux run: install.sh --full (or install the xfce4 package)."
fi
command -v vncserver >/dev/null 2>&1 || command -v tigervncserver >/dev/null 2>&1 || \
    die "TigerVNC is not installed. From Termux run: install.sh --full (or install tigervnc-standalone-server)."
command -v xfce4-panel-profiles >/dev/null 2>&1 || \
    die "xfce4-panel-profiles is not installed. Install the xfce4-panel-profiles package."

if [ "$SKIP_PACKAGES" != "1" ]; then
    # Refresh the helper scripts even when an older copy is present.
    run_sudo install -m 755 "$REPO_DIR/theme/bin/vncstart" /usr/local/bin/vncstart
    run_sudo install -m 755 "$REPO_DIR/theme/bin/vncstop" /usr/local/bin/vncstop
fi

if ! command -v vncstart >/dev/null 2>&1 || ! command -v vncstop >/dev/null 2>&1; then
    die "vncstart/vncstop are missing from /usr/local/bin."
fi

export DISPLAY="${DISPLAY:-:1}"

WALLPAPER="$HOME/.local/share/backgrounds/modded-distro-canvas.jpg"

xq() {
    if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
        xfconf-query "$@"
    else
        dbus-launch xfconf-query "$@"
    fi
}

set_prop() {
    local channel="$1" prop="$2" value="$3" type="$4"
    if xq -c "$channel" -p "$prop" >/dev/null 2>&1; then
        # The property exists: keep its real type.
        if ! xq -c "$channel" -p "$prop" -s "$value" >/dev/null 2>&1; then
            warn "Could not set $channel $prop"
        fi
    else
        # xfconf-query refuses to create a property without a type.
        if ! xq -c "$channel" -p "$prop" -n -t "$type" -s "$value" >/dev/null 2>&1; then
            warn "Could not create $channel $prop"
        fi
    fi
}

apply_settings() {
    mkdir -p "$(dirname "$WALLPAPER")"
    install -m 644 "$REPO_DIR/theme/backgrounds/canvas_by_roytanck.jpg" "$WALLPAPER"

    log "Applying GTK, icon, cursor and window-manager themes..."
    set_prop xsettings /Net/ThemeName Yaru-dark string
    set_prop xsettings /Net/IconThemeName Yaru-dark string
    # Yaru is the variant that actually ships cursor images (Yaru-dark does not).
    set_prop xsettings /Gtk/CursorThemeName Yaru string
    set_prop xfwm4 /general/theme Yaru-dark string
    set_prop xfwm4 /general/show_dock_shadow false bool
    set_prop xfwm4 /general/use_compositing true bool
    set_prop xfce4-desktop /desktop-icons/style 0 int

    # Global menu support.
    set_prop xsettings /Gtk/ShellShowsAppmenu true bool
    set_prop xsettings /Gtk/ShellShowsMenubar true bool
    set_prop xsettings /Gtk/Modules appmenu-gtk-module string

    log "Setting the wallpaper..."
    local bg_keys=()
    mapfile -t bg_keys < <(xq -c xfce4-desktop -l 2>/dev/null | grep '/last-image$' || true)
    if [ "${#bg_keys[@]}" -eq 0 ]; then
        bg_keys=("/backdrop/screen0/monitor0/workspace0/last-image")
    fi
    local key
    for key in "${bg_keys[@]}"; do
        set_prop xfce4-desktop "$key" "$WALLPAPER" string
        set_prop xfce4-desktop "${key%/last-image}/image-style" 5 int
    done

    log "Loading the XFCE panel profile..."
    local archive="$HOME/.local/share/xfce4-panel-profiles/modded-distro-ubuntu.tar.bz2"
    mkdir -p "$(dirname "$archive")"
    tar --sort=name --format=ustar -cjf "$archive" \
        -C "$REPO_DIR/theme/panel" config.txt
    if ! xfce4-panel-profiles load "$archive"; then
        warn "The panel profile could not be applied."
    fi

    # The profile loader terminates the panel so it can reload the new
    # configuration. Wait for it to exit, then bring it back.
    for _ in $(seq 1 10); do
        pgrep -x xfce4-panel >/dev/null 2>&1 || break
        sleep 0.5
    done
    if ! pgrep -x xfce4-panel >/dev/null 2>&1; then
        nohup xfce4-panel --disable-wm-check >/dev/null 2>&1 &
    fi

    log "Configuring the Plank dock..."
    mkdir -p \
        "$HOME/.config/autostart" \
        "$HOME/.config/plank/dock1" \
        "$HOME/.local/share/plank/themes"
    install -m 644 "$REPO_DIR/theme/plank/plank.desktop" \
        "$HOME/.config/autostart/plank.desktop"

    rm -rf "$HOME/.config/plank/dock1/launchers"
    cp -a "$REPO_DIR/theme/plank/launchers" "$HOME/.config/plank/dock1/launchers"

    rm -rf "$HOME/.local/share/plank/themes/Azeny"
    cp -a "$REPO_DIR/theme/plank/Azeny" "$HOME/.local/share/plank/themes/Azeny"

    if ! dconf load /net/launchpad/plank/docks/dock1/ < "$REPO_DIR/theme/plank/dock.ini"; then
        warn "The Plank dock settings could not be loaded."
    fi
    dconf write /net/launchpad/plank/enabled-docks "['dock1']" 2>/dev/null || true
}

vnc_is_running() {
    local server
    server="$(command -v vncserver || command -v tigervncserver || true)"
    [ -n "$server" ] || return 1
    "$server" -list 2>/dev/null | grep -qE '^:[0-9]+([[:space:]]|$)'
}

session_env_value() {
    local key="$1" pid value
    for pid in $(pgrep -x xfce4-session 2>/dev/null || true); do
        value="$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null |
            sed -n "s/^${key}=//p" | sed -n '1p' || true)"
        if [ -n "$value" ]; then
            printf '%s\n' "$value"
            return 0
        fi
    done
    return 1
}

# Prefer the D-Bus session of the running desktop so changes are live.
use_session_environment() {
    local value
    if value="$(session_env_value DBUS_SESSION_BUS_ADDRESS)"; then
        export DBUS_SESSION_BUS_ADDRESS="$value"
    fi
    if value="$(session_env_value DISPLAY)"; then
        export DISPLAY="$value"
    fi
}

if [ "${1:-}" = "--apply" ]; then
    shift
    STARTED_VNC=0
    stop_started_vnc() {
        if [ "$STARTED_VNC" = "1" ]; then
            vncstop >/dev/null 2>&1 || true
        fi
    }
    trap 'stop_started_vnc; cleanup_repo' EXIT

    if [ "${1:-}" = "--start-vnc" ]; then
        log "Starting a temporary VNC session..."
        vncstart
        STARTED_VNC=1
        export DISPLAY=":1"

        # Wait for XFCE to create its desktop/backdrop configuration.
        for _ in $(seq 1 30); do
            if xfconf-query -c xfce4-desktop -l 2>/dev/null | grep -q '/last-image$'; then
                break
            fi
            sleep 1
        done

        # xfce4-session may have joined a bus other than the one started by
        # dbus-run-session; use the session's own bus when it exists.
        use_session_environment
    fi

    apply_settings
    stop_started_vnc
    STARTED_VNC=0
    exit 0
fi

if vnc_is_running || pgrep -x xfce4-session >/dev/null 2>&1; then
    log "An XFCE session is already running. Applying the theme live..."
    use_session_environment
    if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
        apply_settings
        if command -v plank >/dev/null 2>&1 && ! pgrep -x plank >/dev/null 2>&1; then
            nohup plank >/dev/null 2>&1 &
        fi
    else
        warn "Could not read the running desktop's D-Bus address; writing the settings offline."
        MODDED_DISTRO_DIR="$REPO_DIR" SKIP_PACKAGES=1 \
            dbus-run-session -- bash "$SELF" --apply
        warn "Restart VNC (vncstop && vncstart) to see the changes."
    fi
else
    MODDED_DISTRO_DIR="$REPO_DIR" SKIP_PACKAGES=1 \
        dbus-run-session -- bash "$SELF" --apply --start-vnc
fi

log "Theme applied."
