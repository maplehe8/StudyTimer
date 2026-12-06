#!/bin/zsh
set -eu
cd "${0:A:h:h}"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
for suite in SessionChecks PlannerChecks; do
    xcrun swiftc -swift-version 6 macos/Sources/{FocusPlan,Session}.swift "tests/$suite.swift" -o "$scratch/$suite"
    "$scratch/$suite"
done
node tests/model.cjs
