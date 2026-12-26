#!/usr/bin/env bash
# 公共工具链校验：build.sh 与 test.sh 共用，保证只有一套版本口径。
# 调用方需先 source toolchain.env。

# 检查必需工具（参数为空格分隔的工具名）。缺失时打印原因并返回 1。
cc_require_tools() {
    cc_missing=""
    for cc_tool in $1; do
        if ! command -v "$cc_tool" >/dev/null 2>&1; then
            cc_missing="$cc_missing $cc_tool"
        fi
    done
    if [ -n "$cc_missing" ]; then
        echo "错误：缺少必需工具：$cc_missing"
        echo "说明：本脚本必须在安装了 Xcode $XCODE_VERSION 的 macOS 上运行；非 macOS 或未装 Xcode 一律视为不可构建。"
        return 1
    fi
    return 0
}

# 选择声明的 Xcode 并校验版本。
# 返回 0 成功（设置 CC_DEVELOPER_DIR / CC_ACTUAL_XCODE / CC_ACTUAL_XCODE_BUILD）、3 找不到、4 版本不符。
cc_select_xcode() {
    cc_xcode_app_path="$XCODE_APP"
    if [ -n "${XCODE_APP_OVERRIDE:-}" ]; then
        cc_xcode_app_path="$XCODE_APP_OVERRIDE"
    fi
    if [ ! -d "$cc_xcode_app_path/Contents/Developer" ]; then
        echo "错误：找不到声明的 Xcode：$cc_xcode_app_path"
        echo "声明位置：scripts/toolchain.env（XCODE_APP / XCODE_VERSION=${XCODE_VERSION}）"
        echo "本机已安装的 Xcode："
        ls -d /Applications/Xcode*.app 2>/dev/null || echo "  （未发现）"
        return 3
    fi

    CC_DEVELOPER_DIR="$cc_xcode_app_path/Contents/Developer"
    DEVELOPER_DIR="$CC_DEVELOPER_DIR"
    export DEVELOPER_DIR

    cc_version_output="$(xcodebuild -version 2>&1 || true)"
    CC_ACTUAL_XCODE="$(printf '%s\n' "$cc_version_output" | awk '/^Xcode /{ if (v == "") { v = $2 } } END { print v }')"
    CC_ACTUAL_XCODE_BUILD="$(printf '%s\n' "$cc_version_output" | awk '/^Build version /{ if (v == "") { v = $3 } } END { print v }')"
    CC_ACTUAL_XCODE="${CC_ACTUAL_XCODE:-未知}"
    CC_ACTUAL_XCODE_BUILD="${CC_ACTUAL_XCODE_BUILD:-未知}"

    if [ "$CC_ACTUAL_XCODE" != "$XCODE_VERSION" ] || [ "$CC_ACTUAL_XCODE_BUILD" != "$XCODE_BUILD" ]; then
        echo "错误：Xcode 版本与仓库声明不符，禁止静默降级到其它版本"
        echo "  声明：Xcode $XCODE_VERSION ($XCODE_BUILD)，来源 scripts/toolchain.env"
        echo "  实际：Xcode $CC_ACTUAL_XCODE ($CC_ACTUAL_XCODE_BUILD)，路径 $CC_DEVELOPER_DIR"
        return 4
    fi
    return 0
}
