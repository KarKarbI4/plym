#!/bin/sh
set -eu
cd "$(dirname "$0")"
/usr/bin/clang -O2 -Wall -Werror -fobjc-arc -framework AppKit -framework Carbon -framework ApplicationServices app-hotkeys.m -o app-hotkeys.new
mv app-hotkeys.new app-hotkeys
