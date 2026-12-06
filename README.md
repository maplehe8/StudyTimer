# StudyTimer for MacOS and Windows

## A customizable minimalistic "Apple-like" pomodoro study timer for both MacOS and Windows.

<img src="docs/timer.png" width="267" height="366" alt="Full-size StudyTimer in dark mode."> <img src="docs/timer-light.png" width="267" height="366" alt="Full-size StudyTimer in light mode.">

<img src="docs/timer-compact-dark.png" width="180" height="140" alt="Compact StudyTimer in dark mode."> <img src="docs/timer-compact-light.png" width="180" height="140" alt="Compact StudyTimer in light mode.">

Click the timer in the menu bar or notification area and choose **Show Timer** to reopen the window. Use the gear to set durations, skip either kind of break, choose a completion sound, or change the appearance. Drag a corner to switch between the full dial and the compact timer.

[Download StudyTimer for Mac or Windows](https://github.com/maplehe8/StudyTimer/releases/latest)

## Build for macOS

On macOS 26 or later, install Python 3 and Xcode command-line tools with the macOS 26 SDK. From the repository root, run

```sh
zsh macos/build.zsh "$PWD/build/StudyTimer.app" --universal
open build/StudyTimer.app
```

To package the universal app, run `python3 macos/package.py build/StudyTimer.app dist`.

## Build for Windows

The Windows build runs on macOS and produces x64 and ARM64 ZIPs in `dist/`. Download and extract the macOS UCRT toolchain and the WebView2 SDK into `.deps/`. The SDK package is a ZIP archive. [LLVM-MinGW release](https://github.com/mstorsjo/llvm-mingw/releases/tag/20261202) · [Microsoft WebView2 SDK](https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.4370.26)

```sh
python3 windows/build.py \
  --toolchain .deps/llvm-mingw-20261202-ucrt-macos-universal \
  --webview-sdk .deps/webview2
```

On Windows 11, extract the ZIP for your processor and open `StudyTimer.exe` with `WebView2Loader.dll` beside it. If prompted, install the [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/).

## Tests

With the macOS toolchain and Node.js installed, run `zsh tests/run.zsh` to check countdowns, pause and resume, break schedules, session planning, and saved state on both platforms.
