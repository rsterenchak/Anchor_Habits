#!/bin/bash
#
# Builds the Anchor and AnchorWidgetExtension schemes and runs the Anchor test
# plan on an iPhone simulator. Exits non-zero if any step fails.
#
# This is what CI and the Claude run pipeline call. It needs a Mac with Xcode
# and at least one iPhone simulator installed. It needs no certificate,
# provisioning profile or Apple account.
#
# Usage: ./scripts/xcode-test.sh
#   SIMULATOR_UDID=<udid>  use this simulator instead of picking one

set -euo pipefail

cd "$(dirname "$0")/.."

PROJECT="Anchor/Anchor.xcodeproj"

# Sign ad hoc ("-"), with no team: nothing has to be installed on the machine.
# Signing cannot be switched off completely (CODE_SIGNING_ALLOWED=NO), because
# that drops the entitlements, and without the App Group entitlement the app
# crashes at launch when SwiftData opens the shared store.
SIGNING=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=)

# Picks an available iPhone simulator on the newest installed iOS runtime.
# A simulator that is already booted wins, so a local run reuses it.
pick_simulator() {
    xcrun simctl list devices available | awk '
        /^-- / {
            version = ""
            if ($2 == "iOS") version = $3
            next
        }
        version != "" && /^ +iPhone / {
            if (!match($0, /\([0-9A-F-]{36}\)/)) next
            udid = substr($0, RSTART + 1, RLENGTH - 2)
            name = substr($0, 1, RSTART - 1)
            gsub(/^ +| +$/, "", name)
            booted = ($0 ~ /\(Booted\)/) ? 1 : 0
            split(version, part, ".")
            rank = part[1] * 1000000 + part[2] * 1000 + part[3]
            if (rank > bestRank || (rank == bestRank && booted > bestBooted)) {
                bestRank = rank
                bestBooted = booted
                best = udid "\t" name "\tiOS " version
            }
        }
        END { if (best != "") print best }
    '
}

if [ -n "${SIMULATOR_UDID:-}" ]; then
    udid="$SIMULATOR_UDID"
    description="$udid (from SIMULATOR_UDID)"
else
    picked="$(pick_simulator)"
    if [ -z "$picked" ]; then
        echo "error: no available iPhone simulator found." >&2
        xcrun simctl list devices available >&2
        exit 1
    fi
    IFS=$'\t' read -r udid name runtime <<< "$picked"
    description="$name, $runtime ($udid)"
fi

echo "== Xcode"
xcodebuild -version
echo "== Simulator: $description"

destination="platform=iOS Simulator,id=$udid"
started=$SECONDS

# Start the simulator now, so it boots while the schemes build instead of
# after. On a fresh CI runner the wait for the simulator is most of the run.
# A simulator that is already booted, or one that will not boot here, is left
# for xcodebuild to deal with.
xcrun simctl boot "$udid" >/dev/null 2>&1 || true

# The build that the routine's build command also runs.
build() {
    echo "== Building scheme $1"
    xcodebuild build \
        -project "$PROJECT" \
        -scheme "$1" \
        -destination "$destination" \
        "${SIGNING[@]}"
}

build Anchor
build AnchorWidgetExtension

echo "== Testing scheme Anchor"
xcodebuild test \
    -project "$PROJECT" \
    -scheme Anchor \
    -destination "$destination" \
    -parallel-testing-enabled NO \
    "${SIGNING[@]}"

echo "== Passed: both schemes built and the Anchor test plan passed in $((SECONDS - started))s"
echo "== Xcode: $(xcodebuild -version | tr '\n' ' ')"
echo "== Simulator: $description"
