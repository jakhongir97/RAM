# RAM

See where your Mac's memory goes: a small card on the desktop, and a window with every part of it and every process.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/details-dark.png">
    <img src="docs/details-light.png" width="860" alt="The details window. 23.1 of 36 GB is used, split into apps, wired, compressed, cached and free. Below are a chart of the last hour and a table of simulators, apps and tools.">
  </picture>
  <br>
  <sub>Sample numbers</sub>
</p>

Activity Monitor lists processes one by one. On a developer's Mac that hides the answer, because a single iOS simulator is more than a hundred small processes. RAM adds them up per simulator, and does the same for Xcode's builds, Claude Code, every app and macOS itself.

## What it shows

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/card-dark.png">
  <img src="docs/card-light.png" width="320" align="right" alt="The desktop card, with the used memory, its parts and the five biggest groups.">
</picture>

**The card** has the used memory, its parts, and the five biggest groups.

- Click it for the details, drag it to move it.
- Point at it for the pin (keep on top) and quit buttons.
- Right-click it for Open at Login and Quit.

**The details window** explains every part, charts the last 10 minutes, hour or day, and lists every process, grouped by app, simulator or tool. Sort it by any of the number columns, or press ⌘F to search. Opening the app again, for example from Spotlight, shows it too.

Both follow the Mac's light and dark mode. Apart from app icons, colour appears only when memory gets tight.

<br clear="right">

## Install

You need macOS 26 or later, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen). There is no ready-made download yet.

```sh
brew install xcodegen
git clone https://github.com/jakhongir97/RAM.git
cd RAM
xcodegen generate
xcodebuild -project RAM.xcodeproj -scheme RAM -configuration Release -derivedDataPath /tmp/ram-build build
pkill -x RAM; ditto /tmp/ram-build/Build/Products/Release/RAM.app /Applications/RAM.app && open /Applications/RAM.app
```

This signs the app for your Mac only, so it needs no Apple account. To sign with your own team, see `Signing.xcconfig`. Run `xcodegen generate` again after adding a source file.

## How it counts

- **Used** = apps + wired + compressed. Activity Monitor's Memory Used is higher, by 1–2 GB on a 36 GB Mac: it also counts app memory macOS may drop (here under Cached) and the part the hardware keeps for itself.
- **In RAM now** counts compressed memory at its squeezed size, so all rows add up to used. macOS doesn't say how well each process was squeezed, so every row uses the Mac's average.
- **Full size** is the size before compression, the Memory column in Activity Monitor.
- **Squeezed** is how much of the full size is compressed right now.
- **Kernel & drivers** is what is left when every process is counted.

To compare with other tools, `/Applications/RAM.app/Contents/MacOS/RAM --dump` prints one reading. Add `--all` for every process.

## Good to know

- **Nothing leaves your Mac.** The app has no network code. Besides its settings it keeps one file, `~/Library/Application Support/RAM/history.jsonl`: one line per minute for the last day, with the size of each part and the names and sizes of the three biggest groups. To name the rows it also looks at the paths of running processes, the arguments and folders of your own command line tools, and the name and iOS version of each running simulator. None of that is saved, except the names of those three groups.
- **It relies on two private macOS calls.** `ledger()` reads the memory of every process, including macOS's own, without a password. `responsibility_get_pid_responsible_for_pid` tells which app a background service works for. That rules out the App Store, and a macOS update could break them. Without `ledger()` the app falls back to the public `task_info`, which only reads processes of your own user. The rest is then counted under Kernel & drivers.
- **Tested on one Mac so far:** M3 Pro, 36 GB, macOS 27.2.1, built with Xcode 27.3. Not tested: Intel Macs, sleep and wake, Open at Login, and unplugging a display.

## License

[MIT](LICENSE)
