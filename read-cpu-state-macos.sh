#!/bin/sh
# 用法：sh read-cpu-state-macos.sh [BASE_URL] [--format text|json]
# 兼容转发入口：调用同目录下的共享核心脚本 read-cpu-state.sh。

set -u
script_dir=$(dirname -- "$0") || exit 1
core_script=${script_dir%/}/read-cpu-state.sh
if [ ! -f "$core_script" ]; then
    printf 'ERROR: Shared core script not found: %s\n' "$core_script" >&2
    exit 1
fi
M580_SCRIPT_NAME=read-cpu-state-macos.sh
export M580_SCRIPT_NAME
exec sh "$core_script" "$@"
