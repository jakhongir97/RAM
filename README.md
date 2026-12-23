# RAM

A desktop card and a details window that show where this Mac's memory goes. Built 2026-12-23.

- **Card:** used memory, its parts, and the five biggest groups. Click it for details, drag it to move it. Point at it for the pin (keep on top) and close buttons. Right-click for Open at Login and Quit.
- **Details:** every part explained, history (10 minutes, 1 hour, 24 hours), and every process grouped by app, simulator or tool. Opening the app again from Spotlight also shows it.

## How it counts

- **Used** = apps + wired + compressed. Activity Monitor shows 1–2 GB more: it also counts app memory macOS may drop (here under Cached) and the 0.63 GB kept by the hardware.
- **In RAM now** counts compressed memory at its squeezed size, so all rows add up to used.
- **Full size** is Activity Monitor's Memory column.
- **Squeezed** is the part of the full size that is compressed now.
- **Kernel & drivers** is what is left when every process is counted.
- Every process is read from the kernel's own books with `ledger()`, a private call that also works for macOS's processes without a password. If Apple removes it, the app falls back to `task_info`, and macOS's own processes show as 0.

`/Applications/RAM.app/Contents/MacOS/RAM --dump` prints one reading; add `--all` for every process.

## Build

```sh
xcodegen generate
xcodebuild -project RAM.xcodeproj -scheme RAM -configuration Release -derivedDataPath /tmp/ram-build build
pkill -x RAM; ditto /tmp/ram-build/Build/Products/Release/RAM.app /Applications/RAM.app && open /Applications/RAM.app
```

History is kept in `~/Library/Application Support/RAM/history.jsonl`, one line per minute for the last day.
