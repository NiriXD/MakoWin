#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# 1. Single-Instance Guard
$createdNew = $false
$script:Mutex = New-Object System.Threading.Mutex($true, "Global\MakoWinNotificationDaemon_v6", [ref]$createdNew)
if (-not $createdNew) {
    exit 0
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing, System.Runtime.WindowsRuntime

# 2. Load WinRT Notification APIs Safely
$null = [Windows.UI.Notifications.Management.UserNotificationListener, Windows.UI.Notifications.Management, ContentType = WindowsRuntime]
$null = [Windows.UI.Notifications.Management.UserNotificationListenerAccessStatus, Windows.UI.Notifications.Management, ContentType = WindowsRuntime]
$null = [Windows.UI.Notifications.UserNotification, Windows.UI.Notifications, ContentType = WindowsRuntime]

$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]

function Invoke-WinRtAsync($WinRtTask, $ResultType) {
    $netTask = $asTaskGeneric.MakeGenericMethod($ResultType).Invoke($null, @($WinRtTask))
    $netTask.Wait(-1) | Out-Null
    return $netTask.Result
}

$listener = [Windows.UI.Notifications.Management.UserNotificationListener]::Current
$access = Invoke-WinRtAsync ($listener.RequestAccessAsync()) ([Windows.UI.Notifications.Management.UserNotificationListenerAccessStatus])

if ($access -ne 'Allowed') {
    [System.Windows.MessageBox]::Show(
        "Notification access is disabled.`n`nEnable it in Windows Settings -> Privacy -> Notifications, then restart MakoWin.",
        "MakoWin",
        [System.Windows.MessageBoxButton]::OK,
        [System.Windows.MessageBoxImage]::Warning
    ) | Out-Null
    $script:Mutex.ReleaseMutex()
    [Environment]::Exit(1)
}

# 3. Configuration & Frozen Brushes
$script:Config = @{
    MaxVisibleCards = 5
    DurationMs      = 5000.0
    EnterMs         = 220.0
    FadeOutMs       = 220.0
    CardWidth       = 336.0
    BarWidth        = 304.0
    PollIntervalMs  = 500
}

$bc = [System.Windows.Media.BrushConverter]::new()
$script:Theme = @{
    CardBg        = $bc.ConvertFromString("#F722232B")
    CardBorder    = $bc.ConvertFromString("#FF3E4050")
    CardBorderHov = $bc.ConvertFromString("#FF6B708E")
    AppText       = $bc.ConvertFromString("#FFA1A5B8")
    CloseText     = $bc.ConvertFromString("#FF7D8196")
    TitleText     = $bc.ConvertFromString("#FFF2F3F7")
    BodyText      = $bc.ConvertFromString("#FFCACDD8")
    TrackBg       = $bc.ConvertFromString("#FF323440")
    FillNormal    = $bc.ConvertFromString("#FF949BB8")
    FillPaused    = $bc.ConvertFromString("#FFC9D0F0")
}
foreach ($brush in $script:Theme.Values) {
    if ($brush.CanFreeze) { $brush.Freeze() }
}

$script:FontSegoe = New-Object System.Windows.Media.FontFamily("Segoe UI")
$script:DndEnabled = $false
$script:ActiveCards = New-Object System.Collections.Generic.List[PSCustomObject]
$script:Stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
$script:LastFrameMs = $script:Stopwatch.Elapsed.TotalMilliseconds

# 4. Transparent Auto-Sizing Overlay Window
$window = New-Object System.Windows.Window
$window.WindowStyle = [System.Windows.WindowStyle]::None
$window.AllowsTransparency = $true
$window.Background = [System.Windows.Media.Brushes]::Transparent
$window.Topmost = $true
$window.ShowInTaskbar = $false
$window.Width = $script:Config.CardWidth + 28
$window.SizeToContent = [System.Windows.SizeToContent]::Height

$stack = New-Object System.Windows.Controls.StackPanel
$stack.Margin = New-Object System.Windows.Thickness(12, 16, 16, 6)
$stack.VerticalAlignment = [System.Windows.VerticalAlignment]::Top
$window.Content = $stack

