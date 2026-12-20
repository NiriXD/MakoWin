# MakoWin

<p>
  <img src="https://shields.io" alt="Platform">
  <img src="https://shields.io" alt="PowerShell">
  <img src="https://shields.io" alt="UI">
  <img src="https://shields.io" alt="RAM">
  <img src="https://shields.io" alt="FPS">
  <img src="https://shields.io" alt="License">
</p>

A lightweight, Wayland **Mako**-inspired notification daemon for Windows 10/11 built with native PowerShell, WPF, and WinRT APIs. It replaces stock Windows toast banners with sleek, rounded charcoal cards featuring a vsync-locked countdown bar, hover-to-pause behavior, and a global Do Not Disturb hotkey.

## Features

- **Native WinRT Listener:** Captures real-time Windows notifications directly via `UserNotificationListener` with near-zero idle CPU usage and ~25 MB RAM footprint.
- **60 FPS Vsync-Locked Animations:** Uses GPU-accelerated `TranslateTransform` and `ScaleTransform` rendering via `CompositionTarget.Rendering` for smooth slide-in/out transitions and zero layout thrashing.
- **Hover-to-Pause Countdown:** Hovering your cursor over a notification freezes its 5-second progress bar and highlights the card border; moving away resumes the exact remaining time.
- **Intuitive Mouse & Keyboard Controls:**
  - **Left-click** a card to dismiss it smoothly.
  - **Right-click** any card to clear the entire notification stack.
  - **`Win + Shift + D`** (or left-click the system tray icon) to toggle **Do Not Disturb**.
- **Click-Through Overlay:** Auto-sizes vertically to active cards and hides from `Alt + Tab` (`WS_EX_TOOLWINDOW`), never blocking clicks on the desktop or windows underneath.
- **CLI Web Installer (`MakoWinSetup.exe`):** Self-contained C# installer with live download speed (`KB/s`–`MB/s`), byte counters, ETA, custom icon generation, Start Menu & Desktop shortcuts, and silent startup registration.

## Installation

### Option 1: CLI Web Installer (Recommended)
1. Download or build `MakoWinSetup.exe` using `BuildInstaller.ps1`.
2. Run `MakoWinSetup.exe` (optionally pass a custom raw GitHub URL as an argument):
   ```powershell
   .\MakoWinSetup.exe
   ```
3. The installer automatically places files in `%LocalAppData%\MakoWin\`, creates **Desktop** and **Start Menu** shortcuts, registers a silent `StartMako.vbs` autostart hook in `shell:startup`, and starts the daemon.

### Option 2: Manual Run
1. Ensure Windows notification access is enabled under **Settings -> Privacy -> Notifications**.
2. Launch `makowin.ps1` silently in the background:
   ```powershell
   Start-Process powershell.exe -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PWD\makowin.ps1`""
   ```

## Hiding Stock Windows Banners

To suppress default Windows 10/11 popup banners while letting MakoWin display them:
1. Open **Action Center** (`Win + A`) or **Settings -> System -> Focus assist**.
2. Set **Focus assist** to **Alarms only**.

## Controls & Shortcuts

| Action | Trigger |
| :--- | :--- |
| **Pause countdown** | Hover mouse over notification |
| **Dismiss single card** | Left-click notification |
| **Dismiss all cards** | Right-click any notification |
| **Toggle Do Not Disturb** | `Win + Shift + D` or left-click tray icon |
| **Tray menu (DND / Clear / Quit)** | Right-click MakoWin system tray icon |

## Building the Installer from Source (Soon)

Compile `MakoWinSetup.exe` on any Windows 10/11 machine using the built-in .NET Framework C# compiler (no Visual Studio required):

```powershell
.\BuildInstaller.ps1
```

## Requirements

- Windows 10 (build 1803+) or Windows 11
- PowerShell 5.1+
- Windows **Notifications** access enabled for desktop apps
