# Opens two streams next to each other in the Windows app and checks that both pictures move.
# Then shares the screen and a camera, uses the icon next to the clock and starts an update. UpdateMark is the file the pretended installer leaves, Tools the folder with opendeck.js and its packages.
param([Parameter(Mandatory)] [string] $App, [Parameter(Mandatory)] [string] $SiteLog, [Parameter(Mandatory)] [string] $StreamLog, [Parameter(Mandatory)] [string] $UpdateMark, [Parameter(Mandatory)] [string] $Tools)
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
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
    [StructLayout(LayoutKind.Sequential)] public struct IconId { public uint Size; public IntPtr Window; public uint Id; public Guid Guid; }
    [DllImport("shell32.dll")] public static extern int Shell_NotifyIconGetRect(ref IconId id, out Rect rect);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr wparam, IntPtr lparam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string type, string title);
    [DllImport("user32.dll")] public static extern IntPtr SendMessageTimeout(IntPtr window, uint message, IntPtr wparam, IntPtr lparam, uint flags, uint milliseconds, out IntPtr result);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, IntPtr extra);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint x, uint y, uint data, IntPtr extra);
}
'@

# Screenshots go to the log as small base64 pictures. Returns the content of the upper and the lower stream.
function Save-Screen([string] $Name) {
    $size = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $picture = New-Object System.Drawing.Bitmap $size.Width, $size.Height
    [System.Drawing.Graphics]::FromImage($picture).CopyFromScreen(0, 0, 0, 0, $picture.Size)
    $small = New-Object System.Drawing.Bitmap $picture, 800, ([int](800 * $size.Height / $size.Width))
    $stream = New-Object System.IO.MemoryStream
    $small.Save($stream, [System.Drawing.Imaging.ImageFormat]::Jpeg)
    Write-Host "SCREEN $Name $([Convert]::ToBase64String($stream.ToArray()))"
    # The window is 800x700 and the streams are one above the other.
    return @(foreach ($y in 230, 540) { (1..9 | ForEach-Object { $picture.GetPixel(160 + 50 * $_, $y).ToArgb() }) -join ' ' })
}

function Invoke-Click([int] $X, [int] $Y) {
    [Native]::SetCursorPos($X, $Y) | Out-Null
    Start-Sleep 1
    [Native]::mouse_event(2, 0, 0, 0, [IntPtr]::Zero)
    [Native]::mouse_event(4, 0, 0, 0, [IntPtr]::Zero)
}

# Throws when Windows does not know the icon next to the clock.
function Assert-Icon {
    $id = New-Object Native+IconId
    $id.Size = [System.Runtime.InteropServices.Marshal]::SizeOf([type][Native+IconId])
    $id.Window = $window
    $id.Id = 1
    $place = New-Object Native+Rect
    $code = [Native]::Shell_NotifyIconGetRect([ref] $id, [ref] $place)
    Write-Host "Icon: code $code at $($place.Left),$($place.Top)-$($place.Right),$($place.Bottom)"
    if ($code -ne 0) { throw 'FAILED: there is no icon next to the clock' }
}