function Update-WindowPosition {
    $workArea = [System.Windows.SystemParameters]::WorkArea
    $window.Left = $workArea.Right - $window.Width
    $window.Top = $workArea.Top
}
Update-WindowPosition
$window.Show()

# 5. Win32 Interop (Hide from Alt+Tab + Global Hotkey Win+Shift+D + SetForegroundWindow)
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class Win32MakoNative {
    [DllImport("user32.dll")]
    public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")]
    public static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
    [DllImport("user32.dll")]
    public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [DllImport("user32.dll")]
    public static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
}
"@

$hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($window)).Handle
$exStyle = [Win32MakoNative]::GetWindowLong($hwnd, -20)
[Win32MakoNative]::SetWindowLong($hwnd, -20, ($exStyle -bor 0x80) -band (-bnot 0x40000)) | Out-Null
[Win32MakoNative]::RegisterHotKey($hwnd, 9001, 0x000C, 0x44) | Out-Null

# 6. Helper to Trigger Smooth Exit on Any Card
function Start-CardExit($state) {
    if ($state.Closing) { return }
    $state.Closing = $true
    $state.Scale.ScaleX = 0.0
}

function Dismiss-AllCards {
    foreach ($st in @($script:ActiveCards)) {
        Start-CardExit $st
    }
}

