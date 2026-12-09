#!/bin/bash
# F5 -> 窗口概览（rofi window modi）
export DISPLAY="${DISPLAY:-:0}"
export XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
exec rofi -show window -theme-str 'window {width: 80%; height: 78%;} listview {columns: 3; lines: 3;} element-icon {size: 72px;}'
