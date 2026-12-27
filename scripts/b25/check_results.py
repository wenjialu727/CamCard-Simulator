#!/usr/bin/env python3
"""B25 测试结果硬门禁：固定用例集合 + 证据目录。

读取 `xcrun xcresulttool get test-results tests --format json` 的输出（以及可选的
`get test-results summary` 输出），核对：

- 实际执行的用例集合与固定集合完全一致（缺项、重名、多出都失败）；
- 每个用例只执行一次且结果为 Passed；
- 摘要中的 totalTestCount / skippedTests / result 与固定集合一致；
- 证据目录里每个测试库都写了事件，且关键路径标记确实出现。

退出码：0 通过 / 2 集合不符 / 3 重复执行 / 4 未通过或跳过 / 5 证据缺失 / 6 输入不可读。
"""

import argparse
import json
import os
import sys

B25_EXPECTED = [
    "CamCardB25ScanCorrectionUITests/testBackToPreviousStepKeepsSessionThenAbandonCleansUp",
    "CamCardB25ScanCorrectionUITests/testScanSaveAddsExactlyOneCardWithBothImagesTraceAndRelaunchStable",
    "CamCardB25ScanCorrectionUITests/testScanRecordKeepsIdentityCreatedAtAndTraceAcrossRelaunch",
    "CamCardB25EditSearchUITests/testManualEntryAndEditCancelLeaveRecordsUnchanged",
    "CamCardB25EditSearchUITests/testEditNameAndCompanySyncListDetailAndSearch",
    "CamCardB25EditSearchUITests/testManualCardDetailHasNoImageAndNoOcrTrace",
    "CamCardB25EditSearchUITests/testContactLinkEntriesAreVisibleAndTappable",
    "CamCardB25TagDeleteUITests/testTwoCardsShareTagFilterDeduplicatesAndRemoveKeepsOther",
    "CamCardB25TagDeleteUITests/testDeleteGlobalTagKeepsCardsAndNotes",
    "CamCardB25TagDeleteUITests/testDeleteScannedCardRemovesOnlyItsEnvelope",
    "CamCardB25EnvelopeFailureUITests/testEnvelopeWriteFailureKeepsDraftThenRelaunchShowsNoNewRecord",
    "CamCardB25SessionImageFailureUITests/testSessionImageWriteFailureRetriesOnceThenSavesExactlyOne",
    "CamCardB25LateImportRaceUITests/testLateImportCallbackDoesNotOverwriteNewerImport",
    "CamCardB25PhotoReadFailureUITests/testPickedImageReadFailureShowsMessageAndReselectContinues",
]

REGRESSION_EXPECTED = [
    "CamCardRequiredUITests/testEmptyLibraryShowsScanEntryAndPlusMenu",
    "CamCardRequiredUITests/testManualCancelDoesNotCreateRecord",
    "CamCardRequiredUITests/testBlankManualSaveIsRejected",
    "CamCardRequiredUITests/testMultiValueManualEntrySavesAndShowsEmptyWebsite",
    "CamCardRequiredUITests/testDetailEditAndRelaunchPersist",
    "CamCardRequiredUITests/testTagFilterNotesAndRemoveTag",
    "CamCardRequiredUITests/testFiveSearchKindsAndNoResults",
    "CamCardRequiredUITests/testExportPanelAppearsAndCancels",
    "CamCardRequiredUITests/testDeleteCancelThenConfirmAndRelaunchDoesNotResurrect",
    "CamCardScanUITests/testInjectedCardRunsRealPipelineAndPersists",
    "CamCardScannerEntryUITests/testEnterScannerShowsUnavailableRecoveryAndReturnsWithoutLosingCard",
    "CamCardPhotoLibraryUITests/testSystemPhotosPickerSelectsImportedCardAndEntersProductionRectify",
    "CamCardPhotoLibraryUITests/testSystemPhotosPickerCancelReturnsWithoutRecord",
    "CamCardRectificationUITests/testTiltedCardDetectsQuadDragCancelAndConfirmProducesImage",
    "CamCardRectificationUITests/testBlankPortraitShowsRealNoTextCanRotateRetryAndCancelWithoutRecord",
    "CamCardFieldFlowUITests/testControlledExtractionCorrectionRelaunchKeepsEveryValueAndBothImages",
    "CamCardExportEvidenceUITests/testShareCancellationCapturesActualVCFAndCleansTemporaryFile",
]

# 每例还必须出现的证据标记；`injection-triggered:<point>` 表示注入确实到达目标写点。
EVIDENCE_MARKERS = {
    "CamCardB25ScanCorrectionUITests/testBackToPreviousStepKeepsSessionThenAbandonCleansUp": [
        "verification-previous-step",
        "verification-abandoned",
    ],
    "CamCardB25EnvelopeFailureUITests/testEnvelopeWriteFailureKeepsDraftThenRelaunchShowsNoNewRecord": [
        "injection-triggered:card-envelope",
    ],
    "CamCardB25SessionImageFailureUITests/testSessionImageWriteFailureRetriesOnceThenSavesExactlyOne": [
        "injection-triggered:session-image",
    ],
    "CamCardB25LateImportRaceUITests/testLateImportCallbackDoesNotOverwriteNewerImport": [
        "late-import-held",
        "late-import-released",
    ],
    "CamCardB25PhotoReadFailureUITests/testPickedImageReadFailureShowsMessageAndReselectContinues": [
        "photo-read-failure-injected",
    ],
}


