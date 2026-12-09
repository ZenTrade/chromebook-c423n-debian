#!/bin/bash
# Chromebook C423N OSD：音量/亮度键
# 2026-12-08 修复：原实现用 ~/.local/state/chromebook-osd-vol 保存"显示态"，
# 该文件陈旧时会让"音量+"把音量压到 3%（实测 60% -> 3%）。改为直接基于实际音量线性步进。
VOLUME_ID=1001
BRIGHTNESS_ID=1002

if [ -z "$PULSE_RUNTIME_PATH" ] && [ -d "/run/user/$(id -u)/pulse" ]; then
    export PULSE_RUNTIME_PATH="/run/user/$(id -u)/pulse"
fi
if [ -z "$DBUS_SESSION_BUS_ADDRESS" ] && [ -S "/run/user/$(id -u)/bus" ]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"
fi

if command -v dunstify &>/dev/null; then NOTIFY="dunstify"; else NOTIFY="notify-send"; fi

show_osd() {
    local value="$1" label="$2" id="$3"
    if [ "$NOTIFY" = "dunstify" ]; then
        dunstify -r "$id" -h int:value:"$value" -u normal "$label" "" 2>/dev/null
    else
        notify-send -h string:x-canonical-private-synchronous:osd -h int:value:"$value" "$label" "" 2>/dev/null
    fi
}

current_volume() {
    pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null | grep -oP '\d+%' | head -1 | tr -d '%'
}

case "$1" in
    volume-up|volume-down)
        cur=$(current_volume); [ -z "$cur" ] && cur=50
        if [ "$1" = "volume-up" ]; then new=$((cur + 5)); else new=$((cur - 5)); fi
        [ "$new" -gt 100 ] && new=100
        [ "$new" -lt 0 ] && new=0
        pactl set-sink-volume @DEFAULT_SINK@ "${new}%" 2>/dev/null
        muted=$(LANG=C pactl get-sink-mute @DEFAULT_SINK@ 2>/dev/null | grep -oP 'yes|no')
        [ "$muted" = "yes" ] && pactl set-sink-mute @DEFAULT_SINK@ 0 2>/dev/null
        show_osd "$new" "音量 ${new}%" "$VOLUME_ID" ;;
    volume-mute)
        pactl set-sink-mute @DEFAULT_SINK@ toggle 2>/dev/null
        sleep 0.1
        muted=$(LANG=C pactl get-sink-mute @DEFAULT_SINK@ 2>/dev/null | grep -oP 'yes|no')
        if [ "$muted" = "yes" ]; then
            show_osd "0" "音量 静音" "$VOLUME_ID"
        else
            vol=$(current_volume); show_osd "${vol:-50}" "音量 ${vol:-50}%" "$VOLUME_ID"
        fi ;;
    volume-restore)
        cur=$(current_volume); show_osd "${cur:-50}" "音量 ${cur:-50}%" "$VOLUME_ID" ;;
    brightness-up)
        brightnessctl set 10%+ 2>/dev/null
        bright=$(brightnessctl info 2>/dev/null | grep -oP '\(\d+%\)' | tr -d '()%')
        show_osd "${bright:-50}" "亮度 ${bright:-50}%" "$BRIGHTNESS_ID" ;;
    brightness-down)
        brightnessctl set 10%- 2>/dev/null
        bright=$(brightnessctl info 2>/dev/null | grep -oP '\(\d+%\)' | tr -d '()%')
        show_osd "${bright:-50}" "亮度 ${bright:-50}%" "$BRIGHTNESS_ID" ;;
esac
