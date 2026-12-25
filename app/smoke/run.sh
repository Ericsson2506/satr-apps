#!/usr/bin/env bash
# Opens a stream and the TV scanner on an Android emulator and checks that both keep working.
set -u
app=pl.wnryba.satr

# Screenshots go to the log as small base64 pictures.
shot() {
    adb exec-out screencap -p > "$1.png"
    ffmpeg -loglevel error -y -i "$1.png" -vf scale=360:-1 -q:v 6 "$1.jpg" && echo "SCREEN $1 $(base64 -w0 "$1.jpg")"
}

# Taps the element with the given text, waiting for it to appear.
tap() {
    for _ in $(seq 15); do
        adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
        point=$(adb shell cat /sdcard/ui.xml | python3 -c '
import re, sys
for node in re.findall(r"<node [^>]*>", sys.stdin.read()):
    if sys.argv[1] in node:
        a, b, c, d = map(int, re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node).groups())
        print((a + c) // 2, (b + d) // 2)
        break' "$1")
        if [ -n "$point" ]; then
            echo "tap $1 at $point"
            adb shell input tap $point
            return 0
        fi
        sleep 1
    done
    echo "not found: $1"
    return 1
}

fail() {
    echo "FAILED: $1"
    shot failed
    adb logcat -d -b crash
    adb logcat -d | grep -iE "$app|flutter|webrtc|audioswitch|AndroidRuntime|libc  |DEBUG" | tail -120
    exit 1
}

adb install -r app-release.apk
# The tip about full screen would cover the app.
adb shell settings put secure immersive_mode_confirmations confirmed
adb logcat -c
adb shell am start -W -n "$app/.MainActivity"
tap 'Otwórz stronę logowania' || fail 'no login page'
sleep 5
adb shell am start -n "$app/.MainActivity"
tap 'Ola' || fail 'no list of streams'
process=$(adb shell pidof "$app")
sleep 12
[ "$(adb shell pidof "$app")" = "$process" ] || fail 'the app closed after opening a stream'
shot playing
sleep 2
adb exec-out screencap -p > later.png
cmp -s playing.png later.png && fail 'the picture does not move'
adb shell input keyevent KEYCODE_HOME
sleep 2
adb shell am start -n "$app/.MainActivity"
sleep 8
[ "$(adb shell pidof "$app")" = "$process" ] || fail 'the app closed after coming back to it'
shot resumed
adb shell input keyevent KEYCODE_BACK
adb shell pm grant "$app" android.permission.CAMERA
tap 'Konto' || fail 'no way back to the list'
tap 'Zaloguj telewizor' || fail 'no scanner in the account menu'
sleep 6
[ "$(adb shell pidof "$app")" = "$process" ] || fail 'the app closed after opening the scanner'
shot scanner
echo PASSED
