#!/bin/sh
# Runs the Xcode Tests target's unit tests (Bluetooth, Disk, Kit, RAM) without
# `xcodebuild test`. That needs Developer Mode / developer tools access to launch
# the test host, which the build Mac does not have, so it waits for an admin
# prompt forever. Instead: build the Debug frameworks (build-for-testing needs no
# such access), compile the test files into one executable and run it.
# Tests/SMC.swift is run by Kit/scripts/run-smc-tests.py (make test-smc).
# Tests/ReleaseUpdatesTests.swift tests the in-app update check (Stats/ReleaseUpdates.swift,
# compiled in here) against local file:// fixtures. Some of its tests need fixtures
# and are skipped without them:
#   SAM_STATS_TEST_ADHOC_APP=build/Build/Products/Release/Sam-stats.app   (after make build sign)
#   SAM_STATS_TEST_RELEASE_ZIP=<a published release zip> SAM_STATS_TEST_RELEASE_BUILD=<its build>
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DD="$ROOT/build-test"
xcodebuild build-for-testing -project "$ROOT/Stats.xcodeproj" -scheme Stats -destination 'platform=macOS' \
    -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO -quiet
D="$DD/Build/Products/Debug"
PLATFORM="$(xcrun --sdk macosx --show-sdk-platform-path)"
OUT="$DD/unit-tests"
mkdir -p "$OUT"
cat > "$OUT/main.swift" <<'MAIN'
import XCTest
let suite = XCTestSuite(name: "Sam-stats unit tests")
for c in [BluetoothTests.self, DiskTests.self, KitTests.self, RAM.self, ReleaseUpdatesTests.self] as [XCTestCase.Type] {
    suite.addTest(XCTestSuite(forTestCaseClass: c))
}
suite.run()
let run = suite.testRun!
print("unit tests: \(run.executionCount) run, \(run.totalFailureCount) failed")
exit(run.hasSucceeded && run.executionCount > 0 ? 0 : 1)
MAIN
xcrun swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" -swift-version 5 \
    -Xcc -I -Xcc "$ROOT/Kit/lldb" -Xcc -I -Xcc "$ROOT/Kit" \
    -F "$D" -F "$PLATFORM/Developer/Library/Frameworks" -I "$PLATFORM/Developer/usr/lib" -L "$PLATFORM/Developer/usr/lib" \
    -framework XCTest -framework Kit -framework Bluetooth -framework Disk -framework RAM \
    -Xlinker -rpath -Xlinker "$D" -Xlinker -rpath -Xlinker "$PLATFORM/Developer/Library/Frameworks" \
    -Xlinker -rpath -Xlinker "$PLATFORM/Developer/usr/lib" \
    "$ROOT/Tests/Bluetooth.swift" "$ROOT/Tests/Disk.swift" "$ROOT/Tests/Kit.swift" "$ROOT/Tests/RAM.swift" \
    "$ROOT/Stats/ReleaseUpdates.swift" "$ROOT/Tests/ReleaseUpdatesTests.swift" "$OUT/main.swift" \
    -o "$OUT/unit-tests"
# Keep the XCTest transcript with the build products and repeat failures at
# the end of the job log. Preserve the executable's exit status.
status=0
"$OUT/unit-tests" > "$OUT/results.log" 2>&1 || status=$?
cat "$OUT/results.log"
if [ "$status" -ne 0 ]; then
    grep -E 'error:|^Test Case .* failed' "$OUT/results.log" >&2 || true
fi
exit "$status"
