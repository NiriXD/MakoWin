# MakoWin

![Stars](https://img.shields.io/github/stars/NiriXD/MakoWin?style=flat-square&color=949BB8&labelColor=22232B&v=2) ![Commit](https://img.shields.io/github/last-commit/NiriXD/MakoWin?style=flat-square&color=949BB8&labelColor=22232B&v=2) ![OS](https://img.shields.io/badge/OS-Win10%2F11-22232B?style=flat-square&v=2)

Lightweight Wayland **Mako**-inspired notification daemon for Windows built with native PowerShell, WPF, and WinRT.

## Features
- **Native WinRT Listener:** Captures real-time Windows notifications (~25 MB RAM).
- **60 FPS Vsync Animations:** GPU-accelerated slide-in/out and countdown progress bar.
- **Hover-to-Pause:** Freezing the timer on hover and resuming when your mouse leaves.
- **Do Not Disturb:** Global `Win + Shift + D` hotkey and system tray toggle.

## Installation
1. Run `.\MakoWinSetup.exe` to download the latest build, create Desktop/Start Menu shortcuts, and enable autostart.
2. Open **Settings -> System -> Focus assist** and set it to **Alarms only** to hide stock Windows banners.

### Manual Run
powershell
Start-Process powershell.exe -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "$PWD\makowin.ps1""


## Controls
- **Hover:** Pause countdown timer
- **Left-click:** Dismiss single card
- **Right-click:** Clear all cards
- **Win + Shift + D:** Toggle Do Not Disturb

## Building from Source
powershell
.\BuildInstaller.ps1


## Uninstallation
1. Right-click the **MakoWin** tray icon and click **Quit MakoWin**.
2. Delete `%LocalAppData%\MakoWin`, `shell:startup\StartMako.vbs`, and the Desktop/Start Menu shortcuts.
