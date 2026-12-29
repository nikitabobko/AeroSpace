#!/usr/bin/env bash
cd "$(dirname "$0")"
source ./script/setup.sh

if grep -E '( Task\.init| Task\s*\{| Task\()' -r ./Sources; then
    echo "ERROR: don't use Task.init directly. Use Task.startUnstructured instead."
    exit 1
fi

./script/install-dep.sh --swiftlint
./.deps/swiftlint/swiftlint lint --quiet
