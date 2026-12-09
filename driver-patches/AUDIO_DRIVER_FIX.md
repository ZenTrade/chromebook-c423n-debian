# ASUS C423N / C432N Chromebook (Apollo Lake) — Debian 13 全链路音频修复记录

## 硬件与系统基线

| 项目 | 实测信息 |
|---|---|
| 机型 / DMI | `Google Rabbid`（`Coral` 主板，常见型号 ASUS C423N / 仓库名 C432N） |
| CPU / 平台 | Intel Celeron N3350（Apollo Lake / BXT） |
| 音频 DSP | Intel SST `[8086:5a98]`，驱动 `snd-sof-pci-intel-apl` |
| 声卡名称 | `sof-bxtda7219max`（platform：`bxt_da7219_mx98357a`） |
| 扬声器通路 | `PCM hw:0,0` (`Speakers`) → MAX98357A（挂载在 **SSP5**） |
| 耳机通路 | `PCM hw:0,1` (`Headset`，放音+麦) → Dialog DA7219（挂载在 **SSP1**，I2C `0x1a`） |
| 数字麦克风 | `PCM hw:0,99` (`DMIC`, 2ch) |
| 系统与内核 | Debian 13 (trixie)，锁定内核 `6.12.90+deb13-amd64` |

> **一句话总结**：这台机器在 Debian 13 上没有声音，不是单一问题，而是前后两道硬墙叠在一起——
> 1. **第一道墙（外放与麦）**：内核 `sof_da7219` 驱动把 Apollo Lake (`bxt`) 的板级条目弄丢了，声卡根本认不出来；
> 2. **第二道墙（3.5mm 耳机）**：声卡认出来之后，外放能响但耳机死活不出声——硬件本身是双独立 PCM，PulseAudio 默认只用喇叭那一路；更要命的是 DA7219 板级没有独立 MCLK，芯片拿 BCLK（3.072 MHz）锁相，驱动却按拓扑声明的 19.2 MHz 算分频，差了 6.25 倍，PLL 永远锁不上，音频数据压根进不了 DAC。

---

## 第一阶段：修通内置扬声器与 DMIC（内核模块补丁）

### 1.1 根因

旧的独立机器驱动 `bxt_da7219_max98357a.c` 被上游移除后，BXT 平台的支持没有完整迁进统一驱动 `sof_da7219.c`。SOF 在 ACPI 匹配阶段会按 `soc-acpi-intel-bxt-match.c` 创建一个名为 `bxt_da7219_mx98357a` 的 platform device，但 `snd_soc_sof_da7219` 的 `MODULE_DEVICE_TABLE(platform, board_ids[])` 里只有 GLK / CML / JSL，没有这一条，导致设备悬空、`aplay -l` 直接无声卡。

更坑的是端口编号：ACPI 描述让人误以为 DA7219 在 SSP2，但拆开 ACPI NHLT 表看 `ssp_mask=0x22`（bit 1 + bit 5），实际硬件接线是 **SSP1（DA7219）+ SSP5（MAX98357A）**。按 SSP2 编译会报 `ASoC: failed to load widget SSP1.OUT`。

### 1.2 部署步骤（从 Debian 内核源码编译单模块）

1. **安装编译依赖**：

```bash
apt install -y build-essential bc bison flex libelf-dev libssl-dev \
  dwarves zstd kmod cpio rsync linux-headers-$(uname -r)
```

2. **拉取对应版本内核源码并准备构建树**：

```bash
mkdir -p /root/linux-src && cd /root/linux-src
apt source linux
cd /root/linux-src/usr/src/linux-source-6.12/
cp /boot/config-$(uname -r) .config
# 把 .config 里的 CONFIG_LOCALVERSION="" 改为 CONFIG_LOCALVERSION="+deb13-amd64"
make olddefconfig
make modules_prepare
```

3. **运行补丁脚本并编译**：

```bash
python3 driver-patches/patch_da7219.py
make M=sound/soc/intel/boards/ modules
modinfo sound/soc/intel/boards/snd-soc-sof_da7219.ko | grep -E 'vermagic|alias:.*bxt'
# 确认输出包含：
# vermagic:       6.12.90+deb13-amd64 SMP preempt mod_unload modversions
# alias:          platform:bxt_da7219_mx98357a
```

4. **安装未压缩的 `.ko` 并重启**：

