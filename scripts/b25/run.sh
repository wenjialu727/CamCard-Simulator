#!/usr/bin/env bash
# CamCard B25 模拟器验收：一次编译，同一模拟器串行执行五组独立 XCUITest。
#
# 用法：
#   bash scripts/b25/run.sh                         # 五组 14 例全部
#   bash scripts/b25/run.sh --group d               # 只跑写失败组（a/b/c/d/e）
#   bash scripts/b25/run.sh --test CamCardB25ScanCorrectionUITests/testScanSaveAddsExactlyOneCardWithBothImagesTraceAndRelaunchStable
#   bash scripts/b25/run.sh --journey               # 系统选图，接受检测结果
#   bash scripts/b25/run.sh --whole                 # 相同输入，整图继续
#   bash scripts/b25/run.sh --complete              # 全新设备，同一次编译跑 17 项和 A–E 共 31 项
#   bash scripts/b25/run.sh --regression            # 同版原 17 项回归（复用同一次编译）
#   bash scripts/b25/run.sh --release-check         # Release 隔离检查（不含取证与注入）
#   bash scripts/b25/run.sh --udid <UDID>           # 指定已存在的模拟器
#
# 产物：build/b25/<时间戳>-<模式>/（每次新目录，不覆盖历史轮次）
# 退出码：2 参数/工具缺失 / 3 Xcode 不可用 / 4 版本不符 / 7 模拟器失败 /
#         20 xcodebuild 失败 / 21 缺 xcresult / 22 结果不可读 /
#         23 用例集合或证据校验失败（check_results.py 的非零）/ 24 Release 隔离失败
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../toolchain.env
. "$SCRIPT_DIR/../toolchain.env"
# shellcheck source=../lib-toolchain.sh
. "$SCRIPT_DIR/../lib-toolchain.sh"
# shellcheck source=../lib-simulator.sh
. "$SCRIPT_DIR/../lib-simulator.sh"

PYTHON_BIN="${PYTHON:-python3}"
MODE="all"
JOURNEY_CASE="testSystemPhotoThroughVisionToExportAndRemoval"
GROUP=""
SINGLE_TEST=""
UDID=""

while [ $# -gt 0 ]; do
    case "$1" in
        --supplement)
            MODE="supplement"
            shift
            ;;
        --camera-lab)
            MODE="camera-lab"
            shift
            ;;
        --group)
            [ $# -ge 2 ] || { echo "错误：--group 需要 a/b/c/d/e/cde/de/all" >&2; exit 2; }
            GROUP="$2"
            MODE="group"
            shift 2
            ;;
        --test)
            [ $# -ge 2 ] || { echo "错误：--test 需要 Class/testName" >&2; exit 2; }
            SINGLE_TEST="$2"
            MODE="test"
            shift 2
            ;;
        --proof)
            MODE="proof"
            shift
            ;;
        --whole)
            MODE="journey"
            JOURNEY_CASE="testWholePhotoThroughVisionToExportAndRemoval"
            shift
            ;;
        --journey)
            MODE="journey"
            shift
            ;;
        --complete)
            MODE="complete"
            shift
            ;;
        --regression)
            MODE="regression"
            shift
            ;;
        --release-check)
            MODE="release"
            shift
            ;;
        --udid)
            [ $# -ge 2 ] || { echo "错误：--udid 需要参数" >&2; exit 2; }
            UDID="$2"
            shift 2
            ;;
        --help|-h)
            sed -n '2,20p' "$0"
            exit 0
            ;;
        *)
            echo "错误：未知参数 $1" >&2
            exit 2
            ;;
    esac
done

if ! cc_require_tools "xcrun xcodebuild python3 git awk sed grep tee cp find strings comm sort"; then
    exit 2
fi
cc_select_xcode || exit $?

ROUND_STAMP="$(date +%Y%m%d-%H%M%S)"
ROUND_DIR="$REPO_ROOT/build/b25/$ROUND_STAMP-$MODE"
SUFFIX=1
while [ -e "$ROUND_DIR" ]; do
    ROUND_DIR="$REPO_ROOT/build/b25/$ROUND_STAMP-$MODE-$SUFFIX"
    SUFFIX=$((SUFFIX + 1))
done
mkdir -p "$ROUND_DIR"

