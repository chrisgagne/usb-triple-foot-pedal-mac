#!/bin/zsh
# Builds ./footswitch, the command-line tool that reads and writes the pedal's memory.
# Downloads the source of rgerganov/footswitch (MIT) and libusb/hidapi at fixed commits and compiles
# them into one binary. Needs only Xcode's command-line tools.
set -euo pipefail
cd "$(dirname "$0")"

FOOTSWITCH=454e00b517cf6eaaa4dc5c6c15403732bc2365aa
HIDAPI=71c88299a4c73727d6c6d0bc29b64928b6a2f6d0

T=$(mktemp -d); trap 'rm -rf $T' EXIT
fetch() {  # repository, commit, folder
  git init -q $T/$3
  git -C $T/$3 fetch -q --depth 1 https://github.com/$1.git $2
  git -C $T/$3 -c advice.detachedHead=false checkout -q FETCH_HEAD
}
fetch rgerganov/footswitch $FOOTSWITCH footswitch
fetch libusb/hidapi $HIDAPI hidapi

# At this commit, -r stops with an error on a text macro longer than 6 characters because it checks
# the wrong variable. A backup needs that read to work.
SRC=$T/footswitch/src/footswitch.c
sed -i '' -e 's/if (tr != 8)/if (r != 8)/' -e 's/received: %d", tr)/received: %d", r)/' $SRC
grep -q 'if (r != 8)' $SRC || { echo "The text-macro fix did not apply."; exit 1; }

clang -O2 -w -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -DOSX \
  -I$T/footswitch/include -I$T/hidapi/hidapi -I$T/hidapi/mac \
  $SRC $T/footswitch/src/common.c $T/footswitch/src/debug.c $T/hidapi/mac/hid.c \
  -framework IOKit -framework CoreFoundation -framework AppKit -o footswitch
echo "Built ./footswitch"
