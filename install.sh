#!/data/data/com.termux/files/usr/bin/bash

set -Eeuo pipefail
IFS=$'\n\t'

R="$(printf '\033[1;31m')"
G="$(printf '\033[1;32m')"
Y="$(printf '\033[1;33m')"
W="$(printf '\033[1;37m')"
C="$(printf '\033[1;36m')"

REPO_URL="https://github.com/TecnicalBot/modded-distro"
REPO_TARBALL="$REPO_URL/archive/refs/heads/main.tar.gz"
PD_BASE="${PREFIX:-}/var/lib/proot-distro"
CONTAINER="ubuntu"

MODE="full"
ASSETS=""
TMP_ASSETS=""
SERVICES_OFF=0

log()  { printf '%s%s%s\n' "$G" "$*" "$W"; }
warn() { printf '%s%s%s\n' "$Y" "$*" "$W" >&2; }
die()  { printf '%s%s%s\n' "$R" "$*" "$W" >&2; exit 1; }

usage() {
    cat <<EOF
Usage: install.sh [OPTION]

Without an option the installer installs Ubuntu when it is missing, or
repairs the desktop and reapplies the theme when Ubuntu already exists.
Your data inside Ubuntu is never deleted unless you pass --reset.

Options:
  --full        Install/repair the desktop and apply the theme (keeps data)
  --theme       Apply the theme to an existing Ubuntu installation (keeps data)
  --reset       Delete the Ubuntu container and install it from scratch (DATA LOSS)
  --uninstall   Remove the Ubuntu container, the launcher and the audio hook
  -h, --help    Show this help

Examples:
  curl -fsSL $REPO_URL/raw/main/install.sh | bash
  curl -fsSL $REPO_URL/raw/main/install.sh | bash -s -- --theme
  curl -fsSL $REPO_URL/raw/main/install.sh | bash -s -- --reset
EOF
}

for arg in "$@"; do
    case "$arg" in
        --full)              MODE="full" ;;
        --theme|--theme-only) MODE="theme" ;;
        --reset)             MODE="reset" ;;
        --uninstall)         MODE="uninstall" ;;
        -h|--help)           usage; exit 0 ;;
        *)                   die "Unknown option: $arg (use --help)" ;;
    esac
done

banner() {
    clear 2>/dev/null || true
    printf '%s████████╗██████╗  ██████╗ ████████╗\n' "$C"
    printf '╚══██╔══╝██╔══██╗██╔═══██╗╚══██╔══╝\n'
    printf '   ██║   ██████╔╝██║   ██║   ██║   \n'
    printf '   ██║   ██╔══██╗██║   ██║   ██║   \n'
    printf '   ██║   ██████╔╝╚██████╔╝   ██║   \n'
    printf '   ╚═╝   ╚═════╝  ╚═════╝    ╚═╝   \n%s' "$W"
    printf '%s                By Technical Bot\n%s' "$Y" "$W"
}

cleanup() {
    # Never leave the container with services disabled if we abort midway.
    if [ "$SERVICES_OFF" = "1" ] && container_exists; then
        container_services_on >/dev/null 2>&1 || true
    fi
    if [ -n "$TMP_ASSETS" ] && [ -d "$TMP_ASSETS" ]; then
        rm -rf "$TMP_ASSETS"
    fi
}
trap cleanup EXIT

download_to() {
    local url="$1" out="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL "$url" -o "$out"
    elif command -v wget >/dev/null 2>&1; then
        wget -qO "$out" "$url"
    else
        die "Neither curl nor wget is available."
    fi
}

prepare_assets() {
    if [ -n "${MODDED_DISTRO_DIR:-}" ] && [ -d "$MODDED_DISTRO_DIR/theme" ]; then
        ASSETS="$MODDED_DISTRO_DIR"
        return
    fi

    if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
        local script_dir
        script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
        if [ -d "$script_dir/theme" ]; then
            ASSETS="$script_dir"
            return
        fi
    fi

    local tmp_parent="${TMPDIR:-${PREFIX:-/tmp}/tmp}"
    [ -d "$tmp_parent" ] || tmp_parent="/tmp"
    TMP_ASSETS="$(mktemp -d "$tmp_parent/modded-distro.XXXXXX")"
    log "Downloading theme files..."
    download_to "$REPO_TARBALL" "$TMP_ASSETS/repo.tar.gz"
    tar -xzf "$TMP_ASSETS/repo.tar.gz" -C "$TMP_ASSETS" --strip-components=1
    rm -f "$TMP_ASSETS/repo.tar.gz"
    [ -d "$TMP_ASSETS/theme" ] || die "Downloaded archive does not contain the theme directory."
    ASSETS="$TMP_ASSETS"
}

