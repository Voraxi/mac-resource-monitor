#!/bin/bash
# Runs the exam countdown tests (plain swiftc, no Xcode test target needed).
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d)/exam-tests"
swiftc -O -target "$(uname -m)-apple-macos14.0" Shared/Exams.swift Tests/ExamCountdown/main.swift -o "$out"
"$out"
