# Plym

**Your Dock, one keystroke away.**

Plym brings the **Win + number** shortcut to macOS. Press <kbd>⌥1</kbd> to launch the first pinned app after Finder or bring it to the front. Press it again to hide the app.

[![Shortcut labels appear one by one above ten pinned apps. Option + 1 opens and hides Notes, then opens Calendar after it moves to the first position.](media/app-hotkeys.webp)](https://github.com/KarKarbI4/plym/raw/refs/heads/main/media/app-hotkeys.mp4)

*The shortcut labels appear only in this animation. Your Dock stays unchanged.*

[Download the silent demo (MP4, 1080p, 60 fps, 16.5 seconds)](https://github.com/KarKarbI4/plym/raw/refs/heads/main/media/app-hotkeys.mp4) · [Install](#install) · [Uninstall](#uninstall)

**Your Dock is the configuration.** Drag Calendar ahead of Notes and ⌥1 will open Calendar. Notes moves to ⌥2. The shortcuts update as soon as macOS saves the new order.

- **No setup per app.** Hold Option (⌥) and press 1 through 9 for the first nine pinned apps, or 0 for the tenth.
- **No Accessibility or Input Monitoring permission.** macOS delivers only the shortcuts Plym registers.
- **No Dock reads on a key press.** The app looks up the target in memory and asks macOS to open, focus, or hide it.

## Install

You'll need a Mac with the Xcode Command Line Tools. If you need them, run `xcode-select --install` and finish the installation first.

Run these commands in Terminal as your usual user. Keep the checkout in place after installation.

```sh
git clone https://github.com/KarKarbI4/plym.git ~/.config/app-hotkeys
cd ~/.config/app-hotkeys
./install.sh
```

The [installer](install.sh) builds the program locally and starts a per-user LaunchAgent. It runs at login without a Dock icon or menu bar item. You can keep using Raycast or another launcher. Free up any overlapping **Option + digit** shortcuts first.

> [!NOTE]
> Registered shortcuts take priority over typing special characters with Option and the number row. Empty positions stay available for typing.

## Try it

1. Press **⌥1** to open the first pinned app after Finder.
2. With that app in front, press **⌥1** again. The entire app hides, including its other windows. It keeps running.
3. Drag a different pinned app into the first position. Once the Dock saves the change, press **⌥1** to open the new first app.

Only pinned applications count. Plym skips Finder, spacers, folders, documents, recent apps, and running apps you haven't pinned. If macOS can't locate a pinned app, its position stays reserved and its shortcut is left unregistered.

To see the positions and bundle identifiers saved by the Dock, run

```sh
~/.config/app-hotkeys/app-hotkeys --list
```

This lists the saved order. The log below tells you whether registration succeeded.

## Troubleshooting

**A shortcut does nothing or types a symbol.** Check the registration log. If another app owns the same shortcut, release it there and restart Plym. Other shortcuts keep working.

```sh
tail -n 10 ~/Library/Logs/local.app-hotkeys.log
launchctl kickstart -k "gui/$(id -u)/local.app-hotkeys"
```

**A shortcut opens the previous app.** Check `--list` after a moment. macOS can take a little time to write the new order. To pin a running app, Control-click its Dock icon and select **Options → Keep in Dock**.

**Want to report a bug?** [Open an issue](https://github.com/KarKarbI4/plym/issues/new) with your macOS version, keyboard layout, the shortcut you pressed, and what happened. Omit personal paths and unrelated app names.

## Update

```sh
cd ~/.config/app-hotkeys
git pull --ff-only
./install.sh
```

## Uninstall

Stop the agent and remove its login entry. This leaves the checkout and log in place.

```sh
launchctl bootout "gui/$(id -u)/local.app-hotkeys"
rm ~/Library/LaunchAgents/local.app-hotkeys.plist
```

You can now delete `~/.config/app-hotkeys` and `~/Library/Logs/local.app-hotkeys.log` if you no longer need them.

## How it works

The [Objective-C source](app-hotkeys.m) uses Carbon's `RegisterEventHotKey` for shortcuts and AppKit for app activation and hiding. It has no network or analytics code. Diagnostic messages go to the local log.

A background queue reads `persistent-apps` from `~/Library/Preferences/com.apple.dock.plist` at startup. A file watcher refreshes the in-memory mapping when the preferences change. Every three seconds, Plym also checks the file’s identity, size, and modification time so it can recover from a missed notification. This check skips unchanged files. If the file is missing or unreadable, Plym keeps the last valid mapping and retries once a second. Future macOS versions could change the Dock preferences format.

To build without enabling the agent, run `./build.sh` from the checkout. Run `./app-hotkeys --list` to inspect the Dock mapping without registering shortcuts.
