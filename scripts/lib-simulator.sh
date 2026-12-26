#!/usr/bin/env bash
# CamCard B15：按声明运行时选择 iPhone 模拟器。
#
# 设计：纯函数只读 stdin 的 `xcrun simctl list devices available --json`，不调用 xcodebuild、
# 不启动模拟器，因此可以用固定 JSON 夹具在无 macOS 的环境里测试；测试结论不得表述为真实
# Xcode 构建或模拟器启动。
#
# 退出码：0 选中一台；7 无匹配（缺运行时 / 该运行时下无可用 iPhone）。
#
# 依赖：仅 awk（POSIX），不依赖 jq / python3。

# 把版本号转成 simctl 的运行时键后缀：18.5 → iOS-18-5
cc_simulator_runtime_token() {
    printf 'iOS-%s\n' "$(printf '%s' "$1" | tr '.' '-')"
}

# 列出 JSON 中的运行时键（去掉 iOS- 前缀后的形式，如 18-5）。
cc_list_simulator_runtimes() {
    awk '
        BEGIN { RS = "\"com.apple.CoreSimulator.SimRuntime." }
        NR == 1 { next }
        {
            key = $0
            sub(/".*/, "", key)
            if (key != "") print key
        }
    '
}

# 选择模拟器：输出一行 `名称<TAB>UDID<TAB>状态`。
# 规则：运行时键必须精确等于 iOS-<SIM_RUNTIME 点转横线>；设备名以 iPhone 前缀开头；
#       跳过 isPlaceholder 与 isAvailable:false；优先 Booted，否则取首个可用设备。
cc_select_simulator() {
    cc_runtime="$1"
    cc_prefix="$2"
    cc_want="$(cc_simulator_runtime_token "$cc_runtime")"
    awk -v want="$cc_want" -v prefix="$cc_prefix" '
        function field(obj, key,   needle, p, s, q) {
            needle = "\"" key "\""
            p = index(obj, needle)
            if (p == 0) return ""
            s = substr(obj, p + length(needle))
            if (!match(s, /^[ \t]*:[ \t]*"/)) return ""
            s = substr(s, RLENGTH + 1)
            q = index(s, "\"")
            if (q == 0) return ""
            return substr(s, 1, q - 1)
        }
        BEGIN { RS = "\"com.apple.CoreSimulator.SimRuntime."; best = ""; booted = ""; count = 0 }
        NR == 1 { next }
        {
            key = $0
            sub(/".*/, "", key)
            if (key != want) next
            rest = $0
            while ((lbrace = index(rest, "{")) > 0) {
                rest = substr(rest, lbrace + 1)
                rbrace = index(rest, "}")
                if (rbrace == 0) break
                obj = substr(rest, 1, rbrace - 1)
                rest = substr(rest, rbrace + 1)
                if (obj !~ /"isAvailable"[ \t]*:[ \t]*true/) continue
                if (obj ~ /"isPlaceholder"[ \t]*:[ \t]*true/) continue
                name = field(obj, "name")
                if (name !~ ("^" prefix)) continue
                udid = field(obj, "udid")
                if (udid == "") continue
                state = field(obj, "state")
                line = name "\t" udid "\t" state
                count++
                if (best == "") best = line
                if (booted == "" && state == "Booted") booted = line
            }
        }
        END {
            if (count == 0) exit 7
            print (booted != "" ? booted : best)
        }
    '
}
