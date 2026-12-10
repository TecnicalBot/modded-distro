[![IMAGE](https://raw.githubusercontent.com/TecnicalBot/modded-distro/main/images/ubuntu.jpg)](https://youtu.be/gzbHaxuWT2E)

<p align="center"><b>Easily install a full Ubuntu Desktop on Android without root</b></p>

## Features

- Looks and feels like the official Ubuntu Desktop (Yaru theme, wallpapers, Plank dock)
- Lightweight (uses the XFCE desktop environment)
- Audio output fixed and working
- Firefox ESR installed from Mozilla's APT repository (Ubuntu's `firefox` package is a Snap
  wrapper, and Snap does not work under PRoot)
- No root required
- **Never deletes an existing Ubuntu installation unless you ask it to**

## Video Guide

[![IMAGE](https://raw.githubusercontent.com/TecnicalBot/modded-distro/main/images/thumbnail.jpg)](https://youtu.be/gzbHaxuWT2E)

## Tested On

- Android 12
- Android 13 and newer (see [Phantom process killer](#phantom-process-killer))

## Prerequisites

- Android device (no root required)
- Termux (install from the official
  <a href="https://github.com/termux/termux-app/releases/latest">GitHub releases</a>,
  not the Play Store version)
- VNC Viewer (from the
  <a href="https://play.google.com/store/apps/details?id=com.realvnc.viewer.android">Play Store</a>)
- At least 4 GB of free storage
- An internet connection for the first installation

## Installation

Paste the following command into Termux:

```bash
curl -fsSL https://raw.githubusercontent.com/TecnicalBot/modded-distro/main/install.sh | bash
```

Without any option the installer:

- installs Ubuntu 24.04 when no Ubuntu container exists, or
- repairs the desktop and reapplies the theme when Ubuntu is already installed.

Your files inside Ubuntu are **kept** in both cases.

### Install only the theme on an existing Ubuntu

If you already have Ubuntu installed and only want the Ubuntu theme on top of it:

```bash
curl -fsSL https://raw.githubusercontent.com/TecnicalBot/modded-distro/main/install.sh | bash -s -- --theme
```

This keeps the container, installs the theme packages, and applies the wallpaper, Yaru
themes, XFCE panel profile and Plank dock. It also refreshes the `vncstart`/`vncstop`
helpers and installs the apps used by the dock (Firefox ESR and gedit). XFCE must already
be installed; if it is not, run `--full` instead so the desktop is provisioned first.

### Other options

| Option | What it does |
| --- | --- |
| `--full` | Install or repair the desktop, then apply the theme. Keeps your data. |
| `--theme` | Apply only the theme to an existing Ubuntu installation. |
| `--reset` | **Delete the Ubuntu container** and install it from scratch. All data inside Ubuntu is lost. |
| `--uninstall` | Remove the Ubuntu container, the `ubuntu` launcher and the Termux audio hook. |
| `-h`, `--help` | Show the help text. |

Examples:

```bash
# Repair an existing installation without deleting anything
curl -fsSL https://raw.githubusercontent.com/TecnicalBot/modded-distro/main/install.sh | bash -s -- --full

# Completely reinstall Ubuntu (DATA LOSS)
curl -fsSL https://raw.githubusercontent.com/TecnicalBot/modded-distro/main/install.sh | bash -s -- --reset

# Uninstall
curl -fsSL https://raw.githubusercontent.com/TecnicalBot/modded-distro/main/install.sh | bash -s -- --uninstall
```

## Starting Ubuntu

```bash
ubuntu
```

The default user is `ubuntu` and the default password on a fresh installation is `ubuntu`.
The password is only set when the user is first created, so an existing installation is
not changed.

### Starting the desktop

Inside Ubuntu:

```bash
vncstart
vncstop
```

Connect the VNC Viewer app to:

- Address: `127.0.0.1:5901`
- Password: `ubuntu`

TigerVNC is configured to listen on localhost only, which is what the VNC Viewer on the
same Android device needs.

Change the VNC password from inside Ubuntu:

```bash
vncpasswd
```

`vncstart` clears stale `:1` locks and reuses display `:1`, so the viewer does not end up
connecting to a black screen while the server moved to `:2`.

## Audio

Termux PulseAudio is started automatically and the Ubuntu user gets:

```bash
export PULSE_SERVER=tcp:127.0.0.1
```

If audio stops working after Termux restarts, run:

```bash
pulseaudio --start --load="module-native-protocol-tcp auth-ip-acl=127.0.0.1 auth-anonymous=1" --exit-idle-time=-1
```

The installer also adds this command to your Termux `~/.bashrc` so new Termux sessions
start it automatically.

## Firefox

Ubuntu's `firefox` package installs a Snap wrapper, and Snap cannot run inside PRoot. The
installer therefore adds Mozilla's official APT repository and installs `firefox-esr`.

The bundled `fixes/user.js` disables the sandboxes that cannot work under PRoot:

```js
user_pref("security.sandbox.content.level", 0);
user_pref("media.cubeb.sandbox", false);
user_pref("media.allow-audio-non-utility", true);
user_pref("media.rdd-process.enabled", false);
```

## Phantom process killer

Android 12 and newer may silently kill the processes that make up the Ubuntu session.
If Ubuntu or VNC dies after a while, connect the device to a computer with ADB and apply
the fix for your Android version.

Android 12:

```bash
adb shell "device_config set_sync_disabled_for_tests persistent"
adb shell "device_config put activity_manager max_phantom_processes 2147483647"
```

Android 12L / 13 and newer:

```bash
adb shell "settings put global settings_enable_monitor_phantom_procs false"
```

You can also run `termux-wake-lock` in Termux to ask Android not to suspend Termux while
the desktop is running.

## Uninstall

The easiest way:

```bash
curl -fsSL https://raw.githubusercontent.com/TecnicalBot/modded-distro/main/install.sh | bash -s -- --uninstall
```

This removes the Ubuntu container and all data inside it, the `ubuntu` launcher and the
audio block in Termux's `~/.bashrc`. Termux packages such as `proot-distro` and
`pulseaudio` are left installed because other things may use them.

Manual removal:

```bash
proot-distro remove ubuntu
rm -f "$PREFIX/bin/ubuntu"
```

Then remove the `# >>> modded-distro audio >>>` block from `~/.bashrc` if you added it.

## Troubleshooting

- **VNC connects but the screen is black:** run `vncstop` and then `vncstart` inside
  Ubuntu. The scripts remove stale X locks and force display `:1`.
- **`ubuntu: command not found`:** reopen Termux, or run
  `proot-distro login --user ubuntu ubuntu`.
- **`firefox-esr` is missing:** run the installer with `--full` so it can add Mozilla's
  repository and retry the installation.
- **The desktop package installation hangs:** the installer neutralises the `udisks2`
  post-install script, which cannot run under PRoot, before configuring packages.
- **Older proot-distro:** proot-distro v5 or newer is required for the pinned Ubuntu
  24.04 image. Run `pkg upgrade` in Termux and reinstall with `--reset`.

## License

See [LICENSE](LICENSE).
