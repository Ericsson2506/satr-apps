# Opens a stream in the Windows app and checks that the picture moves.
param([Parameter(Mandatory)] [string] $App)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class Native {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint x, uint y, uint data, IntPtr extra);
}
'@

# Screenshots go to the log as small base64 pictures. Returns the content of the middle of the screen.
function Save-Screen([string] $Name) {
    $size = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $picture = New-Object System.Drawing.Bitmap $size.Width, $size.Height
    [System.Drawing.Graphics]::FromImage($picture).CopyFromScreen(0, 0, 0, 0, $picture.Size)
    $small = New-Object System.Drawing.Bitmap $picture, 640, ([int](640 * $size.Height / $size.Width))
    $stream = New-Object System.IO.MemoryStream
    $small.Save($stream, [System.Drawing.Imaging.ImageFormat]::Jpeg)
    Write-Host "SCREEN $Name $([Convert]::ToBase64String($stream.ToArray()))"
    $colors = foreach ($x in 1..9) { $picture.GetPixel(100 + 60 * $x, 350).ToArgb() }
    return $colors -join ' '
}

function Assert-Running([string] $When) {
    $process.Refresh()
    if ($process.HasExited) {
        Save-Screen 'failed' | Out-Null
        Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000 } -MaxEvents 3 -ErrorAction SilentlyContinue | Format-List Message
        throw "FAILED: the app closed $When (exit code $($process.ExitCode))"
    }
}

# Signed in already: the login itself needs a browser.
$settings = "$env:APPDATA\pl.wnryba\SATR"
New-Item -ItemType Directory -Force $settings | Out-Null
Set-Content "$settings\shared_preferences.json" '{"flutter.token":"key"}' -Encoding ascii

$process = Start-Process $App -PassThru
Start-Sleep 8
Assert-Running 'at start'
[Native]::MoveWindow($process.MainWindowHandle, 0, 0, 800, 700, $true) | Out-Null
[Native]::SetForegroundWindow($process.MainWindowHandle) | Out-Null
Start-Sleep 3
Save-Screen 'list' | Out-Null
[Native]::SetCursorPos(300, 180) | Out-Null
Start-Sleep 1
[Native]::mouse_event(2, 0, 0, 0, [IntPtr]::Zero)
[Native]::mouse_event(4, 0, 0, 0, [IntPtr]::Zero)
Start-Sleep 12
Assert-Running 'after opening a stream'
$first = Save-Screen 'playing'
Start-Sleep 2
$second = Save-Screen 'later'
if ($first -eq $second) { throw 'FAILED: the picture does not move' }
[System.Windows.Forms.SendKeys]::SendWait('f')
Start-Sleep 3
Assert-Running 'in full screen'
$rect = New-Object Native+Rect
[Native]::GetWindowRect($process.MainWindowHandle, [ref] $rect) | Out-Null
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
Save-Screen 'fullscreen' | Out-Null
if ($rect.Right -ne $screen.Width -or $rect.Bottom -ne $screen.Height) { throw "FAILED: full screen covers $($rect.Right)x$($rect.Bottom) of $($screen.Width)x$($screen.Height)" }
[System.Windows.Forms.SendKeys]::SendWait('{ESC}')
Start-Sleep 2
Assert-Running 'after full screen'
Save-Screen 'window' | Out-Null
$process.Kill()
Write-Host 'PASSED'
