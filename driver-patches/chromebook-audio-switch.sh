#!/bin/bash
# C423N 3.5mm / 内置喇叭 自动切换（事件驱动，无自激）
#  喇叭 = PCM hw:0,0 -> MAX98357A   sink <card>.stereo-fallback
#  耳机 = PCM hw:0,1 -> DA7219      sink alsa_output.headset_da7219
# 唯一 owner：Headphone / Spk / Line Out / Headphone Switch + 卡片 sink 端口
# PA 的 analog-output-* 已不再管理 Headphone / Spk / Line Out（防抢权与插上瞬响）
export XDG_RUNTIME_DIR=/run/user/1000
export LC_ALL=C
CARD_SINK=alsa_output.pci-0000_00_0e.0-platform-bxt_da7219_mx98357a.stereo-fallback
HP_SINK=alsa_output.headset_da7219
STATE=/run/user/1000/chromebook-audio-switch.state
HP_VOL=55

log() { logger -t chromebook-audio "$*" 2>/dev/null; echo "$(date '+%F %T') $*" >> /run/user/1000/chromebook-audio.log 2>/dev/null; }

ensure_sink() {
    pactl list short sinks 2>/dev/null | grep -q "$HP_SINK" && return 0
    pactl load-module module-alsa-sink device=hw:0,1 rate=48000 channels=2 \
        sink_name="$HP_SINK" sink_properties=device.description=Headset-DA7219 >/dev/null 2>&1
    log "loaded $HP_SINK"; sleep 0.6
}

jack_state() {
    if [ -n "$FORCE_JACK" ]; then echo "$FORCE_JACK"; return; fi
    amixer -c 0 cget numid=66 2>/dev/null | sed -n 's/^ *: values=//p' | tr -d ' \n'
}

# DAI -> DAC -> Mixout -> Headphone 全链路确保导通
chain_on() {
    amixer -c 0 cset numid=69 on >/dev/null 2>&1
    amixer -c 0 cset numid=57 1  >/dev/null 2>&1
    amixer -c 0 sset 'Playback Digital' 111 >/dev/null 2>&1
    amixer -c 0 cset numid=102 2 >/dev/null 2>&1
    amixer -c 0 cset numid=103 3 >/dev/null 2>&1
    amixer -c 0 cset numid=104 1 >/dev/null 2>&1
    amixer -c 0 cset numid=105 1 >/dev/null 2>&1
    amixer -c 0 cset numid=106 1 >/dev/null 2>&1
    amixer -c 0 cset numid=110 1 >/dev/null 2>&1
    amixer -c 0 cset numid=49 0 >/dev/null 2>&1
    amixer -c 0 sset 'Headphone' "$HP_VOL" >/dev/null 2>&1
}

# 把任何落在非耳机 sink 上的流搬到耳机 sink（只搬迁，不改开关）
route_inputs() {
    local st; st=$(jack_state)
    [ "$st" = "on" ] || return 0
    for i in $(pactl list short sink-inputs 2>/dev/null | awk '{print $1}'); do
        cur=$(pactl list short sink-inputs 2>/dev/null | awk -v id="$i" '$1==id{print $2}')
        if [ "$cur" != "$HP_SINK" ]; then
            pactl move-sink-input "$i" "$HP_SINK" 2>/dev/null && log "reroute input#$i -> $HP_SINK"
        fi
    done
}

apply() {
    ensure_sink
    local st; st=$(jack_state)
    if [ "$st" != "on" ] && [ "$st" != "off" ]; then log "jack 读取失败[$st]"; return 0; fi
    chain_on
    if [ "$st" = "on" ]; then
        pactl set-sink-port "$CARD_SINK" analog-output-headphones 2>/dev/null
        pactl set-sink-mute "$CARD_SINK" 1 2>/dev/null
        amixer -c 0 sset 'Spk' off      >/dev/null 2>&1
        amixer -c 0 sset 'Line Out' off >/dev/null 2>&1
        amixer -c 0 cset numid=62 1     >/dev/null 2>&1
        pactl set-sink-mute "$HP_SINK" 0 2>/dev/null
        pactl set-default-sink "$HP_SINK" 2>/dev/null
        TARGET="$HP_SINK"
    else
        pactl set-sink-mute "$HP_SINK" 1 2>/dev/null
        amixer -c 0 cset numid=62 0     >/dev/null 2>&1
        amixer -c 0 sset 'Spk' on       >/dev/null 2>&1
        amixer -c 0 sset 'Line Out' on  >/dev/null 2>&1
        pactl set-sink-port "$CARD_SINK" analog-output-lineout 2>/dev/null
        pactl set-sink-mute "$CARD_SINK" 0 2>/dev/null
        pactl set-default-sink "$CARD_SINK" 2>/dev/null
        TARGET="$CARD_SINK"
    fi
    for i in $(pactl list short sink-inputs 2>/dev/null | awk '{print $1}'); do
        pactl move-sink-input "$i" "$TARGET" 2>/dev/null
    done
    echo "$st" > "$STATE"
    log "apply jack=$st -> default=$TARGET"
}

case "${1:-once}" in
  once) apply ;;
  watch)
      apply
      pactl subscribe 2>/dev/null | while read -r ev; do
          case "$ev" in
            *"on sink-input #"*)
                sleep 0.4; route_inputs ;;
            *"on card #0"*|*"on sink #"*)
                sleep 0.3
                cur=$(jack_state); prev=$(cat "$STATE" 2>/dev/null)
                [ "$cur" = "$prev" ] && continue
                sleep 0.25
                [ "$(jack_state)" = "$cur" ] && apply
                ;;
          esac
      done
      log "pactl subscribe 退出"; exit 1 ;;
esac
