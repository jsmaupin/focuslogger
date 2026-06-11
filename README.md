# focuslogger

A tiny Windows utility that logs every window focus change to a file and the terminal.

## Why

Something kept minimizing my game at the worst possible moments. I had no idea what was stealing focus — a notification, an auto-updater, a background process — so I built this to catch the culprit in the act.

## What it logs

Every time any window becomes the foreground, focuslogger records the time, window title, and executable name:

```
=== FocusLogger started 2026-06-10 23:25:01 ===
[2026-06-10 23:25:04] "My Game" | game.exe
[2026-06-10 23:25:07] "Some Annoying Popup" | culprit.exe
[2026-06-10 23:25:07] "My Game" | game.exe
```

Output goes to both the terminal and `focus_log.txt` in the current working directory. The log file is appended to across runs, so you can leave it running in the background and review it later.

## Building

Requires [Zig](https://ziglang.org/) 0.16.0.

```powershell
zig build
```

## Running

```powershell
# Run directly (Ctrl+C to stop)
zig build run

# Or run the compiled binary
.\zig-out\bin\focuslogger.exe
```

The log file (`focus_log.txt`) is created in whichever directory you run the binary from.

## How it works

focuslogger installs a [`SetWinEventHook`](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwineventhook) listener for the `EVENT_SYSTEM_FOREGROUND` event. This fires the moment any window takes focus, system-wide. A standard Win32 message loop delivers the callbacks, so the process uses essentially zero CPU while idle.

For each event it resolves the window's process name via `QueryFullProcessImageNameW` and writes a timestamped line.