# A downloaded project may sit inside an unrelated checkout. Only trust its own Git metadata.
if [[ -d "$REPO_ROOT/.git" || -f "$REPO_ROOT/.git" ]]; then
    GIT_SHA="$(git -C "$REPO_ROOT" rev-parse --verify HEAD 2>/dev/null || echo 未知)"
    GIT_DIRTY="$(git -C "$REPO_ROOT" status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
else
    GIT_SHA="无本地 Git 历史，提交版本见交付包 DELIVERY.json"
    GIT_DIRTY="不适用"
fi
{
    echo "模式=$MODE"
    echo "分组=${GROUP:-全部}"
    echo "单例=${SINGLE_TEST:-无}"
    echo "提交=$GIT_SHA"
    echo "未提交改动行数=$GIT_DIRTY"
    echo "目录=$ROUND_DIR"
} | tee "$ROUND_DIR/round.txt"

# Release 隔离检查独立于模拟器，不消费 UI 测试产物。
if [ "$MODE" = "release" ]; then
    RELEASE_DIR="$ROUND_DIR/release"
    mkdir -p "$RELEASE_DIR"
    set +e
    xcodebuild build \
        -project "$REPO_ROOT/$PROJECT_PATH" \
        -scheme "$SCHEME_NAME" \
        -configuration Release \
        -destination "generic/platform=iOS Simulator" \
        -derivedDataPath "$RELEASE_DIR/DerivedData" \
        > "$RELEASE_DIR/release-build.log" 2>&1
    BUILD_STATUS=$?
    set -e
    if [ "$BUILD_STATUS" -ne 0 ]; then
        echo "错误：Release 构建失败，见 $RELEASE_DIR/release-build.log" >&2
        exit 20
    fi
    RELEASE_BIN="$RELEASE_DIR/DerivedData/Build/Products/Release-iphonesimulator/CamCard.app/CamCard"
    if [ ! -f "$RELEASE_BIN" ]; then
        echo "错误：找不到 Release 可执行文件：$RELEASE_BIN" >&2
        exit 21
    fi
    strings "$RELEASE_BIN" > "$RELEASE_DIR/strings.txt"
    nm "$RELEASE_BIN" >> "$RELEASE_DIR/strings.txt"
    if grep -E 'CamCardUITest|UITestCameraSource|lab.simulation|lab.deniedLibrary|HoldFirstFrame|lab.inFlight|lab.returned|UITestB25|B25 注入|UITest(VCardExportEvidence|B22CardFixture|OCRFixture)' "$RELEASE_DIR/strings.txt" > "$RELEASE_DIR/release-hits.txt"; then
        echo "错误：Release 二进制含 UI 测试入口或注入符号，见 $RELEASE_DIR/release-hits.txt" >&2
        exit 24
    fi
    echo "Release 隔离通过：二进制不含 CamCardUITest / UITestB25 / B25 注入" | tee "$RELEASE_DIR/release-check.txt"
    echo "产物：$RELEASE_DIR"
    exit 0
fi