# Opens the menu of the icon the way Windows does after a right click, and picks an item counted from the top.
function Invoke-TrayMenu([int] $Item, [int] $Items, [string] $Name) {
    [Native]::SetCursorPos(400, 300) | Out-Null
    [Native]::PostMessage($window, 0x8001, [IntPtr] 1, [IntPtr] 0x205) | Out-Null
    Start-Sleep 2
    Save-Screen $Name | Out-Null
    $menu = New-Object Native+Rect
    if (![Native]::GetWindowRect([Native]::FindWindow('#32768', $null), [ref] $menu)) { throw 'FAILED: the icon has no menu' }
    # The last item is under a line.
    $height = ($menu.Bottom - $menu.Top - 15) / $Items
    $y = if ($Item -eq $Items) { $menu.Bottom - 3 - $height / 2 } else { $menu.Top + 3 + $height * ($Item - 0.5) }
    Invoke-Click (($menu.Left + $menu.Right) / 2) $y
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
Set-Content "$settings\shared_preferences.json" (@{ 'flutter.token' = 'key'; 'flutter.computer' = '{"showGames":true,"hotkey":{"key":120,"modifiers":3,"label":"Ctrl + Alt + F9"}}' } | ConvertTo-Json) -Encoding ascii

$process = Start-Process $App -PassThru
Start-Sleep 8
Assert-Running 'at start'
[Native]::MoveWindow($process.MainWindowHandle, 0, 0, 800, 700, $true) | Out-Null
[Native]::SetForegroundWindow($process.MainWindowHandle) | Out-Null
Start-Sleep 3
# The settings have no version, like those of an app updated from 0.8.0, so it first tells what is new.
Save-Screen 'news' | Out-Null
[System.Windows.Forms.SendKeys]::SendWait('{ESC}')
Start-Sleep 2
if (!(Select-String -Path "$settings\shared_preferences.json" -Pattern '"flutter.seenVersion":\s*"(?!0\.8\.0")' -Quiet)) { Save-Screen 'failed' | Out-Null; throw 'FAILED: the news were not read' }
Save-Screen 'list' | Out-Null
Invoke-Click 145 58
Start-Sleep 6
Assert-Running 'after opening a stream'
Invoke-Click 265 58
Start-Sleep 10
Assert-Running 'after opening the second stream'
[Native]::SetCursorPos(400, 400) | Out-Null
Start-Sleep 5
$first = Save-Screen 'playing'
Start-Sleep 2
$second = Save-Screen 'later'
foreach ($i in 0, 1) { if ($first[$i] -eq $second[$i]) { throw "FAILED: picture $($i + 1) does not move" } }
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

$window = $process.MainWindowHandle
Assert-Icon
[Native]::MoveWindow($window, 0, 0, 1024, 740, $true) | Out-Null
Start-Sleep 1
function Wait-Request([string] $Line, [int] $Times, [int] $Seconds) {
    for ($i = 0; $i -lt $Seconds; $i++) {
        if (@(Select-String -Path $SiteLog -Pattern "$Line ").Count -ge $Times) { return $true }
        Start-Sleep 1
    }
    return $false
}
function Open-Share {
    # The bar comes back at the top edge.
    [Native]::SetCursorPos(500, 45) | Out-Null
    Start-Sleep 1
    [Native]::SetCursorPos(500, 35) | Out-Null
    Start-Sleep 2
    [Native]::SetCursorPos(501, 36) | Out-Null
    Start-Sleep 1
    Invoke-Click 896 58
    Start-Sleep 4
}
Open-Share
Save-Screen 'share' | Out-Null
foreach ($try in 1..5) {
    # A slow machine needs longer to list the screens.
    Invoke-Click 770 634
    if (Wait-Request 'POST /api/streams' 1 8) { break }
}
Start-Sleep 5
$before = $process.TotalProcessorTime
Start-Sleep 10
$process.Refresh()
Write-Host "CPU: $([math]::Round(($process.TotalProcessorTime - $before).TotalSeconds * 10)) % of one core, $env:NUMBER_OF_PROCESSORS cores"
Assert-Running 'while sharing'
# On the way that a graphics card takes, not the one of the processor.
if (!($process.Modules | Where-Object ModuleName -eq 'mfh264enc.dll')) { throw 'FAILED: the encoder for graphics cards is not used' }
$received = @(Get-Content $StreamLog | Select-String 'RECEIVED (\d+)x(\d+) (\d+) fps' | Select-Object -Last 8)
$received | ForEach-Object { Write-Host $_.Line }
if (!$received -or ($received | ForEach-Object { [int] $_.Matches[0].Groups[3].Value } | Measure-Object -Average).Average -lt 5) { Save-Screen 'failed' | Out-Null; throw 'FAILED: the shared screen does not arrive' }

# Closed while sharing, the window hides and the sharing goes on.
$process.CloseMainWindow() | Out-Null
Start-Sleep 3
Assert-Running 'when its window was closed while sharing'
Assert-Icon
# New icons are often under the arrow.
[System.Windows.Forms.SendKeys]::SendWait('^{ESC}')
Start-Sleep 1
[System.Windows.Forms.SendKeys]::SendWait('{ESC}')
Save-Screen 'tray' | Out-Null
if ([Native]::IsWindowVisible($window)) { throw 'FAILED: the window did not hide' }
# The machine does not show notices, because it is set not to disturb. Windows still keeps them in its list.
function Test-Notice([string] $Text) {
    foreach ($file in Get-ChildItem "$env:LOCALAPPDATA\Microsoft\Windows\Notifications\wpndatabase.db*") {
        $source = [System.IO.File]::Open($file.FullName, 'Open', 'Read', 'ReadWrite,Delete')
        $copy = New-Object System.IO.MemoryStream
        $source.CopyTo($copy)
        $source.Close()
        if ([System.Text.Encoding]::UTF8.GetString($copy.ToArray()).Contains($Text)) { return $true }
    }
    return $false
}

# A hidden app tells about streams.
if (Test-Notice 'Ewa nadaje') { throw 'FAILED: a notice came too early' }
Invoke-WebRequest -Method Post http://127.0.0.1:4004/test/live | Out-Null
Start-Sleep 8
Save-Screen 'notice-started' | Out-Null
if (!(Test-Notice 'Ewa nadaje')) { throw 'FAILED: no notice about a new stream' }
Invoke-WebRequest -Method Post http://127.0.0.1:4004/test/live | Out-Null
Start-Sleep 13
Save-Screen 'notice-ended' | Out-Null
if (!(Test-Notice 'Koniec streamu')) { throw 'FAILED: no notice about the end' }
Write-Host 'Icon: both notices are in the list of Windows'
Assert-Running 'after the notices'
# Another start brings it back.
$second = Start-Process $App -PassThru
Start-Sleep 4
if (!$second.HasExited) { throw 'FAILED: the app is open twice' }
if (![Native]::IsWindowVisible($window)) { throw 'FAILED: the window did not come back' }
Open-Share
Save-Screen 'sharing' | Out-Null
Invoke-Click 606 485
Start-Sleep 3
Save-Screen 'stopped' | Out-Null
if (!(Select-String -Path $SiteLog -Pattern 'DELETE /api/streams/3' -Quiet)) { throw 'FAILED: the stream stayed on the list' }

$single = Start-Process $App '--stream=1', '--name=Test' -PassThru
Start-Sleep 9
if ($single.HasExited) { throw 'FAILED: the window for one stream closed' }
Save-Screen 'single' | Out-Null
$single.Kill()

# Waits until the site was asked for something this many times. The machine can be very slow.

# The menu of the icon ends the sharing of a hidden window.
# Another start puts it over the other windows.
Start-Process $App -Wait
Start-Sleep 2
if (!(Wait-Request 'DELETE /api/streams/3' 1 20)) { throw 'FAILED: the first sharing did not end' }
foreach ($try in 1..3) {
    Open-Share
    Save-Screen 'share-again' | Out-Null
    Invoke-Click 770 634
    if (Wait-Request 'POST /api/streams' 2 15) { break }
    if ($try -eq 3) { throw 'FAILED: the second sharing did not start' }
    [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
    Start-Sleep 2
}
Start-Sleep 3
$process.Refresh()
$process.CloseMainWindow() | Out-Null
Start-Sleep 2
Invoke-TrayMenu 2 3 'menu'
if (!(Wait-Request 'DELETE /api/streams/3' 2 20)) { throw 'FAILED: the icon did not end the sharing' }
# Not sharing, the app stays next to the clock too, until it is closed there.
Assert-Running 'after the sharing ended'
Assert-Icon

# How many pictures arrive in the last seconds, in the middle of all of them.
function Measure-Camera([string] $When, [int] $Seconds) {
    $lines = @(Get-Content $StreamLog).Count
    $process.Refresh()
    $before = $process.TotalProcessorTime
    Start-Sleep $Seconds
    $process.Refresh()
    $busy = [Math]::Round(($process.TotalProcessorTime - $before).TotalSeconds * 100 / $Seconds)
    $rates = @(Get-Content $StreamLog | Select-Object -Skip $lines | Select-String 'RECEIVED \d+x\d+ (\d+) fps' | ForEach-Object { [int] $_.Matches[0].Groups[1].Value } | Sort-Object)
    if (!$rates) { throw "FAILED: the picture of the camera does not arrive $When" }
    $rate = $rates[[Math]::Floor($rates.Count / 2)]
    Write-Host "RECEIVED from the camera ${When}: $rate fps, CPU: $busy % of one core"
    $rate
}

# A window that hangs does not answer. Writes down what each thread is doing.
function Assert-Answers([string] $When) {
    $answer = [IntPtr]::Zero
    if ([Native]::SendMessageTimeout($window, 0, [IntPtr]::Zero, [IntPtr]::Zero, 2, 5000, [ref] $answer) -ne [IntPtr]::Zero) { return }
    Write-Host "STACK of a window that does not answer"
    $debugger = "${env:ProgramFiles(x86)}\Windows Kits\10\Debuggers\x64\cdb.exe"
    if (Test-Path $debugger) { & $debugger -pv -p $process.Id -y "srv*$env:TEMP\symbols*https://msdl.microsoft.com/download/symbols" -c '~*k 40;q' | ForEach-Object { Write-Host "STACK $_" } }
    throw "FAILED: the app hangs $When"
}

# A camera, a few times, because it has to be let go each time. The machine has only the one of OBS, which shows a still picture.
foreach ($round in 1..3) {
    Start-Process $App -Wait
    Start-Sleep 2
    foreach ($try in 1..3) {
        Open-Share
        if ($round -eq 1 -or $try -gt 1) { Invoke-Click 412 180 }
        else { Invoke-Click 412 168 }
        Start-Sleep 5
        if ($round -le 2) { Save-Screen "camera-$round-$try" | Out-Null }
        # The button is lower when the machine has no microphone.
        Invoke-Click 757 646
        if (Wait-Request 'POST /api/streams' (2 + $round) 15) { break }
        if ($try -eq 3) { throw 'FAILED: the camera did not start' }
        [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
        Start-Sleep 2
    }
    if (!(Select-String -Path $SiteLog -Pattern 'SAVED {"name":"Kamera: Ola","stream_url":"[^"]*/app/camera-' -Quiet)) { throw 'FAILED: the camera is not on the list' }
    Start-Sleep 4
    if ($round -eq 1) {
        Save-Screen 'camera-live' | Out-Null
        Measure-Camera 'with the preview' 8 | Out-Null
    }
    Assert-Running 'with the camera on'
    # Nothing is drawn in a hidden window, so this is what the sending itself can do on a machine without a graphics card.
    Invoke-Click 470 597
    Start-Sleep 1
    $process.Refresh()
    $process.CloseMainWindow() | Out-Null
    Start-Sleep 3
    $rate = if ($round -eq 1) { Measure-Camera 'with the window hidden' 8 } else { Start-Sleep (Get-Random -Maximum 6); 30 }
    Write-Host "Round $round"
    Invoke-TrayMenu 2 3 'menu-camera'
    $ended = Wait-Request 'DELETE /api/streams/3' (2 + $round) 15
    Start-Sleep 2
    Assert-Answers "after the camera ended ($round)"
    if (!$ended) { Save-Screen 'failed' | Out-Null; throw 'FAILED: the camera did not end' }
    if ($rate -lt 20) { throw "FAILED: only $rate pictures per second from the camera" }
}
Start-Sleep 2

# The app starts with Windows from now on.
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$command = (Get-ItemProperty $run).SATR
if ($command -ne "`"$App`" --hidden") { throw "FAILED: Windows would start '$command'" }

# A game is seen also by a hidden app.
if (Select-String -Path $SiteLog -Pattern '^PLAYS' -Quiet) { throw 'FAILED: a game without a game' }
$game = Start-Process charmap -PassThru
if (!(Wait-Request 'PLAYS exe:charmap.exe Tablica' 1 30)) { throw 'FAILED: the game was not seen' }

function Get-Count([string] $Line) { @(Select-String -Path $SiteLog -Pattern "$Line ").Count }
function Assert-Priority([string] $Wanted) {
    $process.Refresh()
    if ("$($process.PriorityClass)" -ne $Wanted) { throw "FAILED: the priority is $($process.PriorityClass), not $Wanted" }
}
function Send-Hotkey {
    foreach ($key in 0x11, 0x12, 0x78) { [Native]::keybd_event($key, 0, 0, [IntPtr]::Zero) }
    foreach ($key in 0x78, 0x12, 0x11) { [Native]::keybd_event($key, 0, 2, [IntPtr]::Zero) }
}

# The hotkey starts and ends the sharing of a hidden app.
$started = Get-Count 'POST /api/streams'
$ended = Get-Count 'DELETE /api/streams/3'
Assert-Priority 'Normal'
Send-Hotkey
if (!(Wait-Request 'POST /api/streams' ($started + 1) 25)) { Save-Screen 'failed' | Out-Null; throw 'FAILED: the hotkey did not start the sharing' }
Start-Sleep 3
Assert-Priority 'AboveNormal'
# The icon is under the arrow, and red.
Invoke-Click 806 744
Start-Sleep 2
Save-Screen 'tray-live' | Out-Null
[System.Windows.Forms.SendKeys]::SendWait('{ESC}')
Send-Hotkey
if (!(Wait-Request 'DELETE /api/streams/3' ($ended + 1) 20)) { throw 'FAILED: the hotkey did not end the sharing' }
Start-Sleep 3
Assert-Priority 'Normal'

# So does a button of OpenDeck.
& node "$Tools\opendeck.js" "$(Split-Path $App)\opendeck\pl.wnryba.satr.sdPlugin\satr-opendeck.exe" | Tee-Object -Variable deckLog | ForEach-Object { Write-Host $_ }
if (!($deckLog -contains 'DECK PASSED') -or !($deckLog -contains 'DECK CLOSED')) { throw 'FAILED: the buttons do not follow the app' }
if ((Get-Count 'POST /api/streams') -ne $started + 2 -or !(Wait-Request 'DELETE /api/streams/3' ($ended + 2) 10)) { throw 'FAILED: the button did not start and end the sharing' }

Invoke-TrayMenu 3 3 'menu-idle'
if (!$process.WaitForExit(20000)) { throw 'FAILED: the app did not close' }

# With OpenDeck and HubDeck on the computer, the settings offer the buttons.
New-Item -ItemType Directory -Force "$env:APPDATA\opendeck", "$env:APPDATA\dev.hubdeck.app" | Out-Null

# Started by Windows, it stays hidden. Nobody sees the game before the person agrees.
Set-Content "$settings\shared_preferences.json" '{"flutter.token":"key","flutter.startsWithWindows":true,"flutter.seenVersion":"99.0.0"}' -Encoding ascii
$game.Kill()
$plays = Get-Count 'PLAYS exe:charmap.exe'
$process = Start-Process $App '--hidden' -PassThru
Start-Sleep 10
Assert-Running 'when Windows started it'
$game = Start-Process charmap -PassThru
Start-Sleep 15
if ($process.MainWindowHandle -ne [IntPtr]::Zero) { throw 'FAILED: the window is not hidden' }
if ((Get-Count 'PLAYS exe:charmap.exe') -ne $plays) { throw 'FAILED: the game was shown without a consent' }
if (!(Test-Notice 'Grasz w Tablica')) { Save-Screen 'failed' | Out-Null; throw 'FAILED: the app did not ask about the game' }
Start-Process $App -Wait
Start-Sleep 3
Save-Screen 'consent' | Out-Null
[System.Windows.Forms.SendKeys]::SendWait('{TAB}{TAB}{ENTER}')
if (!(Wait-Request 'PLAYS exe:charmap.exe' ($plays + 1) 25)) { Save-Screen 'failed' | Out-Null; throw 'FAILED: the game is not shown after the consent' }
$process.Refresh()
[Native]::MoveWindow($process.MainWindowHandle, 0, 0, 1024, 740, $true) | Out-Null
Start-Sleep 2
Invoke-Click 832 58
Start-Sleep 2
Save-Screen 'online' | Out-Null
[System.Windows.Forms.SendKeys]::SendWait('{ESC}')
Start-Sleep 1
Invoke-Click 980 58
Start-Sleep 2
Save-Screen 'account' | Out-Null
Invoke-Click 500 620
Start-Sleep 3
Save-Screen 'settings' | Out-Null
[Native]::SetCursorPos(500, 500) | Out-Null
foreach ($i in 1..20) { [Native]::mouse_event(0x800, 0, 0, 4294967056, [IntPtr]::Zero) }
Start-Sleep 2
Save-Screen 'settings-end' | Out-Null
$game.Kill()
$process.Kill()
$process.WaitForExit()

# A new version is offered at the start. The app starts the file and closes.
Invoke-WebRequest -Method Post http://127.0.0.1:4004/test/offer | Out-Null
$process = Start-Process $App -PassThru
Start-Sleep 9
$process.Refresh()
[Native]::SetForegroundWindow($process.MainWindowHandle) | Out-Null
Save-Screen 'update' | Out-Null
[System.Windows.Forms.SendKeys]::SendWait('{TAB}')
[System.Windows.Forms.SendKeys]::SendWait('{TAB}')
[System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
if (!$process.WaitForExit(15000)) { Save-Screen 'failed' | Out-Null; throw 'FAILED: the app did not close for the update' }
Start-Sleep 2
$mark = Get-Content $UpdateMark
Write-Host "Installer started with: $mark"
if ($mark -ne '/SILENT /RELAUNCH=1') { throw 'FAILED: the installer was not started as it should be' }
Write-Host 'PASSED'
