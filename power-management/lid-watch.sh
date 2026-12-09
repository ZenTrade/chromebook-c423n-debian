#!/bin/bash
# One-shot cold-boot closed-lid guard (zero polling, 0% background CPU).
# On Apollo Lake Chromebooks with MrChromebox UEFI, plugging in USB-C power
# while shut down can cause the EC to auto-boot the machine. If booted with
# the lid closed and no external display attached, power off cleanly instead
# of dropping into S3 suspend.

LID_DEVICE="/proc/acpi/button/lid/LID0/state"

if [ ! -f "$LID_DEVICE" ]; then
    exit 0
fi

read -r uptime_raw _ < /proc/uptime
uptime_sec="${uptime_raw%%.*}"
read -r _ lid_state < "$LID_DEVICE" 2>/dev/null

if [ "${uptime_sec:-999}" -lt 120 ] && [ "$lid_state" = "closed" ]; then
    sleep 3
    read -r _ lid_state < "$LID_DEVICE" 2>/dev/null
    ext_connected=0
    for status_file in /sys/class/drm/card*-DP-*/status /sys/class/drm/card*-HDMI-*/status; do
        [ -f "$status_file" ] || continue
        read -r drm_st < "$status_file" 2>/dev/null
        [ "$drm_st" = "connected" ] && ext_connected=1 && break
    done
    if [ "$lid_state" = "closed" ] && [ "$ext_connected" -eq 0 ]; then
        logger -t "lid-watch" "Cold-booted with lid closed (AC auto-power-on) and no external display; powering off."
        systemctl poweroff -i
    fi
fi

exit 0