# PhotosPicker 必须使用新模拟器。只清理由本进程创建的设备。
photos=0
if [ "$MODE" = supplement ] || [ "$MODE" = camera-lab ] || [ "$MODE" = proof ] || [ "$MODE" = journey ] || [ "$MODE" = complete ] || [ "$MODE" = regression ] || [ -n "${CHECK_DEVICE:-}" ] || [[ "$SINGLE_TEST" == CamCardPhotoLibraryUITests/* ]]; then
    [ -z "$UDID" ] || { echo "相册回归拒绝复用已有设备" >&2; exit 2; }
    DEVICE_NAME="CamCard-B25-Photos-$$"
    RUNTIME_ID="com.apple.CoreSimulator.SimRuntime.$(cc_simulator_runtime_token "$SIM_RUNTIME")"
    device_type="${CHECK_DEVICE:-$SIM_ISOLATED_DEVICE_TYPE}"
    UDID="$(xcrun simctl create "$DEVICE_NAME" "$device_type" "$RUNTIME_ID")"
    [ -n "$UDID" ] || exit 7
    trap 'xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true; xcrun simctl delete "$UDID" || true' EXIT
    photos=1
fi
# 选择模拟器
if [ -n "$UDID" ]; then
    DEVICE_LINE="$(xcrun simctl list devices | grep -F "$UDID" | head -n 1 || true)"
    if [ -z "$DEVICE_LINE" ]; then
        echo "错误：找不到 UDID $UDID" >&2
        exit 7
    fi
    DEVICE_NAME="$(printf '%s\n' "$DEVICE_LINE" | sed 's/ *(.*//; s/^ *//')"
else
    SIM_JSON="$(xcrun simctl list devices available --json)"
    SELECTED="$(printf '%s\n' "$SIM_JSON" | cc_select_simulator "$SIM_RUNTIME" "$SIM_DEVICE_NAME_PREFIX")" || {
        echo "错误：没有 iOS $SIM_RUNTIME 的可用 iPhone 模拟器" >&2
        exit 7
    }
    DEVICE_NAME="$(printf '%s\n' "$SELECTED" | awk -F '\t' '{print $1}')"
    UDID="$(printf '%s\n' "$SELECTED" | awk -F '\t' '{print $2}')"
fi

xcrun simctl boot "$UDID" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
if [ "$photos" = 1 ]; then
    if [ -n "${CI:-}" ]; then
        # 仅配置本轮创建的临时相册模拟器，避免键盘教程阻断输入。
        open -a "$DEVELOPER_DIR/Applications/Simulator.app" --args -CurrentDeviceUDID "$UDID" || true
        for key in KeyboardAutocorrection KeyboardPrediction KeyboardShowPredictionBar KeyboardContinuousPathEnabled; do
          xcrun simctl spawn "$UDID" defaults write NSGlobalDomain "$key" -bool false || echo "$key unavailable"
        done
        # Avoid first-use keyboard tutorial playback on headless M2 machines.
        xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.ContinuousPath KeyboardContinuousPathEnabled -bool false
        xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
        xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowGestureKeyboardIntroduction -bool true
        xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowInternationalInfo -bool true
    fi
    if [ -n "${CHECK_STYLE:-}" ]; then
        xcrun simctl ui "$UDID" appearance "$CHECK_STYLE"
    fi
    echo "型号=$device_type 外观=${CHECK_STYLE:-default}" | tee -a "$ROUND_DIR/round.txt"
    xcrun simctl addmedia "$UDID" "$REPO_ROOT/CamCardUITests/Fixtures/B22ContactCard.png"
fi

{
    echo "Xcode=$CC_ACTUAL_XCODE ($CC_ACTUAL_XCODE_BUILD)"
    echo "Swift=$(swift --version 2>/dev/null | head -n 1)"
    echo "设备=$DEVICE_NAME ($UDID)"
    echo "运行时=$SIM_RUNTIME"
} | tee -a "$ROUND_DIR/round.txt"

BUILD_DIR="$ROUND_DIR/build"
mkdir -p "$BUILD_DIR"
set +e
extra_flags=()
if [ "$MODE" = supplement ] || [ "$MODE" = camera-lab ]; then
    extra_flags=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG CAMCARD_CAMERA_TEST')
fi
xcodebuild build-for-testing \
    ${extra_flags[@]+"${extra_flags[@]}"} \
    -project "$REPO_ROOT/$PROJECT_PATH" \
    -scheme "$SCHEME_NAME" \
    -destination "platform=iOS Simulator,id=$UDID" \
    -derivedDataPath "$BUILD_DIR/DerivedData" \
    > "$BUILD_DIR/build.log" 2>&1
BUILD_STATUS=$?
set -e
if [ "$BUILD_STATUS" -ne 0 ]; then
    echo "错误：build-for-testing 失败，见 $BUILD_DIR/build.log" >&2
    exit 20
fi
XCTESTRUN="$(find "$BUILD_DIR/DerivedData/Build/Products" -name '*.xctestrun' -type f | head -n 1)"
if [ -z "$XCTESTRUN" ]; then
    echo "错误：找不到 .xctestrun 产物" >&2
    exit 21
fi
echo "xctestrun=$XCTESTRUN" | tee -a "$ROUND_DIR/round.txt"

B25_ALL_CLASSES="CamCardB25ScanCorrectionUITests,CamCardB25EditSearchUITests,CamCardB25TagDeleteUITests,CamCardB25EnvelopeFailureUITests,CamCardB25SessionImageFailureUITests,CamCardB25LateImportRaceUITests,CamCardB25PhotoReadFailureUITests"
REGRESSION_CLASSES="CamCardRequiredUITests,CamCardScanUITests,CamCardScannerEntryUITests,CamCardPhotoLibraryUITests,CamCardRectificationUITests,CamCardFieldFlowUITests,CamCardExportEvidenceUITests"

classes_for_group() {
    case "$1" in
        a) echo "CamCardB25ScanCorrectionUITests" ;;
        b) echo "CamCardB25EditSearchUITests" ;;
        c) echo "CamCardB25TagDeleteUITests" ;;
        d) echo "CamCardB25EnvelopeFailureUITests,CamCardB25SessionImageFailureUITests" ;;
        e) echo "CamCardB25LateImportRaceUITests,CamCardB25PhotoReadFailureUITests" ;;
        *) echo "" ;;
    esac
}

