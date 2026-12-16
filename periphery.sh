#!/usr/bin/env bash
cd "$(dirname "$0")"
source ./script/setup.sh

if [ "$(uname -m)" = x86_64 ]; then
    # periphery prebuild binary only runs on arm
    echo 'warning: periphery is disabled on x86_64' > /dev/stderr
else
    ./script/install-dep.sh --periphery
    # Disable superfluous comments detection because it's buggy. todo: report to periphery maintainer
    # The prebuilt Periphery binary has library search paths tied to its build machine.
    DYLD_LIBRARY_PATH="$(swiftly use --print-location)/usr/lib" \
        ./.deps/periphery/periphery scan --quiet \
            --strict \
            --disable-redundant-public-analysis \
            --no-superfluous-ignore-comments
fi
