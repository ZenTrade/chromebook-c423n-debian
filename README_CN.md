# ASUS C423N / C432N Chromebook — Debian 13 (XFCE) 适配方案

针对 Apollo Lake 架构 Chromebook（DMI 为 `Google Rabbid` / `Coral` 主板，常见型号 ASUS C423N，建库时误写成了 `C432N`）的原生 Debian 13 (`trixie`) + XFCE 硬件补丁、开机提速与界面配置。

> **前提**：已刷好 [MrChromebox](https://mrchromebox.tech/) Full ROM（UEFI 固件）并把原生 Debian 13 (`amd64`) 装入内置 eMMC（非 Crouton / chroot 方案）。

[English](README.md)

## 推荐用法：让 AI Agent 读仓库帮你自动配

不用自己一条条敲命令。克隆仓库后，把下面这段提示词交给你的 AI 编程/运维助手即可：

```text
请先阅读本仓库的 README_CN.md 和 driver-patches/AUDIO_DRIVER_FIX.md，然后通过 SSH 连接我的 Chromebook，先核对主板 DMI、内核版本、声卡 PCM 结构、当前桌面用户 UID 和桌面环境。根据我机器的实际环境替换脚本里的 UID（默认 1000）或设备名，分步部署声卡补丁、耳机双通路与 PLL 修正、顶行功能键、开机加速、界面主题及可选的休眠/Firefox 内存优化，每步做完后在真机上验收确认。
```

## 硬件基线

| 项目 | 参数 |
|---|---|
| 主板 / CPU | `Google Rabbid`（`Coral`），Intel Celeron N3350（Apollo Lake / BXT） |
| 内存 / 屏幕 | 4 GB 内存，32 GB eMMC，14 寸 1366×768 |
| 音频 | Intel SOF `sof-bxtda7219max`：外放 MAX98357A (`hw:0,0`)、耳机 DA7219 (`hw:0,1`, I2C `0x1a`)、数字麦 (`hw:0,99`) |
| 外设 | Elan 多点触控板，Intel `8087:0a2a` 蓝牙 4.2 |
| 系统 / 内核 | Debian 13 `trixie`，锁定 `6.12.90+deb13-amd64` |

---

## 各模块解决什么问题

- **外放与数字麦（`driver-patches/patch_da7219.py`）**：上游内核漏了 `bxt_da7219_mx98357a` 匹配项且 ACPI 错报 SSP2（实际在 SSP1）。需打补丁编译**未压缩 `.ko`**（升内核需重编）。详见 [AUDIO_DRIVER_FIX.md](driver-patches/AUDIO_DRIVER_FIX.md)。
- **3.5mm 耳机（`da7219-pll-fix.*`、`chromebook-audio-switch.*`、`pulse-default.pa`）**：解决开机退回 `auto_null`、双独立 PCM 路由与 UCM2 截断失效，以及最关键的 **DA7219 PLL 分频算错 6.25 倍**（19.2 MHz 拓扑时钟 vs 3.072 MHz BCLK 导致 `SRM_LOCK = 0` 静音）。详见 [AUDIO_DRIVER_FIX.md](driver-patches/AUDIO_DRIVER_FIX.md)。
- **ChromeOS 顶行键与 OSD（`90-chromebook-toprow.hwdb`、`90-chromebook-keyboard.conf`、`window-overview.sh`、`chromebook-osd.sh`）**：内核 `atkbd` `hwdb` + `pc105` 彻底替代易失效的 `xmodmap` / `chromebook-volumed`。F1–F4 直通浏览器，F5 映射 `KEY_SCALE` (`XF86LaunchA`) 呼出 `rofi` 窗口概览，音量/亮度线性步进。
- **防合盖插电自动开机误入待机（`power-management/`，零轮询）**：MrChromebox 固件下合盖插 USB-C 充电可能触发 EC 硬件自动开机，原本一开机又会被旧脚本塞进待机，导致每次充完电都要进系统手动关机。现在改用两层零轮询防护：`acpi.ec_no_wakeup=1` + `90-disable-ac-wakeup.rules` 屏蔽电池/EC/USB 的 S3 唤醒；`lid-watch.sh` 改为**开机一次性执行**（`Type=oneshot`，完事即退、0 后台占用）——仅当开机 120 秒内检测到合盖且无外接显示器时直接执行 `systemctl poweroff -i` 关机，日常不插电闲置 15 分钟休眠直接交给 `xfce4-power-manager`。
- **触控板与关机清理（`chromebook-gestured.*`、`daily-optimizations/`）**：三指手势切工作区/显桌面，关机前自动清浏览器/微信/shader/APT 缓存（保留登录态）。

---

## 界面、字体与开机画面（`xfce-ui/`）

- **桌面外观**：`WhiteSur-Dark-solid` GTK/窗口主题 + `Papirus-Dark` 图标 + `WhiteSur-cursors` 光标；界面字体 `Inter` + `更纱黑体 SC`（`Sarasa Gothic SC`），终端字体 `JetBrains Mono` / `Sarasa Fixed SC`，配合 [gtk.css](xfce-ui/gtk.css) 微调菜单行距与面板工作区对比度。
- **开机画面（`xfce-ui/plymouth-debian-zen/`）**：纯暗色（`#0e1014`）极简 Plymouth 主题，居中显示 `debian 13` 标志，下方保留 6 行低对比度渐隐启动日志（遇到 `fail/error/timeout` 自动标红）。

| 桌面效果（WhiteSur + 更纱黑体 / Inter / JetBrains Mono） | Plymouth `debian-zen` 开机画面 |
|---|---|
| ![桌面预览](assets/desktop-preview.png) | ![开机画面预览](assets/boot-splash.png) |

---

## 快速部署

> 注意：`chromebook-audio-switch.sh` 和 `chromebook-audio-switch.service` 默认写了 `/run/user/1000`，如果 UID 不是 `1000` 请先修改。

### 1. 音频（外放补丁 + 3.5mm 耳机）
先按 [AUDIO_DRIVER_FIX.md](driver-patches/AUDIO_DRIVER_FIX.md) 编译安装 `snd-soc-sof_da7219.ko`，再部署耳机切换与 PLL 修正：
```bash
# root 权限下执行：
cp driver-patches/i2c-dev.conf /etc/modules-load.d/
cp driver-patches/da7219-pll-fix.py driver-patches/chromebook-audio-switch.sh /usr/local/bin/
chmod +x /usr/local/bin/da7219-pll-fix.py /usr/local/bin/chromebook-audio-switch.sh
cp driver-patches/da7219-pll-fix.service /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now da7219-pll-fix.service
# 同时按 AUDIO_DRIVER_FIX.md 在 PulseAudio analog-output-*.conf 末尾锁死 Line Out / Spk

# 桌面用户下执行：
mkdir -p ~/.config/pulse ~/.config/systemd/user
cp driver-patches/pulse-default.pa ~/.config/pulse/default.pa
cp driver-patches/chromebook-audio-switch.service ~/.config/systemd/user/
systemctl --user daemon-reload && systemctl --user enable --now chromebook-audio-switch.service
```

### 2. 顶行键、OSD、窗口概览与触控板手势
```bash
apt install -y dunst brightnessctl rofi

# root 权限下执行：
cp driver-patches/90-chromebook-toprow.hwdb /etc/udev/hwdb.d/
cp driver-patches/90-chromebook-keyboard.conf /etc/X11/xorg.conf.d/
sed -i 's/^XKBMODEL=.*/XKBMODEL="pc105"/' /etc/default/keyboard
systemd-hwdb update && udevadm trigger --action=change /sys/class/input/event0

cp driver-patches/chromebook-osd.sh driver-patches/window-overview.sh driver-patches/chromebook-gestured.py /usr/local/bin/
chmod +x /usr/local/bin/chromebook-osd.sh /usr/local/bin/window-overview.sh /usr/local/bin/chromebook-gestured.py
cp driver-patches/chromebook-gestured.service /etc/systemd/system/
cp driver-patches/dunstrc /etc/dunst/
systemctl enable --now chromebook-gestured.service

# 桌面用户下绑定快捷键（确保 /commands/custom/ 下无 XF86Back/Forward/Reload 拦截）：
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86LaunchA -n -t string -s /usr/local/bin/window-overview.sh
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86AudioRaiseVolume -n -t string -s "/usr/local/bin/chromebook-osd.sh volume-up"
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86AudioLowerVolume -n -t string -s "/usr/local/bin/chromebook-osd.sh volume-down"
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86AudioMute -n -t string -s "/usr/local/bin/chromebook-osd.sh volume-mute"
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86MonBrightnessUp -n -t string -s "/usr/local/bin/chromebook-osd.sh brightness-up"
xfconf-query -c xfce4-keyboard-shortcuts -p /commands/custom/XF86MonBrightnessDown -n -t string -s "/usr/local/bin/chromebook-osd.sh brightness-down"
```

### 3. 界面、字体与 Plymouth 开机画面
```bash
apt install -y fonts-sarasa-gothic plymouth plymouth-label
mkdir -p ~/.config/gtk-3.0 && cp xfce-ui/gtk.css ~/.config/gtk-3.0/

# 安装 debian-zen 开机画面：
sudo cp -r xfce-ui/plymouth-debian-zen /usr/share/plymouth/themes/debian-zen
sudo plymouth-set-default-theme -R debian-zen
sudo systemctl mask plymouth-quit-wait.service
```

### 4. 开机提速与低内存调优（实测约 14.5 秒进桌面）
```bash
# /etc/default/grub（改完运行 update-grub）：
GRUB_TIMEOUT=0
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash loglevel=3 pci-stub.ids=8086:5ab6 nowatchdog audit=0 module_blacklist=edac_pnd2,cros_ec_lpcs,i2c_i801 acpi.ec_no_wakeup=1"

# /etc/modprobe.d/chromebook-optimizations.conf（用 /bin/true 彻底跳过无用硬件探测）：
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

# 内存、journald 上限与关机清缓存：
printf "vm.swappiness=10\nvm.vfs_cache_pressure=50\n" > /etc/sysctl.d/99-chromebook-memory.conf
mkdir -p /etc/systemd/journald.conf.d
printf "[Journal]\nSystemMaxUse=20M\nMaxRetentionSec=2week\n" > /etc/systemd/journald.conf.d/size-limit.conf
cp daily-optimizations/cleanup-caches.sh /usr/local/bin/ && chmod +x /usr/local/bin/cleanup-caches.sh
cp daily-optimizations/cleanup-caches.service /etc/systemd/system/ && systemctl enable cleanup-caches

# 精简开机启动项（把 fstrim 改成每周定时任务）：
systemctl disable NetworkManager-wait-online.service ModemManager.service avahi-daemon.service cups.service cups-browsed.service preload.service networking.service fstrim.service
systemctl enable fstrim.timer
systemctl --user disable xfce4-screensaver xfce4-notifyd
```

### 5. 防合盖充电自动开机与误唤醒
解决“关机状态下合盖插电自动开机，却卡在待机而不是关机”的问题，并防止待机时插拔电源被唤醒（需配合上方 GRUB 中的 `acpi.ec_no_wakeup=1`）：
```bash
sudo cp power-management/90-disable-ac-wakeup.rules /etc/udev/rules.d/
sudo cp power-management/10-suspend-user.rules /etc/polkit-1/rules.d/
mkdir -p ~/.local/bin ~/.config/systemd/user
cp power-management/lid-watch.sh ~/.local/bin/ && chmod +x ~/.local/bin/lid-watch.sh
cp power-management/lid-watch.service ~/.config/systemd/user/
systemctl --user daemon-reload && systemctl --user enable --now lid-watch.service
```

### 6. 可选：Firefox 内存瘦身与 VA-API 硬解（4 GB 内存）
在 Debian 13 (X11) 上用 `intel_gpu_top` 实测，Firefox ESR 是少数能稳定调通 N3350 `VDBOX` 核显硬解的浏览器（Chromium / Falkon / Epiphany 均回退软解），但默认多进程很容易吃掉 1.3 GB+ 内存：
1. 部署 [policies.json](driver-patches/policies.json) 到 `/usr/share/firefox-esr/distribution/`（配合 `intel-media-va-driver` / `mesa-va-drivers`），开启 VA-API 硬解、低内存自动卸载闲置标签页（`browser.tabs.unloadOnLowMemory`）并把会话写入拉长到 5 分钟减少 eMMC 磨损。
2. 在 `about:config` 或 `user.js` 中按需限制进程与缓存：`dom.ipc.processCount = 2`（极度吃紧可设 `1`）、`browser.sessionhistory.max_total_viewers = 4`、`browser.sessionhistory.contentViewerTimeout = 180`、`browser.cache.disk.capacity = 51200`、`browser.cache.memory.capacity = 20480`（可配合 `sudo apt-mark hold firefox-esr` 锁定 ESR 版本）。

## License

MIT