expected_for_group() {
    case "$1" in
        a) echo 3 ;;
        b) echo 4 ;;
        c) echo 3 ;;
        d) echo 2 ;;
        e) echo 2 ;;
        *) echo 0 ;;
    esac
}

snapshots_for_group() {
    case "$1" in
        a) echo 3 ;;
        b) echo 2 ;;
        c) echo 3 ;;
        d) echo 3 ;;
        e) echo 1 ;;
        *) echo 0 ;;
    esac
}

list_evidence_dirs() {
    if [ -d "$1" ]; then
        find "$1" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | sed 's#.*/##' | sort
    fi
}

run_case() {
    local label="$1"
    local classes="$2"
    local expected_count="$3"
    local min_snapshots="$4"
    local select_case="$5"
    local expected_mode="$6"

    local group_dir="$ROUND_DIR/$label"
    mkdir -p "$group_dir"
    local only_args
    only_args=" -only-testing:CamCardUITests/$(printf '%s' "$classes" | sed 's/,/ -only-testing:CamCardUITests\//g')"
    if [ -n "$select_case" ]; then
        only_args=" -only-testing:CamCardUITests/$select_case"
    fi

    local data_container
    data_container="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>/dev/null || true)"
    local evidence_live=""
    if [ -n "$data_container" ]; then
        evidence_live="$data_container/Library/Application Support/CamCardUITestsEvidence"
    fi
    list_evidence_dirs "$evidence_live" > "$group_dir/evidence-before.txt"

    local result_bundle="$group_dir/result.xcresult"
    {
        echo "命令=xcodebuild test-without-building -xctestrun $XCTESTRUN -destination platform=iOS\ Simulator,id=$UDID$only_args -resultBundlePath $result_bundle"
    } > "$group_dir/command.txt"
    # shellcheck disable=SC2086
    set +e
    echo "Running $label ($expected_count)"
    xcodebuild test-without-building \
        -parallel-testing-enabled NO -xctestrun "$XCTESTRUN" \
        -destination "platform=iOS Simulator,id=$UDID" \
        $only_args \
        -resultBundlePath "$result_bundle" \
        2>&1 | tee "$group_dir/test.log" | awk '/Test Case .* (started|passed|failed)|error: / {print;fflush()}'
    local status=$?
    set -e

    if [ ! -d "$result_bundle" ]; then
        echo "错误：$label 缺少 xcresult：${result_bundle}（xcodebuild 退出码 ${status}）" >&2
        FAILED=1
        FAILED_REASON="$label 缺 xcresult"
        return 21
    fi

    xcrun xcresulttool export attachments --path "$result_bundle" --output-path "$group_dir/attachments" \
        > "$group_dir/attachments.log" 2>&1 || true
    find "$group_dir/attachments" -type f -iname "*.png" > "$group_dir/attachments.txt" 2>/dev/null || true
    local attachment_count
    attachment_count="$(wc -l < "$group_dir/attachments.txt" | tr -d ' ')"

    xcrun xcresulttool get test-results tests --path "$result_bundle" --format json \
        > "$group_dir/tests.json" 2> "$group_dir/tests.err" || true
    xcrun xcresulttool get test-results summary --path "$result_bundle" --format json \
        > "$group_dir/summary.json" 2> "$group_dir/summary.err" || true

    mkdir -p "$group_dir/evidence"
    data_container="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>/dev/null || true)"
    if [ -n "$data_container" ]; then
        evidence_live="$data_container/Library/Application Support/CamCardUITestsEvidence"
        list_evidence_dirs "$evidence_live" > "$group_dir/evidence-after.txt"
        comm -13 "$group_dir/evidence-before.txt" "$group_dir/evidence-after.txt" > "$group_dir/evidence-new.txt" || true
        while IFS= read -r store; do
            [ -n "$store" ] || continue
            cp -R "$evidence_live/$store" "$group_dir/evidence/" 2>/dev/null || true
        done < "$group_dir/evidence-new.txt"
    fi

    local verdict=0
    if [ ! -s "$group_dir/tests.json" ]; then
        echo "错误：$label 结果不可读，见 $group_dir/tests.err" >&2
        verdict=22
    else
        local parser_args=(
            --tests "$group_dir/tests.json"
            --summary "$group_dir/summary.json"
            --expected "$expected_mode"
            --classes "$classes"
            --output "$group_dir/verdict.json"
        )
        if [ "$expected_mode" = b25 ] || [ "$expected_mode" = journey ] || [ "$expected_mode" = proof ]; then
            parser_args+=(
            --evidence "$group_dir/evidence"
            --min-evidence-dirs "$expected_count"
            --min-snapshots "$min_snapshots"
            )
        fi
        if [ -n "$select_case" ]; then
            parser_args+=(--select "$select_case")
        fi
        set +e
        "$PYTHON_BIN" "$SCRIPT_DIR/check_results.py" "${parser_args[@]}" > "$group_dir/verdict.txt" 2>&1
        verdict=$?
        set -e
        cat "$group_dir/verdict.txt"
    fi

    {
        echo "分组=$label"
        echo "类别=$classes"
        echo "xcodebuild退出码=$status"
        echo "截图附件=$attachment_count"
        echo "校验退出码=$verdict"
    } | tee "$group_dir/round.txt"

    if [ "$status" -ne 0 ]; then
        echo "错误：$label 的 xcodebuild 失败（退出码 ${status}），见 $group_dir/test.log" >&2
        return 20
    fi
    if [ "$attachment_count" -le 0 ]; then
        echo "错误：$label 没有导出任何截图附件" >&2
        return 23
    fi
    if [ "$verdict" -ne 0 ]; then
        echo "错误：$label 的用例集合、结果或证据未通过校验" >&2
        return 23
    fi
    return 0
}

