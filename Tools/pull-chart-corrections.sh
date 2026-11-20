#!/bin/bash
#
#  pull-chart-corrections.sh — chords corrected in 작업실 on a device, back
#  to the answer keys they correct (Tools/ChartCorrections.swift).
#
#  Copies the app's 작업실 list and its kept chords off a connected device
#  (cable or Wi-Fi) or a simulator, and writes a review of each corrected
#  page beside the answer keys, under the kept data — never into the
#  repository: the reviews name the charts.
#
#  Usage (from the repository root):
#      Tools/pull-chart-corrections.sh "<device name or id>"   # xcrun devicectl list devices
#      Tools/pull-chart-corrections.sh <simulator UDID>        # xcrun simctl list devices booted
#
#  SOLAPRAISE_TESTDATA points at the kept data (default
#  ~/Documents/Project/SolaPraise-testdata); reviews go to its
#  ocr-bench/review/device/. BUNDLE_ID overrides the app's bundle id.
#

set -eu
cd "$(dirname "$0")/.."
DEVICE="${1:?usage: Tools/pull-chart-corrections.sh <device name, id or simulator UDID>}"
DATA="${SOLAPRAISE_TESTDATA:-$HOME/Documents/Project/SolaPraise-testdata}"
ROOT="$DATA/ocr-bench/review/device"
BUNDLE="${BUNDLE_ID:-com.juyoungkim.solapraise}"
WORK="${TMPDIR:-/tmp}/chart-corrections"
rm -rf "$WORK"
mkdir -p "$WORK/Scores" "$WORK/ScoreEdits"

if CONTAINER=$(xcrun simctl get_app_container "$DEVICE" "$BUNDLE" data 2>/dev/null); then
    cp "$CONTAINER/Documents/Scores/index.json" "$WORK/Scores/" 2>/dev/null || true
    cp "$CONTAINER/Library/Application Support/ScoreEdits/"*.json "$WORK/ScoreEdits/" 2>/dev/null || true
else
    copy() {
        xcrun devicectl device copy from --device "$DEVICE" --domain-type appDataContainer \
            --domain-identifier "$BUNDLE" --source "$1" --destination "$2" >/dev/null
    }
    copy "Documents/Scores/index.json" "$WORK/Scores/index.json"
    copy "Library/Application Support/ScoreEdits" "$WORK/ScoreEdits" || echo "no kept chords on the device yet"
fi

swiftc -O -o "$WORK/collect" Sources/Sheet/ChartAnnotations.swift Tools/ChartCorrections.swift \
    Tools/collect-chart-corrections.swift
"$WORK/collect" "$ROOT" --device "$WORK"
