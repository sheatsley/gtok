#!/bin/sh
# Build gtok in release mode and ad-hoc sign it with the hardened runtime
# (which makes dyld ignore DYLD_INSERT_LIBRARIES and blocks debugger attach).
# Extra arguments are passed to `swift build`. Prints the signature flags,
# then the binary's path as the last line.
set -eu
cd "$(dirname "$0")/.."

# Compile, then locate the binary
swift build -c release "$@"
bin="$(swift build -c release --show-bin-path "$@")/gtok"

# Re-sign ad-hoc with the hardened runtime flag and show the result
codesign --force --sign - --options runtime "$bin"
codesign --display --verbose "$bin" 2>&1 | grep 'flags='
echo "$bin"