# 7. Toast Card Builder (Zero CPU DropShadow, RenderTransform-only animations)
function Show-MakoToast([string]$App, [string]$Title, [string]$Body, [switch]$Force) {
    if ($script:DndEnabled -and -not $Force) { return }

    if ([string]::IsNullOrWhiteSpace($App)) { $App = "System" }
    if ([string]::IsNullOrWhiteSpace($Body) -and -not [string]::IsNullOrWhiteSpace($Title)) {
        $Body = $Title
        $Title = ""
    }
    if ([string]::IsNullOrWhiteSpace($Body)) { $Body = "New notification" }

    while ($script:ActiveCards.Count -ge $script:Config.MaxVisibleCards) {
        $oldest = $script:ActiveCards[$script:ActiveCards.Count - 1]
        Start-CardExit $oldest
        $stack.Children.Remove($oldest.Border)
        $null = $script:ActiveCards.Remove($oldest)
    }

    Update-WindowPosition

    $slideTransform = New-Object System.Windows.Media.TranslateTransform(42, 0)

    $border = New-Object System.Windows.Controls.Border
    $border.Width = $script:Config.CardWidth
    $border.Background = $script:Theme.CardBg
    $border.BorderBrush = $script:Theme.CardBorder
    $border.BorderThickness = New-Object System.Windows.Thickness(1.5)
    $border.CornerRadius = New-Object System.Windows.CornerRadius(14)
    $border.Padding = New-Object System.Windows.Thickness(14, 11, 14, 11)
    $border.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10)
    $border.Opacity = 0.0
    $border.RenderTransform = $slideTransform
    $border.CacheMode = New-Object System.Windows.Media.BitmapCache
    $border.Cursor = [System.Windows.Input.Cursors]::Hand

    $panel = New-Object System.Windows.Controls.StackPanel

    $headerGrid = New-Object System.Windows.Controls.Grid
    $appText = New-Object System.Windows.Controls.TextBlock
    $appText.Text = $App.ToUpper()
    $appText.FontFamily = $script:FontSegoe
    $appText.FontSize = 10
    $appText.FontWeight = [System.Windows.FontWeights]::Bold
    $appText.Foreground = $script:Theme.AppText
    $appText.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
    $appText.MaxWidth = 270
    $appText.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left

    $closeHint = New-Object System.Windows.Controls.TextBlock
    $closeHint.Text = "x"
    $closeHint.FontFamily = $script:FontSegoe
    $closeHint.FontSize = 12
    $closeHint.FontWeight = [System.Windows.FontWeights]::Bold
    $closeHint.Foreground = $script:Theme.CloseText
    $closeHint.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
    $closeHint.Margin = New-Object System.Windows.Thickness(0, -2, 0, 0)

    $headerGrid.Children.Add($appText) | Out-Null
    $headerGrid.Children.Add($closeHint) | Out-Null
    $panel.Children.Add($headerGrid) | Out-Null

    if (-not [string]::IsNullOrWhiteSpace($Title) -and $Title -ne $Body) {
        $titleText = New-Object System.Windows.Controls.TextBlock
        $titleText.Text = $Title
        $titleText.FontFamily = $script:FontSegoe
        $titleText.FontSize = 13
        $titleText.FontWeight = [System.Windows.FontWeights]::Bold
        $titleText.Foreground = $script:Theme.TitleText
        $titleText.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $titleText.Margin = New-Object System.Windows.Thickness(0, 3, 0, 2)
        $panel.Children.Add($titleText) | Out-Null
    }

    $bodyText = New-Object System.Windows.Controls.TextBlock
    $bodyText.Text = $Body
    $bodyText.FontFamily = $script:FontSegoe
    $bodyText.FontSize = 12
    $bodyText.Foreground = $script:Theme.BodyText
    $bodyText.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $bodyText.MaxHeight = 54
    $bodyText.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
    $panel.Children.Add($bodyText) | Out-Null

    # Progress Bar Track + ScaleTransform Bar (Zero layout recalculation per frame)
    $track = New-Object System.Windows.Controls.Border
    $track.Background = $script:Theme.TrackBg
    $track.CornerRadius = New-Object System.Windows.CornerRadius(2)
    $track.Height = 3.5
    $track.Width = $script:Config.BarWidth
    $track.Margin = New-Object System.Windows.Thickness(0, 10, 0, 0)
    $track.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left

    $scaleTransform = New-Object System.Windows.Media.ScaleTransform(1.0, 1.0)
    $progressFill = New-Object System.Windows.Controls.Border
    $progressFill.Background = $script:Theme.FillNormal
    $progressFill.CornerRadius = New-Object System.Windows.CornerRadius(2)
    $progressFill.Height = 3.5
    $progressFill.Width = $script:Config.BarWidth
    $progressFill.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left
    $progressFill.RenderTransformOrigin = New-Object System.Windows.Point(0, 0.5)
    $progressFill.RenderTransform = $scaleTransform
    $track.Child = $progressFill
    $panel.Children.Add($track) | Out-Null

    $border.Child = $panel

    $state = [PSCustomObject]@{
        EnterElapsedMs = 0.0
        EnterTotalMs   = $script:Config.EnterMs
        RemainingMs    = $script:Config.DurationMs
        TotalMs        = $script:Config.DurationMs
        FadeOutMs      = $script:Config.FadeOutMs
        TotalFadeMs    = $script:Config.FadeOutMs
        IsHovered      = $false
        Closing        = $false
        Fill           = $progressFill
        Scale          = $scaleTransform
        Border         = $border
        Transform      = $slideTransform
    }
    $border.Tag = $state

    $border.Add_MouseEnter({
        param($sender, $e)
        $st = $sender.Tag
        if (-not $st.Closing) {
            $st.IsHovered = $true
            $sender.BorderBrush = $script:Theme.CardBorderHov
            $st.Fill.Background = $script:Theme.FillPaused
        }
    })

    $border.Add_MouseLeave({
        param($sender, $e)
        $st = $sender.Tag
        if (-not $st.Closing) {
            $st.IsHovered = $false
            $sender.BorderBrush = $script:Theme.CardBorder
            $st.Fill.Background = $script:Theme.FillNormal
        }
    })

    $border.Add_MouseLeftButtonUp({
        param($sender, $e)
        Start-CardExit $sender.Tag
    })

    $border.Add_MouseRightButtonUp({
        param($sender, $e)
        Dismiss-AllCards
    })

    $stack.Children.Insert(0, $border)
    $script:ActiveCards.Insert(0, $state)
}

