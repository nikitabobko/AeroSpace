#!/usr/bin/env bash
cd "$(dirname "$0")"
source ./script/setup.sh

export SWIFTPM_WARNINGS_AS_ERRORS=1
./build-debug.sh
./swift-test.sh

./.debug/aerospace -h > /dev/null
./.debug/aerospace --help > /dev/null
./.debug/aerospace -v | grep -q "0.0.0-SNAPSHOT SNAPSHOT"
./.debug/aerospace --version | grep -q "0.0.0-SNAPSHOT SNAPSHOT"

./periphery.sh

./format.sh
./script/check-uncommitted-files.sh

./lint.sh
./script/check-uncommitted-files.sh

./generate.sh
./script/check-uncommitted-files.sh

echo
echo "✅ All tests have passed successfully"