ensure_proot_distro() {
    if ! command -v proot-distro >/dev/null 2>&1; then
        log "Installing proot-distro..."
        pkg update -y
        pkg install -y proot-distro
    fi

    if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
        pkg install -y curl
    fi
}

pd_supports_oci() {
    proot-distro list --help 2>&1 | grep -q -- '--image'
}

container_exists() {
    [ -d "$PD_BASE/containers/$CONTAINER" ] || [ -d "$PD_BASE/installed-rootfs/$CONTAINER" ]
}

find_chroot() {
    if [ -d "$PD_BASE/containers/$CONTAINER/rootfs" ]; then
        printf '%s\n' "$PD_BASE/containers/$CONTAINER/rootfs"
    elif [ -d "$PD_BASE/installed-rootfs/$CONTAINER" ]; then
        printf '%s\n' "$PD_BASE/installed-rootfs/$CONTAINER"
    else
        return 1
    fi
}

ubuntu_home() {
    local chroot
    chroot="$(find_chroot)" || return 1
    [ -f "$chroot/etc/passwd" ] || return 1
    grep '^ubuntu:' "$chroot/etc/passwd" | cut -d: -f6 | sed -n '1p'
}

install_ubuntu() {
    printf '\n'
    if container_exists; then
        if [ "$MODE" = "reset" ]; then
            warn "Removing the existing Ubuntu container (all data inside it will be lost)..."
            proot-distro remove "$CONTAINER"
        else
            log "Existing Ubuntu installation found. Keeping your data."
            proot-distro login "$CONTAINER" -- true </dev/null
            return
        fi
    fi

    if pd_supports_oci; then
        # proot-distro v5 can pull a specific release. Ubuntu 24.04 is the
        # newest release its documentation recommends for desktop use.
        log "Installing Ubuntu 24.04..."
        proot-distro install ubuntu:24.04
    else
        warn "Your proot-distro is older than v5. Installing its bundled Ubuntu;"
        warn "run 'pkg upgrade' and then 'install.sh --reset' for Ubuntu 24.04."
        proot-distro install ubuntu
    fi

    # Touch the container once. On proot-distro v5 this also migrates a legacy
    # v4 rootfs to the new containers/<name>/rootfs location.
    proot-distro login "$CONTAINER" -- true </dev/null
}

# Keep maintainer scripts from trying to start services inside PRoot.
container_services_off() {
    SERVICES_OFF=1
    proot-distro login "$CONTAINER" -- bash -s <<'EOF'
set -e
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
chmod +x /usr/sbin/policy-rc.d
exit
EOF
}

container_services_on() {
    proot-distro login "$CONTAINER" -- bash -s <<'EOF'
set -e
if [ -f /usr/sbin/policy-rc.d ] &&
   [ "$(cat /usr/sbin/policy-rc.d)" = "$(printf '#!/bin/sh\nexit 101')" ]; then
    rm -f /usr/sbin/policy-rc.d
fi
exit
EOF
    SERVICES_OFF=0
}

base_provision() {
    log "Installing the XFCE desktop..."
    container_services_off
    proot-distro login "$CONTAINER" -- bash -s <<'EOF'
set -e
export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C.UTF-8

apt-get update

# udisks2's post-install script is not usable under PRoot. Install it,
# neutralise the script and configure it manually.
apt-get install -y udisks2 || true
rm -f /var/lib/dpkg/info/udisks2.postinst
: > /var/lib/dpkg/info/udisks2.postinst
dpkg --configure -a || true
apt-mark hold udisks2 || true

apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    wget \
    sudo \
    xfce4 \
    xfce4-terminal \
    gnome-terminal \
    nautilus \
    dbus-x11 \
    dbus-daemon \
    tigervnc-standalone-server \
    tigervnc-tools \
    xfonts-base \
    x11-xserver-utils \
    fonts-ubuntu \
    fonts-dejavu-core \
    xdg-utils \
    desktop-file-utils \
    shared-mime-info \
    hicolor-icon-theme \
    bzip2 \
    libpulse0 \
    libgl1-mesa-dri

chmod u+s /usr/bin/sudo
exit
EOF
}

adding_user() {
    log "Configuring the Ubuntu user..."
    proot-distro login "$CONTAINER" -- bash -s <<'EOF'
set -e

if ! id -u ubuntu >/dev/null 2>&1; then
    useradd -m -s /bin/bash ubuntu
    printf 'ubuntu:ubuntu\n' | chpasswd
fi

printf 'ubuntu ALL=(ALL:ALL) ALL\n' > /etc/sudoers.d/ubuntu
chmod 440 /etc/sudoers.d/ubuntu
if command -v visudo >/dev/null 2>&1; then
    visudo -cf /etc/sudoers.d/ubuntu >/dev/null
fi

for group in sudo audio video plugdev; do
    if getent group "$group" >/dev/null 2>&1; then
        usermod -aG "$group" ubuntu
    fi
done

# PRoot emulates setuid by honouring the setuid bit.
if [ -x /usr/bin/sudo ]; then
    chmod u+s /usr/bin/sudo
fi
exit
EOF

    cat > "$PREFIX/bin/ubuntu" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
exec proot-distro login --user ubuntu ubuntu "$@"
EOF
    chmod +x "$PREFIX/bin/ubuntu"
}

