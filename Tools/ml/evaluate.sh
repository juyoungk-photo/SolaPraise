#!/bin/bash
#
#  evaluate.sh — a checkpoint, judged on the real charts.
#
#  Exports the checkpoint to Core ML, compiles it as Xcode would, and runs
#  the real-chart bench (Tools/bench-score-ocr.swift) through the app's own
#  recognition code with it — the same path the app takes, not Python's.
#
#  Usage (from the repository root):
#      Tools/ml/evaluate.sh <python with torch+coremltools> <fonts> <ckpt.pt> <ocr-bench dir> [bench args…]
#
set -eu
python="$1"; fonts="$2"; ckpt="$3"; bench="$4"; shift 4
work="$(dirname "$ckpt")/eval-$(basename "$ckpt" .pt)"
mkdir -p "$work"
"$python" Tools/ml/train.py "$fonts" "$work" --export "$ckpt" 2>&1 | grep -E "saved|Error" || true
xcrun coremlcompiler compile "$work/ChordReader.mlpackage" "$work" >/dev/null
swiftc -O -o "$work/benchocr" \
    Packages/ScoreKit/Sources/ScoreKitCore/ScoreChordText.swift Packages/ScoreKit/Sources/ScoreKitReader/ScoreRecognition.swift Packages/ScoreKit/Sources/ScoreKitReader/ChordReader.swift \
    Packages/ScoreKit/Sources/ScoreKitReader/ChordGlyphs.swift Tools/bench-score-ocr.swift 2>&1 | grep -E "error" || true
CHORDREADER_MODEL="$work/ChordReader.mlmodelc" "$work/benchocr" "$bench" --dump "$work/boxes.tsv" "$@"