```bash
cp /lib/modules/$(uname -r)/kernel/sound/soc/intel/boards/snd-soc-sof_da7219.ko.* /root/
cp sound/soc/intel/boards/snd-soc-sof_da7219.ko /lib/modules/$(uname -r)/kernel/sound/soc/intel/boards/
depmod -a
update-initramfs -u
reboot
```

> **注意内核升级风险**：Debian 13 后续如果通过 `apt` 升到新版内核（例如实测升到 `6.12.118+deb13-amd64`），新内核自带的 `snd-soc-sof_da7219.ko` 依然没有这个补丁，会再次丢失声卡。如果不想每次小版本升级都重编模块，建议把当前工作内核标为手动保留，或在升级后重跑一遍编译流程。

### 1.3 第一阶段踩过的典型坑

| 坑 | 现象 / 原因 | 应对方式 |
|---|---|---|
| `xz -9` 压缩模块加载失败 | Debian 内核解压器对高压缩率 LZMA2 参数不兼容，报 `decompression failed with status 6` | 直接安装未压缩的 `.ko` 文件，内核直接识别 |
| `vermagic` 缺 `+deb13-amd64` | `include/generated/utsrelease.h` 在 `modules_prepare` 时已生成，后改 `.config` 不联动更新 | 改完 `CONFIG_LOCALVERSION` 后手动核对并覆盖 `utsrelease.h` 再编 |
| 运行时 `rmmod snd_*` 死锁 | PulseAudio 占用 `/dev/snd/*`，卸载 SOF 模块会导致进程卡死在 `D` 状态、`kill -9` 无效且无法正常关机 | **严禁**热拔插卸载 `snd_*` 模块，替换 `.ko` 后直接 `reboot` |
| `speaker-test` 驱动异常时卡死 | 底层驱动出错时打开 PCM 会让进程卡入 `D` 状态 | 驱动未就绪前别跑阻塞式音频测试；卡死只能 SysRq `echo b > /proc/sysrq-trigger` |
| 运行时内存补丁 / ACPI CPIO 覆盖 | KASLR 重启漂移、未导出符号钩不到、CPIO override 触发 `VFS: Unable to mount root fs` panic | 放弃运行时内存打补丁和 CPIO 注入，老老实实源码重编单个 `.ko` |
| GLK 驱动借壳代打失败 | 把 `bxt_da7219_mx98357a` 强行改指 `glk_da7219_def` 会报错 `-22` (`failed to add widget SSP5.OUT`) | GLK 的喇叭在 SSP1，本机在 SSP5，不能混用，必须新增 BXT 条目 |
| `dbus-x11` 缺失 | LightDM 登录报 `dbus-launch` 不存在、桌面进不去 | `apt install dbus-x11` |
| `GRUB saved_entry` 缺子菜单前缀 | 升级内核后想靠 `saved_entry` 回退旧内核，漏了 `gnulinux-advanced-...>` 前缀导致静默回退第 0 项 | 用完整复合 ID 或直接清理不需要的故障内核并 `update-grub` |

---

## 第二阶段：修通 3.5mm 有线耳机（双通路路由 + DA7219 PLL 时钟）

外放正常之后，插上 3.5mm 耳机（含 Apple 四段式线控耳机）往往会出现三种怪现象：
1. 开机不插耳机时，系统默认变成 `auto_null`（哑火）；
2. 插上耳机那一瞬间，喇叭突然放大响一声，然后耳机里依然毫无动静；
3. 就算把音频流手动搬到耳机设备上、`pcm1p` 跑成 `RUNNING`、ALSA 开关和 DAPM 电源树全显示 `On`，耳机里还是彻底静音。

这三件事对应三个叠加在一起的底层问题，缺一不可。

### 2.1 为什么开机没插耳机也会无声：`Line Out Jack` 拖垮了整个 Profile

PulseAudio 默认规则 `analog-output-lineout.conf` 里有一句 `[Jack Line Out] required-any = any`。但这台机器外放走 `Spk Switch`（MAX98357A），`Line Out Jack`（`numid=68`）硬件状态永远是 `off`。

未插耳机时，`Headphone Jack`（`numid=66`）也是 `off`。两个端口同时被判定为 `not available`，PulseAudio 干脆把整张声卡切到 `Active Profile: off`，退回虚拟设备 `auto_null`。

### 2.2 为什么不能直接用 ALSA UCM2，也不能只靠单一 Sink

查 `/proc/asound/pcm` 可以看到，外放和耳机是两条完全独立的物理 PCM：

```text
00-00: Speakers (*) : playback 1             # MAX98357A (hw:0,0)
00-01: Headset (*)  : playback 1 : capture 1 # DA7219    (hw:0,1)
```