# 8. Single Vsync-Locked Render Loop (Drives Entrance, ScaleX Bar, Hover-Pause, and Exit at native refresh rate)
[System.Windows.Media.CompositionTarget]::add_Rendering({
    $now = $script:Stopwatch.Elapsed.TotalMilliseconds
    $delta = [Math]::Min(50.0, [Math]::Max(0.0, $now - $script:LastFrameMs))
    $script:LastFrameMs = $now

    if ($script:ActiveCards.Count -eq 0) { return }

    for ($i = $script:ActiveCards.Count - 1; $i -ge 0; $i--) {
        $st = $script:ActiveCards[$i]

        if (-not $st.Closing) {
            if ($st.EnterElapsedMs -lt $st.EnterTotalMs) {
                $st.EnterElapsedMs = [Math]::Min($st.EnterTotalMs, $st.EnterElapsedMs + $delta)
                $t = $st.EnterElapsedMs / $st.EnterTotalMs
                $ease = 1.0 - ((1.0 - $t) * (1.0 - $t) * (1.0 - $t))
                $st.Border.Opacity = $ease
                $st.Transform.X = 42.0 * (1.0 - $ease)
            }

            if (-not $st.IsHovered) {
                $st.RemainingMs -= $delta
                if ($st.RemainingMs -gt 0.0) {
                    $st.Scale.ScaleX = $st.RemainingMs / $st.TotalMs
                } else {
                    Start-CardExit $st
                }
            }
        } else {
            $st.FadeOutMs -= $delta
            if ($st.FadeOutMs -gt 0.0) {
                $ratio = $st.FadeOutMs / $st.TotalFadeMs
                $st.Border.Opacity = $ratio
                $st.Transform.X = 28.0 * (1.0 - $ratio)
            } else {
                if ($null -ne $st.Border.Parent) {
                    $st.Border.Parent.Children.Remove($st.Border)
                }
                $script:ActiveCards.RemoveAt($i)
            }
        }
    }
})

# 9. Do Not Disturb Toggle & Global Hotkey Hook
function Switch-MakoDnd {
    $script:DndEnabled = -not $script:DndEnabled
    if ($script:DndEnabled) {
        $wpfDndItem.IsChecked = $true
        $trayIcon.Text = "MakoWin (Do Not Disturb ON)"
        Dismiss-AllCards
        Show-MakoToast "MakoWin" "Do Not Disturb: ON" "Notifications muted | Win+Shift+D to resume" -Force
    } else {
        $wpfDndItem.IsChecked = $false
        $trayIcon.Text = "MakoWin (Active)"
        Show-MakoToast "MakoWin" "Do Not Disturb: OFF" "Notifications resumed" -Force
    }
}

$hwndSource = [System.Windows.Interop.HwndSource]::FromHwnd($hwnd)
$hwndSource.AddHook({
    param([IntPtr]$hwnd, [int]$msg, [IntPtr]$wParam, [IntPtr]$lParam, [ref]$handled)
    if ($msg -eq 0x0312 -and $wParam.ToInt32() -eq 9001) {
        Switch-MakoDnd
        $handled.Value = $true
    }
    return [IntPtr]::Zero
})

# 10. Pure-WPF Tray Menu + Vector Tray Icon
$wpfMenu = New-Object System.Windows.Controls.ContextMenu

$wpfDndItem = New-Object System.Windows.Controls.MenuItem
$wpfDndItem.Header = "Do Not Disturb (Win+Shift+D)"
$wpfDndItem.IsCheckable = $true
$wpfDndItem.Add_Click({ Switch-MakoDnd })

$wpfClearItem = New-Object System.Windows.Controls.MenuItem
$wpfClearItem.Header = "Dismiss All Popups"
$wpfClearItem.Add_Click({ Dismiss-AllCards })

$wpfExitItem = New-Object System.Windows.Controls.MenuItem
$wpfExitItem.Header = "Quit MakoWin"
$wpfExitItem.Add_Click({
    $wpfMenu.IsOpen = $false
    $pollTimer.Stop()
    $trayIcon.Visible = $false
    $trayIcon.Dispose()
    [Win32MakoNative]::UnregisterHotKey($hwnd, 9001) | Out-Null
    $window.Close()
    $script:Mutex.ReleaseMutex()
    [Environment]::Exit(0)
})