def normalize_case_name(name):
    return str(name).split("(")[0].strip()


def collect_cases(node, suite, output):
    node_type = node.get("nodeType") or node.get("type") or ""
    name = node.get("name") or ""
    if node_type == "Test Case":
        key = "%s/%s" % (suite, normalize_case_name(name))
        record = {
            "result": str(node.get("result") or node.get("testStatus") or ""),
            "duration": str(node.get("duration") or ""),
        }
        output.setdefault(key, []).append(record)
        return
    next_suite = suite
    if node_type == "Test Suite" and name:
        next_suite = name
    for child in node.get("children") or []:
        if isinstance(child, dict):
            collect_cases(child, next_suite, output)


def load_cases(path):
    with open(path, "r", encoding="utf-8") as handle:
        data = json.load(handle)
    roots = data.get("testNodes") or data.get("tests") or []
    output = {}
    for root in roots:
        if isinstance(root, dict):
            collect_cases(root, "", output)
    return output


def load_summary(path):
    if not path:
        return {}
    with open(path, "r", encoding="utf-8") as handle:
        return json.load(handle)


def load_events(evidence_dir):
    entries = []
    store_dirs = []
    if not evidence_dir or not os.path.isdir(evidence_dir):
        return store_dirs, entries
    for name in sorted(os.listdir(evidence_dir)):
        directory = os.path.join(evidence_dir, name)
        events_path = os.path.join(directory, "events.jsonl")
        if not os.path.isfile(events_path):
            continue
        store_dirs.append(name)
        with open(events_path, "r", encoding="utf-8") as handle:
            for line in handle:
                line = line.strip()
                if not line:
                    continue
                try:
                    entries.append((name, json.loads(line)))
                except json.JSONDecodeError:
                    entries.append((name, {"event": "unparsable"}))
    return store_dirs, entries


def count_snapshots(evidence_dir):
    if not evidence_dir or not os.path.isdir(evidence_dir):
        return 0
    total = 0
    for name in os.listdir(evidence_dir):
        directory = os.path.join(evidence_dir, name)
        if not os.path.isdir(directory):
            continue
        for item in os.listdir(directory):
            if item.startswith("snapshot-") and item.endswith(".json"):
                total += 1
    return total


def marker_present(marker, events):
    if ":" in marker:
        name, detail = marker.split(":", 1)
        for _, payload in events:
            if payload.get("event") == name and payload.get("point") == detail:
                return True
        return False
    return any(payload.get("event") == marker for _, payload in events)