copy_assets() {
    local chroot
    chroot="$(find_chroot)" || die "Could not locate the Ubuntu root filesystem."
    rm -rf "$chroot/opt/modded-distro"
    mkdir -p "$chroot/opt/modded-distro"
    cp -a "$ASSETS/theme" "$ASSETS/fixes" "$chroot/opt/modded-distro/"
    find "$chroot/opt/modded-distro" -type d -exec chmod 755 {} +
    find "$chroot/opt/modded-distro" -type f -exec chmod 644 {} +
    chmod 755 \
        "$chroot/opt/modded-distro/theme/theme.sh" \
        "$chroot/opt/modded-distro/theme/bin/vncstart" \
        "$chroot/opt/modded-distro/theme/bin/vncstop"
}

install_theme_packages() {
    log "Installing theme packages..."
    container_services_off
    proot-distro login "$CONTAINER" -- bash -s <<'EOF'
set -e
export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C.UTF-8

apt-get update
packages="$(grep -vE '^[[:space:]]*(#|$)' /opt/modded-distro/theme/packages.txt | xargs)"
if [ -n "$packages" ]; then
    apt-get install -y $packages
fi

install -m 755 /opt/modded-distro/theme/bin/vncstart /usr/local/bin/vncstart
install -m 755 /opt/modded-distro/theme/bin/vncstop /usr/local/bin/vncstop
exit
EOF
}

install_extras() {
    log "Installing Firefox and gedit..."
    container_services_off
    proot-distro login "$CONTAINER" -- bash -s <<'EOF'
set -e
export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C.UTF-8

# Old versions of this project added the Debian repository to Ubuntu. That
# repository is not compatible with current Ubuntu releases, so remove it
# before running apt again.
sed -i '\#ftp.debian.org/debian#d' /etc/apt/sources.list 2>/dev/null || true
find /etc/apt/sources.list.d -maxdepth 1 -name 'debian*.list' -delete 2>/dev/null || true

# Ubuntu's firefox package is a snap transition package and snap cannot run
# under PRoot. Use Mozilla's official APT repository instead.
install -d -m 0755 /etc/apt/keyrings
if wget -q https://packages.mozilla.org/apt/repo-signing-key.gpg \
        -O /etc/apt/keyrings/packages.mozilla.org.asc 2>/dev/null ||
   curl -fsSL https://packages.mozilla.org/apt/repo-signing-key.gpg \
        -o /etc/apt/keyrings/packages.mozilla.org.asc; then
    printf 'deb [signed-by=/etc/apt/keyrings/packages.mozilla.org.asc] https://packages.mozilla.org/apt mozilla main\n' \
        > /etc/apt/sources.list.d/mozilla.list
    printf 'Package: *\nPin: origin packages.mozilla.org\nPin-Priority: 1000\n' \
        > /etc/apt/preferences.d/mozilla
else
    echo "Warning: could not download the Mozilla signing key; skipping Firefox."
fi

apt-get update || \
    echo "Warning: apt-get update reported errors; continuing."
apt-get install -y gedit || \
    echo "Warning: gedit could not be installed."
if [ -f /etc/apt/sources.list.d/mozilla.list ]; then
    apt-get install -y firefox-esr || \
        echo "Warning: firefox-esr could not be installed."
fi
exit
EOF
}

configure_firefox() {
    local home
    home="$(ubuntu_home)" || home="/home/ubuntu"
    proot-distro login --user ubuntu "$CONTAINER" -- env HOME="$home" bash -s <<'EOF'
set -e
if ! command -v firefox-esr >/dev/null 2>&1; then
    echo "firefox-esr is not installed; skipping profile settings."
    exit 0
fi

export MOZ_SHM_NO_SEALS=1
profiles_dir="$HOME/.mozilla/firefox"
mkdir -p "$profiles_dir"

find_profile() {
    find "$profiles_dir" -maxdepth 1 -type d \
        -name '*.default*' -print -quit 2>/dev/null || true
}

if [ -z "$(find_profile)" ]; then
    # Recent Firefox versions need a reason to exit in a headless create.
    MOZ_HEADLESS=1 MOZ_SHM_NO_SEALS=1 MOZ_DISABLE_CONTENT_SANDBOX=1 \
        timeout 90 firefox-esr -CreateProfile default-esr \
        --headless --screenshot /dev/null >/dev/null 2>&1 || true
fi

if [ -z "$(find_profile)" ]; then
    echo "Could not create a Firefox profile; skipping profile settings."
    exit 0
fi

find "$profiles_dir" -maxdepth 1 -type d \
    -name '*.default*' -print |
while IFS= read -r dir; do
    cp /opt/modded-distro/fixes/user.js "$dir/user.js"
    chmod 644 "$dir/user.js"
done
exit
EOF
}

