# ASUS C423N / C432N Chromebook — Debian 13 (XFCE) Adaptation

Hardware patches, audio/keyboard fixes, boot tuning, and UI setup for running native Debian 13 (`trixie`) + XFCE on an Apollo Lake Chromebook (`Google Rabbid` / `Coral` baseboard — ASUS C423N, repo originally named `C432N`).

> **Prerequisites:** You have already flashed [MrChromebox](https://mrchromebox.tech/) Full ROM (UEFI) and installed native Debian 13 (`amd64`) on the internal eMMC. This is not a Crouton/chroot guide.

[中文文档](README_CN.md)

## Recommended Usage: Let Your AI Agent Deploy It

Clone this repo and point your AI coding/SSH agent at it instead of running everything manually:

```text
Read README.md and driver-patches/AUDIO_DRIVER_FIX.md in this repo, then inspect my Chromebook over SSH (check DMI board name, kernel version, audio card/PCM layout, UID, and desktop environment first). Adapt any hardcoded UID (1000) or sink/device names to match my machine, deploy the audio, top-row keyboard, boot speed, UI, and optional power/Firefox tweaks step by step, and verify each piece after applying.
```

## Hardware Baseline

| Component | Spec |
|---|---|
| Board / CPU | `Google Rabbid` (`Coral`), Intel Celeron N3350 (Apollo Lake / BXT) |
| RAM / Display | 4 GB RAM, 32 GB eMMC, 14" 1366×768 |
| Audio | Intel SOF `sof-bxtda7219max` — MAX98357A speaker (`hw:0,0`), DA7219 headset (`hw:0,1`, I2C `0x1a`), DMIC (`hw:0,99`) |
| Input / BT | Elan multi-touch touchpad, Intel `8087:0a2a` BT 4.2 |
| OS / Kernel | Debian 13 `trixie`, pinned to `6.12.90+deb13-amd64` |

---

## What Each Part Fixes

- **Speakers & DMIC (`driver-patches/patch_da7219.py`)**: Upstream `sof_da7219.c` dropped the `bxt_da7219_mx98357a` match and ACPI misreports DA7219 on SSP2 instead of SSP1. Builds an uncompressed `.ko` (re-run on kernel upgrades). Details: [AUDIO_DRIVER_FIX.md](driver-patches/AUDIO_DRIVER_FIX.md).
- **3.5mm Headphones (`da7219-pll-fix.*`, `chromebook-audio-switch.*`, `pulse-default.pa`)**: Fixes `auto_null` fallback, dual-PCM (`hw:0,0` vs `hw:0,1`) routing with broken UCM2, and a **6.25× DA7219 PLL clock mismatch** (`19.2 MHz` topology clock vs `3.072 MHz` BCLK) that kept `SRM_LOCK = 0`. Details: [AUDIO_DRIVER_FIX.md](driver-patches/AUDIO_DRIVER_FIX.md).
- **Top-Row ChromeOS Keys & OSD (`90-chromebook-toprow.hwdb`, `90-chromebook-keyboard.conf`, `window-overview.sh`, `chromebook-osd.sh`)**: Kernel `atkbd` `hwdb` + `pc105` XKB replacing `xmodmap` / `chromebook-volumed`. F1–F4 pass natively to browsers, F5 maps to `KEY_SCALE` (`XF86LaunchA`) for `rofi` window overview, and volume/brightness step linearly.
- **Closed-Lid AC Auto-Boot & Wake Guard (`power-management/`, Zero Polling)**: On MrChromebox UEFI, plugging in USB-C power while shut down can make the EC auto-power-on the laptop (and `Chrome EC: Set S5 LAZY WAKE mask failed` leaves AC/EC wake triggers enabled). Instead of polling, `acpi.ec_no_wakeup=1` + `90-disable-ac-wakeup.rules` blocks S3 AC wakeups, and `lid-watch.sh` runs **once** at startup (`Type=oneshot`, 0% background CPU): if booted within 120s with the lid closed and no external monitor, it powers off cleanly instead of leaving the machine stuck in suspend. Normal battery idle sleep (15 min) is handled natively by `xfce4-power-manager`.
- **Touchpad & Shutdown Cleanup (`chromebook-gestured.*`, `daily-optimizations/`)**: 3-finger gestures and shutdown cache cleanup (keeps logins/cookies).

---

## UI & Boot Splash (`xfce-ui/`)

- **Desktop**: `WhiteSur-Dark-solid` GTK/XFWM4 theme + `Papirus-Dark` icons + `WhiteSur-cursors` + `Inter` / `更纱黑体 SC` (`Sarasa Gothic SC`) UI fonts + `JetBrains Mono` / `Sarasa Fixed SC` terminal fonts, paired with [gtk.css](xfce-ui/gtk.css) (28px menu height, high-contrast panel pager).
- **Boot Splash (`xfce-ui/plymouth-debian-zen/`)**: Minimal dark (`#0e1014`) Plymouth `script` theme with a centered `debian 13` logo and 6 fading low-contrast boot log lines (errors highlight in red).

| Desktop (WhiteSur + Sarasa / Inter / JetBrains Mono) | Plymouth `debian-zen` Boot Splash |
|---|---|
| ![Desktop Preview](assets/desktop-preview.png) | ![Boot Splash Preview](assets/boot-splash.png) |

---

## Quick Setup

> Note: `chromebook-audio-switch.sh` and `chromebook-audio-switch.service` default to `/run/user/1000`. Update `1000` if your desktop user's UID differs.

### 1. Audio (Speakers + 3.5mm Headphones)
Follow [AUDIO_DRIVER_FIX.md](driver-patches/AUDIO_DRIVER_FIX.md) to compile `snd-soc-sof_da7219.ko`, then deploy the headphone switcher and PLL service:
```bash
# As root:
cp driver-patches/i2c-dev.conf /etc/modules-load.d/
cp driver-patches/da7219-pll-fix.py driver-patches/chromebook-audio-switch.sh /usr/local/bin/
chmod +x /usr/local/bin/da7219-pll-fix.py /usr/local/bin/chromebook-audio-switch.sh
cp driver-patches/da7219-pll-fix.service /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now da7219-pll-fix.service
# Also lock [Element Line Out] and [Element Spk] in PulseAudio analog-output-*.conf (see AUDIO_DRIVER_FIX.md)

# As desktop user:
mkdir -p ~/.config/pulse ~/.config/systemd/user
cp driver-patches/pulse-default.pa ~/.config/pulse/default.pa
cp driver-patches/chromebook-audio-switch.service ~/.config/systemd/user/
systemctl --user daemon-reload && systemctl --user enable --now chromebook-audio-switch.service
```

### 2. Top-Row Keys, OSD, Window Overview & Gestures
```bash
apt install -y dunst brightnessctl rofi

# As root:
cp driver-patches/90-chromebook-toprow.hwdb /etc/udev/hwdb.d/
cp driver-patches/90-chromebook-keyboard.conf /etc/X11/xorg.conf.d/
sed -i 's/^XKBMODEL=.*/XKBMODEL="pc105"/' /etc/default/keyboard
systemd-hwdb update && udevadm trigger --action=change /sys/class/input/event0

cp driver-patches/chromebook-osd.sh driver-patches/window-overview.sh driver-patches/chromebook-gestured.py /usr/local/bin/
chmod +x /usr/local/bin/chromebook-osd.sh /usr/local/bin/window-overview.sh /usr/local/bin/chromebook-gestured.py
cp driver-patches/chromebook-gestured.service /etc/systemd/system/
cp driver-patches/dunstrc /etc/dunst/
systemctl enable --now chromebook-gestured.service

# As desktop user (ensure XF86Back/Forward/Reload have no custom overrides):
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86LaunchA -n -t string -s /usr/local/bin/window-overview.sh
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86AudioRaiseVolume -n -t string -s "/usr/local/bin/chromebook-osd.sh volume-up"
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86AudioLowerVolume -n -t string -s "/usr/local/bin/chromebook-osd.sh volume-down"
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86AudioMute -n -t string -s "/usr/local/bin/chromebook-osd.sh volume-mute"
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86MonBrightnessUp -n -t string -s "/usr/local/bin/chromebook-osd.sh brightness-up"
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86MonBrightnessDown -n -t string -s "/usr/local/bin/chromebook-osd.sh brightness-down"
```

### 3. UI, Fonts & Plymouth Boot Splash
```bash
apt install -y fonts-sarasa-gothic plymouth plymouth-label
mkdir -p ~/.config/gtk-3.0 && cp xfce-ui/gtk.css ~/.config/gtk-3.0/

# Install Plymouth debian-zen boot splash:
sudo cp -r xfce-ui/plymouth-debian-zen /usr/share/plymouth/themes/debian-zen
sudo plymouth-set-default-theme -R debian-zen
sudo systemctl mask plymouth-quit-wait.service
```

### 4. Boot Speed & Low-RAM Tuning (~14.5s to Desktop)
```bash
# /etc/default/grub (then run update-grub):
GRUB_TIMEOUT=0
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash loglevel=3 pci-stub.ids=8086:5ab6 nowatchdog audit=0 module_blacklist=edac_pnd2,cros_ec_lpcs,i2c_i801 acpi.ec_no_wakeup=1"

# /etc/modprobe.d/chromebook-optimizations.conf (skip probe via /bin/true):
blacklist mach_patch
blacklist snd_soc_avs
blacklist snd_soc_avs_da7219
blacklist snd_soc_avs_dmic
blacklist snd_soc_avs_hdaudio
blacklist microcode
blacklist edac_pnd2
blacklist parport_pc
blacklist ppdev
blacklist lp
blacklist cros_ec_lpcs
blacklist i2c_i801
install edac_pnd2 /bin/true
install i2c_i801 /bin/true
install cros_ec_lpcs /bin/true

# Memory, journald & shutdown cleanup:
printf "vm.swappiness=10\nvm.vfs_cache_pressure=50\n" > /etc/sysctl.d/99-chromebook-memory.conf
mkdir -p /etc/systemd/journald.conf.d
printf "[Journal]\nSystemMaxUse=20M\nMaxRetentionSec=2week\n" > /etc/systemd/journald.conf.d/size-limit.conf
cp daily-optimizations/cleanup-caches.sh /usr/local/bin/ && chmod +x /usr/local/bin/cleanup-caches.sh
cp daily-optimizations/cleanup-caches.service /etc/systemd/system/ && systemctl enable cleanup-caches

# Trim boot services (switch fstrim to weekly timer):
systemctl disable NetworkManager-wait-online.service ModemManager.service avahi-daemon.service cups.service cups-browsed.service preload.service networking.service fstrim.service
systemctl enable fstrim.timer
systemctl --user disable xfce4-screensaver xfce4-notifyd
```

### 5. Closed-Lid AC Auto-Boot & Wake Guard (One-Shot, Zero Polling)
Stops the Chromebook from staying suspended (instead of powered off) when plugging in a USB-C charger while closed, and prevents AC plug/unplug from waking S3 sleep (make sure `acpi.ec_no_wakeup=1` is in GRUB above):
```bash
sudo cp power-management/90-disable-ac-wakeup.rules /etc/udev/rules.d/
sudo cp power-management/10-suspend-user.rules /etc/polkit-1/rules.d/
mkdir -p ~/.local/bin ~/.config/systemd/user
cp power-management/lid-watch.sh ~/.local/bin/ && chmod +x ~/.local/bin/lid-watch.sh
cp power-management/lid-watch.service ~/.config/systemd/user/
systemctl --user daemon-reload && systemctl --user enable --now lid-watch.service
```

### 6. Optional: Firefox VA-API & 4 GB RAM Tuning
On Debian 13 (X11), `intel_gpu_top` shows Firefox ESR is the main browser that reliably engages the N3350 `VDBOX` hardware decoder (Chromium/Falkon/Epiphany fall back to CPU). To keep it from eating all 4 GB RAM:
1. Deploy `driver-patches/policies.json` to `/usr/share/firefox-esr/distribution/` (with `intel-media-va-driver` & `mesa-va-drivers`) — enables VA-API, low-memory tab unloading (`browser.tabs.unloadOnLowMemory`), and 5-minute session writes.
2. Cap memory in `about:config` / `user.js`: `dom.ipc.processCount = 2` (or `1`), `browser.sessionhistory.max_total_viewers = 4`, `browser.sessionhistory.contentViewerTimeout = 180`, `browser.cache.disk.capacity = 51200`, `browser.cache.memory.capacity = 20480` (optionally `apt-mark hold firefox-esr`).

## License

MIT