def main():
    parser = argparse.ArgumentParser(description="B25 测试结果硬门禁")
    parser.add_argument("--tests", required=True, help="xcresulttool get test-results tests 的 JSON")
    parser.add_argument("--summary", default="", help="xcresulttool get test-results summary 的 JSON")
    parser.add_argument("--expected", choices=["b25", "regression", "journey", "proof", "camera-lab", "supplement"], default="b25")
    parser.add_argument("--classes", default="", help="只校验这些测试类的用例（逗号分隔）")
    parser.add_argument("--select", default="", help="只校验这些完整用例（逗号分隔）")
    parser.add_argument("--evidence", default="", help="本轮证据目录（每个测试库一个子目录）")
    parser.add_argument("--min-evidence-dirs", type=int, default=0)
    parser.add_argument("--min-snapshots", type=int, default=0)
    parser.add_argument("--output", default="", help="结构化摘要输出路径")
    args = parser.parse_args()

    expected = B25_EXPECTED if args.expected == "b25" else REGRESSION_EXPECTED
    if args.expected == "supplement":
        expected = ["CamCardSupplementTests/" + name for name in (
            "testDeniedFullLibraryStillAllowsExplicitSelection", "testInterruptionRejectsDelayedFrame",
            "testFrameToPersistentCardAndRemoval",
        )]
    if args.expected == "camera-lab":
        expected = ["CamCardSimulatedCameraTests/" + name for name in (
            "testAllowRetakeAndRealVision", "testDenyThenSystemPhotoPickerCancel",
            "testInitiallyDeniedRecheckAndCancelPreview", "testAllowCaptureCancel",
        )]
    if args.expected == "proof":
        expected = ["CamCardContinuityUITests/testCancelCorrectionThenFixMissingNameOnSameInput",
                    "CamCardContinuityUITests/testManualTagAndNoteSurviveTerminationTogether"]
    if args.expected == "journey":
        expected = ["CamCardJourneyUITests/testSystemPhotoThroughVisionToExportAndRemoval",
                    "CamCardJourneyUITests/testWholePhotoThroughVisionToExportAndRemoval"]
    if args.classes:
        allowed = set(item.strip() for item in args.classes.split(",") if item.strip())
        expected = [case for case in expected if case.split("/", 1)[0] in allowed]
    if args.select:
        selected = set(item.strip() for item in args.select.split(",") if item.strip())
        unknown = sorted(selected - set(expected))
        if unknown:
            print("错误：--select 含不在固定集合中的用例：%s" % "、".join(unknown), file=sys.stderr)
            return 6
        expected = [case for case in expected if case in selected]
    if not expected:
        print("错误：过滤后没有任何固定用例，拒绝用空集合判定通过", file=sys.stderr)
        return 6
    expected_set = set(expected)

    try:
        cases = load_cases(args.tests)
        summary = load_summary(args.summary)
    except (OSError, ValueError) as error:
        print("错误：无法读取测试结果：%s" % error, file=sys.stderr)
        return 6

    if not cases:
        print("错误：测试结果中没有任何用例（零用例不算通过）", file=sys.stderr)
        return 6

    actual_set = set(cases)
    missing = sorted(expected_set - actual_set)
    unexpected = sorted(actual_set - expected_set)
    duplicates = sorted(key for key, runs in cases.items() if len(runs) > 1)
    not_passed = sorted(
        key for key, runs in cases.items()
        if runs[0]["result"] not in ("Passed", "passed")
    )

    store_dirs, events = load_events(args.evidence)
    launch_dirs = set(name for name, payload in events if payload.get("event") == "launch")
    missing_markers = []
    for case in expected:
        for marker in EVIDENCE_MARKERS.get(case, []):
            if not marker_present(marker, events):
                missing_markers.append("%s -> %s" % (case, marker))
    snapshots = count_snapshots(args.evidence)

    evidence_problems = []
    if args.evidence:
        if len(store_dirs) < args.min_evidence_dirs:
            evidence_problems.append(
                "证据目录只有 %d 个测试库，少于要求的 %d 个" % (len(store_dirs), args.min_evidence_dirs)
            )
        if missing_markers:
            evidence_problems.append("缺少证据标记：" + "；".join(missing_markers))
        if snapshots < args.min_snapshots:
            evidence_problems.append(
                "启动快照只有 %d 份，少于要求的 %d 份" % (snapshots, args.min_snapshots)
            )
        no_launch = sorted(set(store_dirs) - launch_dirs)
        if no_launch:
            evidence_problems.append("以下测试库没有 launch 事件：" + "、".join(no_launch[:5]))

    summary_problems = []
    if summary:
        total = summary.get("totalTestCount")
        skipped = summary.get("skippedTests")
        result = summary.get("result")
        if total is not None and int(total) != len(expected):
            summary_problems.append("摘要总数为 %s，预期 %d" % (total, len(expected)))
        if skipped is not None and int(skipped) != 0:
            summary_problems.append("摘要显示 %s 个跳过用例" % skipped)
        if result is not None and str(result) != "Passed":
            summary_problems.append("摘要结果状态为 %s" % result)

    report = {
        "expected": expected,
        "actual": {key: runs for key, runs in sorted(cases.items())},
        "missing": missing,
        "unexpected": unexpected,
        "duplicates": duplicates,
        "notPassed": not_passed,
        "evidence": {
            "storeDirs": len(store_dirs),
            "snapshots": snapshots,
            "events": len(events),
            "missingMarkers": missing_markers,
        },
        "summaryProblems": summary_problems,
        "evidenceProblems": evidence_problems,
        "ok": False,
    }

    if missing or unexpected:
        report["reason"] = "用例集合与固定集合不一致"
        exit_code = 2
    elif duplicates:
        report["reason"] = "同一用例执行了多次"
        exit_code = 3
    elif not_passed:
        report["reason"] = "存在未通过、跳过或异常状态的用例"
        exit_code = 4
    elif summary_problems:
        report["reason"] = "摘要与固定集合不一致"
        exit_code = 4
    elif evidence_problems:
        report["reason"] = "证据不足"
        exit_code = 5
    else:
        report["reason"] = "全部固定用例通过且证据齐全"
        report["ok"] = True
        exit_code = 0

    if args.output:
        try:
            with open(args.output, "w", encoding="utf-8") as handle:
                json.dump(report, handle, ensure_ascii=False, indent=2, sort_keys=True)
                handle.write("\n")
        except OSError as error:
            print("错误：无法写入摘要：%s" % error, file=sys.stderr)
            return 6

    if report["ok"]:
        print("通过：%d 个固定用例全部 Passed，证据 %d 个测试库 / %d 份快照"
              % (len(expected), len(store_dirs), snapshots))
        return 0

    print("失败：%s" % report["reason"], file=sys.stderr)
    for label, items in (("缺项", missing), ("多出", unexpected), ("重复", duplicates),
                         ("未通过", not_passed), ("摘要", summary_problems),
                         ("证据", evidence_problems)):
        if items:
            print("  %s：%s" % (label, "；".join(str(item) for item in items)), file=sys.stderr)
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
