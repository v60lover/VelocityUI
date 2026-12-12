#!/usr/bin/env bash
# One UI-test fling run: launches a runtime's post feed, flings it with real touches while
# iOS records the scroll hitch metrics, then writes one JSON that holds the app's own report
# (memory, CPU, gray cells) plus a "systemScroll" object with the system-measured numbers.
#
# Usage: [BENCH_CELL=post|heavy] fling-once.sh <device-id> <runtime> <fast|medium> <flings> <out.json> [stall-ms]
# Expects `xcodebuild build-for-testing -scheme BenchmarkHostUITests` to have run.
set -euo pipefail

DEVICE="$1"; RUNTIME="$2"; SPEED="$3"; FLINGS="$4"; OUT="$5"; STALL="${6:-0}"
HOST_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

TEST_RUNNER_BENCH_RUNTIME="$RUNTIME" TEST_RUNNER_BENCH_SPEED="$SPEED" TEST_RUNNER_BENCH_CELL="${BENCH_CELL:-post}" \
TEST_RUNNER_BENCH_FLINGS="$FLINGS" TEST_RUNNER_BENCH_STALL_MS="$STALL" \
xcodebuild test-without-building \
  -project "$HOST_DIR/BenchmarkHost.xcodeproj" -scheme BenchmarkHostUITests \
  -destination "platform=iOS,id=$DEVICE" -resultBundlePath "$WORK/run.xcresult" \
  >"$WORK/xcodebuild.log" 2>&1 || { tail -30 "$WORK/xcodebuild.log" >&2; exit 1; }

xcrun xcresulttool get test-results metrics --path "$WORK/run.xcresult" >"$WORK/metrics.json"
xcrun devicectl device copy from --device "$DEVICE" --domain-type appDataContainer \
  --domain-identifier com.velocityui.BenchmarkHost --source Documents/benchmark-report.json \
  --destination "$WORK/app.json" >/dev/null

python3 - "$WORK/metrics.json" "$WORK/app.json" "$OUT" "$SPEED" "$FLINGS" "$STALL" <<'PY'
import json, sys
metrics_path, app_path, out_path, speed, flings, stall = sys.argv[1:]
keys = {
    "animation.hitch.time.ratio": "hitchTimeRatioMsPerSec",
    "animation.hitch.number": "hitchCount",
    "animation.hitches.total.duration": "hitchTotalMs",
    "animation.frame.rate": "frameRateFps",
    "Scroll_DraggingAndDeceleration.duration": "scrollSeconds",
}
system = {"speed": speed, "flings": int(flings), "injectedStallMs": int(stall)}
for test in json.load(open(metrics_path)):
    for run in test["testRuns"]:
        for m in run["metrics"]:
            for suffix, name in keys.items():
                values = m["measurements"]
                if m["identifier"].endswith(suffix) and values:
                    # One value per fling. Counts and durations add up; ratio and rate are
                    # per-second values, so they are recomputed from the totals below.
                    system[name] = sum(values)
                    if name in ("hitchTimeRatioMsPerSec", "frameRateFps"):
                        system[name + "PerFling"] = values
missing = [n for n in keys.values() if n not in system]
if not missing:
    secs = system["scrollSeconds"]
    system["hitchTimeRatioMsPerSec"] = system["hitchTotalMs"] / secs if secs > 0 else 0
    rates = system["frameRateFpsPerFling"]
    system["frameRateFps"] = sum(rates) / len(rates)
    system["flingsMeasured"] = len(rates)
if missing:
    sys.exit(f"system scroll metrics missing: {missing}")
report = json.load(open(app_path))
report["systemScroll"] = system
json.dump(report, open(out_path, "w"))
PY
echo "$OUT"
