#!/bin/sh
# Build the gtok proof of concept and ad-hoc sign it with hardened runtime.
# Hardened runtime makes dyld ignore DYLD_INSERT_LIBRARIES and blocks debugger
# attach. Requires the Xcode Command Line Tools (swiftc, codesign).
set -eu
cd "$(dirname "$0")"

# Compile the single source file
swiftc -O poc.swift -o gtok-poc

# Re-sign ad-hoc with the hardened runtime flag
codesign --force --sign - --options runtime gtok-poc

# Show the signature flags; expect "flags=0x10002(adhoc,runtime)"
codesign --display --verbose gtok-poc 2>&1 | grep -E 'flags|CDHash'