$wpfMenu.Items.Add($wpfDndItem) | Out-Null
$wpfMenu.Items.Add($wpfClearItem) | Out-Null
$wpfMenu.Items.Add((New-Object System.Windows.Controls.Separator)) | Out-Null
$wpfMenu.Items.Add($wpfExitItem) | Out-Null

$bmp = New-Object System.Drawing.Bitmap(16, 16)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 34, 35, 43))
$accentBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 161, 165, 184))
$g.FillEllipse($bgBrush, 1, 1, 14, 14)
$g.FillRectangle($accentBrush, 4, 6, 8, 2)
$g.FillRectangle($accentBrush, 4, 9, 5, 2)
$g.Dispose()
$bgBrush.Dispose()
$accentBrush.Dispose()

$trayIcon = New-Object System.Windows.Forms.NotifyIcon
$trayIcon.Icon = [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
$trayIcon.Text = "MakoWin (Active)"
$trayIcon.Visible = $true

$trayIcon.Add_MouseUp({
    param($sender, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
        [Win32MakoNative]::SetForegroundWindow($hwnd) | Out-Null
        $wpfMenu.Placement = [System.Windows.Controls.Primitives.PlacementMode]::MousePoint
        $wpfMenu.IsOpen = $true
    } elseif ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        Switch-MakoDnd
    }
})

# 11. Resilient Notification Polling Loop
$notifListType = [System.Collections.Generic.IReadOnlyList[Windows.UI.Notifications.UserNotification]]
$seenIds = New-Object 'System.Collections.Generic.HashSet[uint32]'

try {
    $initial = Invoke-WinRtAsync ($listener.GetNotificationsAsync(1)) $notifListType
    foreach ($n in $initial) {
        $null = $seenIds.Add($n.Id)
    }
} catch {}

Show-MakoToast "MakoWin" "Mako Daemon Active" "Hover: pause | Left-click: close | Right-click: clear all" -Force

$pollTimer = New-Object System.Windows.Threading.DispatcherTimer
$pollTimer.Interval = [TimeSpan]::FromMilliseconds($script:Config.PollIntervalMs)
$pollTimer.Add_Tick({
    try {
        $notifs = Invoke-WinRtAsync ($listener.GetNotificationsAsync(1)) $notifListType
        if ($null -eq $notifs) { return }

        if ($seenIds.Count -gt 500) {
            $seenIds.Clear()
            foreach ($existing in $notifs) { $null = $seenIds.Add($existing.Id) }
            return
        }

        foreach ($n in $notifs) {
            if ($seenIds.Add($n.Id) -and -not $script:DndEnabled) {
                $appName = "System"
                try {
                    if ($null -ne $n.AppInfo -and $null -ne $n.AppInfo.DisplayInfo) {
                        $appName = $n.AppInfo.DisplayInfo.DisplayName
                    }
                } catch {}

                $title = ""
                $body = ""
                try {
                    if ($null -ne $n.Notification -and $null -ne $n.Notification.Visual) {
                        $bindings = $n.Notification.Visual.Bindings
                        if ($null -ne $bindings -and $bindings.Count -gt 0) {
                            $elements = $bindings[0].GetTextElements()
                            $lines = @()
                            foreach ($el in $elements) {
                                if (-not [string]::IsNullOrWhiteSpace($el.Text)) {
                                    $lines += $el.Text.Trim()
                                }
                            }
                            if ($lines.Count -gt 0) { $title = $lines[0] }
                            if ($lines.Count -gt 1) {
                                $body = ($lines[1..($lines.Count - 1)] -join " ")
                            } else {
                                $body = $title
                                $title = ""
                            }
                        }
                    }
                } catch {}

                Show-MakoToast $appName $title $body
            }
        }
    } catch {}
})
$pollTimer.Start()

[System.Windows.Threading.Dispatcher]::Run()