PulseAudio 默认生成的 `output:stereo-fallback` 只绑定了 `hw:0,0`。而 Debian 自带的 UCM2 配置虽然文件都在，但 `alsaucm -c sof-bxtda7219max` 永远报 `-2 ENOENT`——`strace` 跟踪下来是因为 `alsa-lib` 把 17 个字符的声卡名 `sof-bxtda7219max` 截断成了 16 个字符 `sof-bxtda7219ma` 去找 `conf.d/`，永远匹配不上。

因此采用**双 Sink + 事件驱动切换**方案：
- 用 `~/.config/pulse/default.pa`（`driver-patches/pulse-default.pa`）保留系统默认配置并卸载 `module-switch-on-port-available`，避免 PulseAudio 抢回端口或自己切 `off`。
- 修改 `/usr/share/pulseaudio/alsa-mixer/paths/analog-output-headphones.conf` 与 `analog-output-lineout.conf` 末尾段落，明确锁定 `Line Out` 和 `Spk` 开关，防止切换瞬间端口抖动把喇叭打开：
  - `analog-output-headphones.conf` 末尾追加：
    ```ini
    [Element Line Out]
    switch = off
    volume = off

    [Element Spk]
    switch = off
    volume = off
    ```
  - `analog-output-lineout.conf` 末尾追加：
    ```ini
    [Element Line Out]
    switch = on
    volume = merge

    [Element Spk]
    switch = on
    volume = merge
    ```
  > 提示：这两个文件属于 `pulseaudio` 发行版包文件，遇到 `apt upgrade` 升级 pulseaudio 后需要重新追加一次。
- 用 `driver-patches/chromebook-audio-switch.sh`（配合用户态服务 `chromebook-audio-switch.service`）通过 `pactl subscribe` 监听事件（零轮询，空闲 CPU 占用为 0）：
  - 动态加载绑在 `hw:0,1`（48 kHz 2ch）的独立 sink `alsa_output.headset_da7219`；
  - 读取只读插孔状态 `amixer -c 0 cget numid=66`；
  - 插上时：静音喇叭 sink → 关 `Spk` / `Line Out` → 打开 `numid=62 (Headphone Switch)` 并把 `Headphone` 硬件增益设为 `55`（`-2 dB`，避免被 `alsactl` 存成 `0 / -57 dB`）→ 把新建或已有的浏览器音频流（`sink-inputs`）实时搬到 `alsa_output.headset_da7219`；
  - 拔出时：先静音耳机并关 `Headphone Switch` → 打开 `Spk` / `Line Out` → 恢复喇叭 sink 并搬回音频流。

### 2.3 真正的最后一道墙：DA7219 PLL 分频算错 6.25 倍（`SRM failed to lock`）

前面所有路由、开关、增益都打通之后，实测出现了非常具有迷惑性的假象：
- `pactl list sink-inputs` 显示 Firefox 的流已经稳稳落在 `alsa_output.headset_da7219`；
- `/proc/asound/card0/pcm1p/sub0/status` 显示 `state: RUNNING`，`hw_params` 为 `S16_LE / 2ch / 48000`；
- `/sys/kernel/debug/asoc/.../dapm/` 下从 `Playback`、`SSP1.OUT`、`DACL/DACR`、`Mixout`、`Headphone PGA`、`HPL/HPR` 到 `Charge Pump` 全部为 `On`；
- 但耳机里依然一点声音都没有。

之前很容易把 `dmesg` 里成对出现的 `da7219: SRM failed to lock` 当成插孔检测时的无害警告，而且误以为 `pcm1p RUNNING` 就等于音频已经送到耳机口。实际上：**`RUNNING` 只代表应用层缓冲区在按时序消费，不代表 I2S 时钟锁住了，更不代表 DAC 吃进了数据。**

用 `regmap`（`/sys/kernel/debug/regmap/i2c-DLGS7219:00/registers`）和原生 I2C 读写交叉读取芯片寄存器（I2C 总线 `0`，地址 `0x1a`），真相一目了然：

| 寄存器 | 名称 | 驱动写入值 | 实际含义 |
|---|---|---|---|
| `0x20` | `PLL_CTRL` | `0x8c` | `MODE=2 (SRM)`，`INDIV=3`（**/8 分频**） |
| `0x22` / `0x23` | `PLL_FRAC_TOP/BOT` | `0x1e` / `0xb8` | 小数分频 `0x1eb8 = 7864` |
| `0x24` | `PLL_INTEGER` | `0x28` (`40`) | 整数分频 `40` |
| `0x25` | `PLL_SRM_STS` | `0x65` / `0x45` | **`bit7 (SRM_LOCK) = 0`**（未锁定），**`bit4 (MCLK) = 0`**（实际参考源是 **BCLK**） |

