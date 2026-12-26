#!/usr/bin/env bash
# CamCard v3 B03 权限用途键导出与断言：对构建产物的 Info.plist 导出用途键并校验。
#
# 用法：bash scripts/dump-permissions.sh <path/to/CamCard.app> [Debug|Release]
# 退出码：0 通过 / 64 参数错误 / 65 产物缺 Info.plist / 66 缺相机用途键
#        67 相机用途键内容与声明不一致 / 68 出现未声明允许的用途键 / 69 缺少声明中的用途键
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./toolchain.env
. "$SCRIPT_DIR/toolchain.env"

APP_PATH="${1:-}"
CONFIG_NAME="${2:-未注明配置}"

if [ -z "$APP_PATH" ]; then
    echo "用法：bash scripts/dump-permissions.sh <path/to/CamCard.app> [Debug|Release]" >&2
    exit 64
fi

PLIST_PATH="$APP_PATH/Info.plist"
if [ ! -f "$PLIST_PATH" ]; then
    echo "错误：产物中没有 Info.plist：$PLIST_PATH"
    exit 65
fi

echo "=== 权限用途键导出（${CONFIG_NAME}）==="
echo "产物：$APP_PATH"

CAMERA_VALUE="$(plutil -extract NSCameraUsageDescription raw -o - "$PLIST_PATH" 2>/dev/null || true)"
if [ -z "$CAMERA_VALUE" ]; then
    echo "错误：产物缺少 NSCameraUsageDescription"
    echo "声明位置：CamCard/Info.plist；期望文案见 scripts/toolchain.env 的 CAMERA_USAGE_TEXT"
    exit 66
fi
if [ "$CAMERA_VALUE" != "$CAMERA_USAGE_TEXT" ]; then
    echo "错误：相机用途说明与仓库声明不一致"
    echo "  产物值：$CAMERA_VALUE"
    echo "  声明值：$CAMERA_USAGE_TEXT"
    exit 67
fi
echo "NSCameraUsageDescription = $CAMERA_VALUE"

FOUND_KEYS="$(plutil -p "$PLIST_PATH" | awk -F' => ' '/UsageDescription/ { k = $1; gsub(/[ \t"]/, "", k); print k }' || true)"

for key in $FOUND_KEYS; do
    allowed=0
    for declared in $ALLOWED_USAGE_KEYS; do
        if [ "$key" = "$declared" ]; then
            allowed=1
        fi
    done
    if [ "$allowed" -eq 0 ]; then
        echo "错误：产物出现未在声明中允许的用途键：$key"
        echo "声明：scripts/toolchain.env 的 ALLOWED_USAGE_KEYS=$ALLOWED_USAGE_KEYS"
        echo "如需新增权限，先改 OpenSpec 规格并写明用途，再更新声明文件。"
        exit 68
    fi
done

for declared in $ALLOWED_USAGE_KEYS; do
    if ! printf '%s\n' "$FOUND_KEYS" | grep -qx -- "$declared"; then
        echo "错误：产物缺少声明的用途键：$declared"
        exit 69
    fi
done

echo "产物内全部用途说明键：$(printf '%s\n' "$FOUND_KEYS" | tr '\n' ' ')"
echo "校验通过：用途键与声明一致（${CONFIG_NAME}）"