configure_audio() {
    log "Configuring audio and the desktop environment..."

    pkg install -y pulseaudio >/dev/null 2>&1 || \
        warn "Could not install the Termux PulseAudio package."

    touch "$HOME/.bashrc"
    if ! grep -q '# >>> modded-distro audio >>>' "$HOME/.bashrc"; then
        cat >> "$HOME/.bashrc" <<'EOF'

# >>> modded-distro audio >>>
if command -v pulseaudio >/dev/null 2>&1 && ! pulseaudio --check >/dev/null 2>&1; then
    pulseaudio --start \
        --load="module-native-protocol-tcp auth-ip-acl=127.0.0.1 auth-anonymous=1" \
        --exit-idle-time=-1
fi
# <<< modded-distro audio <<<
EOF
    fi

    if command -v pulseaudio >/dev/null 2>&1 && ! pulseaudio --check >/dev/null 2>&1; then
        pulseaudio --start \
            --load="module-native-protocol-tcp auth-ip-acl=127.0.0.1 auth-anonymous=1" \
            --exit-idle-time=-1 >/dev/null 2>&1 || \
            warn "PulseAudio could not be started now; the .bashrc hook will retry."
    fi

    local home
    home="$(ubuntu_home)" || home="/home/ubuntu"
    proot-distro login --user ubuntu "$CONTAINER" -- env HOME="$home" bash -s <<'EOF'
set -e
touch "$HOME/.bashrc"
if ! grep -q '# >>> modded-distro >>>' "$HOME/.bashrc"; then
    cat >> "$HOME/.bashrc" <<'BLOCK'

# >>> modded-distro >>>
export PULSE_SERVER=tcp:127.0.0.1
export MOZ_SHM_NO_SEALS=1
export DISPLAY=:1
# <<< modded-distro <<<
BLOCK
fi
exit
EOF
}

apply_theme() {
    log "Applying the Ubuntu theme..."
    local home
    home="$(ubuntu_home)" || home="/home/ubuntu"
    proot-distro login --user ubuntu "$CONTAINER" -- \
        env HOME="$home" SKIP_PACKAGES=1 MODDED_DISTRO_DIR=/opt/modded-distro \
        bash /opt/modded-distro/theme/theme.sh </dev/null
}

uninstall_all() {
    if container_exists; then
        warn "Removing the Ubuntu container and all data inside it..."
        if command -v proot-distro >/dev/null 2>&1; then
            proot-distro remove "$CONTAINER"
        else
            rm -rf "$PD_BASE/containers/$CONTAINER" "$PD_BASE/installed-rootfs/$CONTAINER"
        fi
    else
        log "No Ubuntu container is installed."
    fi

    rm -f "$PREFIX/bin/ubuntu"

    if [ -f "$HOME/.bashrc" ]; then
        sed -i '/# >>> modded-distro audio >>>/,/# <<< modded-distro audio <<</d' "$HOME/.bashrc"
    fi

    log "Uninstall complete."
    exit 0
}

final_banner() {
    banner
    if [ "$MODE" = "theme" ]; then
        printf '\n%sTheme applied to the existing Ubuntu installation%s\n\n' "$G" "$W"
    else
        printf '\n%sInstallation completed%s\n\n' "$G" "$W"
    fi
    printf 'ubuntu        - start Ubuntu\n'
    printf 'Default user  - ubuntu (password: ubuntu on fresh installs)\n'
    printf 'VNC address   - 127.0.0.1:5901\n'
    printf 'VNC password  - ubuntu (change it with: vncpasswd)\n'
    printf 'vncstart      - start VNC (run inside Ubuntu)\n'
    printf 'vncstop       - stop VNC (run inside Ubuntu)\n'
    printf '\n'
}

termux_check() {
    if [ -z "${PREFIX:-}" ] || [ ! -d "${PREFIX:-}" ]; then
        die "This installer must be run inside Termux."
    fi
}

termux_check

if [ "$MODE" = "uninstall" ]; then
    uninstall_all
fi

ensure_proot_distro
prepare_assets

if [ "$MODE" = "theme" ] && ! container_exists; then
    die "No Ubuntu installation found. Run without --theme to install it first."
fi

install_ubuntu

if [ "$MODE" != "theme" ]; then
    base_provision
fi

copy_assets
install_theme_packages
adding_user
install_extras
configure_firefox
container_services_on
configure_audio
apply_theme
final_banner