failed=0
case "$MODE" in
    all)
        for group in a b c d e; do
            run_case "group-$group" "$(classes_for_group "$group")" "$(expected_for_group "$group")" \
                "$(snapshots_for_group "$group")" "" "b25" || failed=$?
        done
        ;;
    group)
        if [ "$GROUP" = "all" ] || [ "$GROUP" = "cde" ] || [ "$GROUP" = "de" ]; then
            subset="a b c d e"
            if [ "$GROUP" = "cde" ]; then subset="c d e"; fi
            if [ "$GROUP" = "de" ]; then subset="d e"; fi
            for group in $subset; do
                run_case "group-$group" "$(classes_for_group "$group")" "$(expected_for_group "$group")" \
                    "$(snapshots_for_group "$group")" "" "b25" || failed=$?
            done
        else
            classes="$(classes_for_group "$GROUP")"
            if [ -z "$classes" ]; then
                echo "错误：未知分组 ${GROUP}（只支持 a/b/c/d/e/cde/de/all）" >&2
                exit 2
            fi
            run_case "group-$GROUP" "$classes" "$(expected_for_group "$GROUP")" \
                "$(snapshots_for_group "$GROUP")" "" "b25" || failed=$?
        fi
        ;;
    test)
        class_name="${SINGLE_TEST%%/*}"
        case ",$B25_ALL_CLASSES,$REGRESSION_CLASSES," in
            *",$class_name,"*) ;;
            *)
                echo "错误：$class_name 不是固定的 B25 或回归测试类" >&2
                exit 2
                ;;
        esac
        case ",$REGRESSION_CLASSES," in
            *",$class_name,"*) expected_mode="regression" ;;
            *) expected_mode="b25" ;;
        esac
        run_case "single" "$class_name" 1 0 "$SINGLE_TEST" "$expected_mode" || exit $?
        ;;
    supplement)
        # Only a disposable, newly created device is used for this system privacy change.
        [ "$photos" = 1 ] && [ -n "$UDID" ] || exit 7
        xcrun simctl install "$UDID" "$BUILD_DIR/DerivedData/Build/Products/Debug-iphonesimulator/$PRODUCT_NAME.app"
        xcrun simctl privacy "$UDID" revoke photos "$BUNDLE_ID"
        for method in testDeniedFullLibraryStillAllowsExplicitSelection testInterruptionRejectsDelayedFrame testFrameToPersistentCardAndRemoval; do
            if [ -n "${CHECK_METHOD:-}" ] && [ "$CHECK_METHOD" != "$method" ]; then continue; fi
            matched=1
            run_case "$method" CamCardSupplementTests 1 0 "CamCardSupplementTests/$method" supplement || failed=$?
        done
        [ "${matched:-0}" = 1 ] || exit 2
        if [ -z "${CHECK_METHOD:-}" ] || [ "$CHECK_METHOD" = testFrameToPersistentCardAndRemoval ]; then
            container="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data)"
            export_dir="$container/Library/Application Support/CamCardUITests/B22ExportEvidence"
            mkdir -p "$ROUND_DIR/vcf"
            cp "$export_dir/shared.vcf" "$export_dir/manifest.json" "$ROUND_DIR/vcf/"
        fi
        ;;
    camera-lab)
        run_case camera-lab CamCardSimulatedCameraTests 4 0 "" camera-lab || failed=$?
        ;;
    proof)
        xcrun simctl io "$UDID" recordVideo --codec=h264 "$ROUND_DIR/continuity.mp4" > "$ROUND_DIR/video.log" 2>&1 &
        rec=$!
        run_case proof CamCardContinuityUITests 2 3 "" proof || failed=$?
        kill -INT "$rec" 2>/dev/null || true
        wait "$rec" || true
        if [ ! -s "$ROUND_DIR/continuity.mp4" ]; then failed=23; fi
        ;;
    regression|complete|journey)
        if [ "$MODE" = journey ]; then
            # 仅在一次性模拟器上录制，同时在删除前保留测试卡信封以便离线核对。
            xcrun simctl io "$UDID" recordVideo --codec=h264 "$ROUND_DIR/journey.mp4" > "$ROUND_DIR/video.log" 2>&1 &
            rec=$!
            (
                while true; do
                    app_data="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>/dev/null || true)"
                    if [ -n "$app_data" ]; then
                        for card in "$app_data/Library/Application Support/CamCardUITests"/b20-*/Cards/*.json; do
                            if [ -f "$card" ]; then
                                cp "$card" "$ROUND_DIR/envelope.tmp" && mv "$ROUND_DIR/envelope.tmp" "$ROUND_DIR/envelope.json" || true
                            fi
                        done
                    fi
                    sleep 2
                done
            ) &
            monitor=$!
            run_case journey CamCardJourneyUITests 1 2 "CamCardJourneyUITests/$JOURNEY_CASE" journey || failed=$?
            kill "$monitor" 2>/dev/null || true
            wait "$monitor" || true
            kill -INT "$rec" 2>/dev/null || true
            wait "$rec" || true
            for f in journey.mp4 envelope.json; do
                if [ ! -s "$ROUND_DIR/$f" ]; then echo "缺失 $f" >&2; failed=23; fi
            done
        else
            run_case "regression" "$REGRESSION_CLASSES" 17 0 "" "regression" || failed=$?
        fi
        container="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>/dev/null || true)"
        if [ -n "$container" ]; then
            export_dir="$container/Library/Application Support/CamCardUITests/B22ExportEvidence"
            if [ -f "$export_dir/shared.vcf" ] && [ -f "$export_dir/manifest.json" ]; then
                mkdir -p "$ROUND_DIR/vcf"
                cp "$export_dir/shared.vcf" "$export_dir/manifest.json" "$ROUND_DIR/vcf/"
            else
                echo "未采集到生产 VCF 与清理清单" >&2
                failed=23
            fi
        else
            failed=23
        fi
        if [ "$MODE" = complete ]; then
            for group in a b c d e; do
                run_case "group-$group" "$(classes_for_group "$group")" "$(expected_for_group "$group")" \
                    "$(snapshots_for_group "$group")" "" "b25" || failed=$?
            done
        fi
        ;;
esac
[ "$failed" -eq 0 ] || exit "$failed"

{
    echo ""
    echo "B25 运行完成：模式=$MODE"
    echo "产物目录=$ROUND_DIR"
    echo "截图与证据：$ROUND_DIR/<分组>/attachments、$ROUND_DIR/<分组>/evidence"
} | tee "$ROUND_DIR/final.txt"
echo "全部固定用例通过，证据已归档到 $ROUND_DIR"
