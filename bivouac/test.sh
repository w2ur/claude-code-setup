#!/bin/bash
# The Swift Testing macros are not found without this path when only the Command Line Tools are installed.
set -euo pipefail
cd "$(dirname "$0")"
swift test -j 2 -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing "$@"
node --test scene/work/state.test.mjs scene/work/markdown.test.mjs scene/work/map.test.mjs scene/work/passages.test.mjs