把驱动算出来的参数代入 `da7219_set_pll()` 的目标输出频率 $98.304\text{ MHz}$ 反推回去：

$$\text{freq\_ref} = \frac{98.304}{40 + 7864/8192} = 2.4\text{ MHz}, \qquad \text{mclk\_rate} = 2.4 \times 8 = 19.2\text{ MHz}$$

也就是说，拓扑 `sof-apl-da7219.tplg` 里向驱动声明了 `mclk = 19.2 MHz`，但这块主板上**根本没有给 DA7219 接独立 MCLK**。芯片实际只能拿 SSP1 的 **BCLK** 当参考时钟：

$$\text{BCLK} = 48\text{ kHz} \times 64 = 3.072\text{ MHz}$$

把基于 $19.2\text{ MHz}$ 算出来的分频器套在 $3.072\text{ MHz}$ 的参考时钟上，频率直接差了 **6.25 倍**（$19.2 / 3.072 = 6.25$），SRM 状态机原地卡死、`SRM_LOCK` 永远为 0，I2S 数据被直接挡在 DAC 门外。

### 2.4 寄存器修正与持久化（`da7219-pll-fix`）

按实际 BCLK $3.072\text{ MHz}$ 重算分频（先 `/2` 得到 $1.536\text{ MHz}$，再乘以 `64` 正好等于 $98.304\text{ MHz}$，无需小数分频）：

| 寄存器 | 驱动原值（错） | 修正值 | 含义 |
|---|---|---|---|
| `0x20` (`PLL_CTRL`) | `0x8c` | **`0x80`** | `SRM` + `INDIV_2_TO_4_5`（`/2`） |
| `0x22` (`PLL_FRAC_TOP`) | `0x1e` | **`0x00`** | 小数部分清零 |
| `0x23` (`PLL_FRAC_BOT`) | `0xb8` | **`0x00`** | 小数部分清零 |
| `0x24` (`PLL_INTEGER`) | `0x28` (`40`) | **`0x40` (`64`)** | `98.304 / 1.536 = 64` |

写入这四个寄存器后，`0x25` 立刻变成 **`0xe7`**（`bit7 SRM_LOCK = 1`），`dmesg` 不再刷 `SRM failed to lock`，3.5mm 耳机即刻出声。

由于内核驱动每次启动耳机放音时都会通过 `platform_clock_control()` 把错误的分频重新写进芯片，因此通过 `driver-patches/da7219-pll-fix.py` + `driver-patches/da7219-pll-fix.service` 做轻量守护：仅当 `/proc/asound/card0/pcm1p/sub0/status` 处于 `RUNNING` 且 `0x25` 的 `bit7` 为 `0` 时重写上述 4 个寄存器（非耳机播放时直接跳过）。

> **重启后再次失效的头号陷阱**：Debian 默认不自动加载 `i2c-dev` 内核模块，开机后 `/dev/i2c-0` 不存在，守护脚本会静默报错跳过。务必部署 `driver-patches/i2c-dev.conf` 到 `/etc/modules-load.d/`，并在 service 中保留 `ExecStartPre=/sbin/modprobe i2c-dev` 双保险。

### 2.5 3.5mm 耳机排障排查表（速查）

如果以后重装或升级后又遇到耳机无声，按这 4 步从上往下查最快：

1. 看 `pactl list short sink-inputs` 与 `pactl list short sinks`：浏览器流是否在 `alsa_output.headset_da7219`（`hw:0,1`）上，且该 sink 音量不是极低值（如 35% / `-27 dB`）、未静音。
2. 看 `amixer -c 0 cget numid=66`（插孔 `on`）、`numid=62`（`Headphone Switch = on,on`）、`numid=61`（`Headphone Volume = 55,55`）、`Spk = off`。
3. 看 `/proc/asound/card0/pcm1p/sub0/status` 是否 `RUNNING`。
4. 跑 `python3 /usr/local/bin/da7219-pll-fix.py --once`：输出应为 `already-locked before=0xe7 after=0xe7` 或 `fixed ... after=0xe7`；若报 `i2c-err`，检查 `/dev/i2c-0` 是否已通过 `modprobe i2c-dev` 挂载。
