#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swiftc -frontend -parse $(find RunesIOS Shared -name '*.swift')
swiftc -typecheck RunesIOS/Rotary/DialMath.swift Tests/DialTests.swift
{ cat RunesIOS/Rotary/DialMath.swift; sed 's/@main struct/struct/' Tests/DialTests.swift; echo 'try DialTests.main()'; } | swift -
bash -n Tools/build-personal.sh
git diff --check
