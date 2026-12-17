#!/bin/sh
set -eu
cd "$(dirname "$0")"

label=local.app-hotkeys
domain="gui/$(id -u)"
agents="$HOME/Library/LaunchAgents"
plist="$agents/$label.plist"
binary="$(pwd -P)/app-hotkeys"

# Never replace a different installation or a user-edited agent.
umask 077
mkdir -p "$agents" "$HOME/Library/Logs"
tmp=$(mktemp "$agents/.$label.XXXXXX")
trap 'rm -f "$tmp"' EXIT
cp "$label.plist.in" "$tmp"
plutil -insert ProgramArguments.0 -string "$binary" "$tmp"
plutil -replace StandardErrorPath -string "$HOME/Library/Logs/$label.log" "$tmp"
plutil -lint "$tmp" >/dev/null

if [ -e "$plist" ] || [ -L "$plist" ]; then
    if [ -L "$plist" ] || ! cmp -s "$tmp" "$plist"; then
        echo "Existing agent differs. Check $plist before installing." >&2
        exit 1
    fi
elif launchctl print "$domain/$label" >/dev/null 2>&1; then
    echo "An agent named $label is already loaded. Stop it before installing." >&2
    exit 1
fi

./build.sh
if [ ! -e "$plist" ]; then
    ln "$tmp" "$plist"
fi

launchctl enable "$domain/$label"
if launchctl print "$domain/$label" >/dev/null 2>&1; then
    launchctl kickstart -k "$domain/$label"
else
    launchctl bootstrap "$domain" "$plist"
fi
echo "Plym installed. Run ./app-hotkeys --list to see the saved Dock order."
