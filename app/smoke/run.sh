#!/usr/bin/env bash
# Opens a stream and the TV scanner on an Android emulator, shares the screen and the camera, and updates the app.
set -u
app=pl.wnryba.satr

# The connection to a busy emulator can break for a moment, which says nothing about the app.
adb() {
    timeout 60 "$(type -P adb)" wait-for-device < /dev/null
    command adb "$@"
}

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

# The process of the app.
running() {
    adb shell pidof "$app"
}

fail() {
    echo "FAILED: $1"
    shot failed
    adb logcat -d -b crash
    adb logcat -d | grep -iE "$app|flutter|webrtc|audioswitch|AndroidRuntime|libc  |DEBUG" | tail -120
    exit 1
}

# The names are in the log of the server standing in for the site.
requests() { grep -c "$1" site.log; }

adb install -r app-release.apk
# The tip about full screen would cover the app.
adb shell settings put secure immersive_mode_confirmations confirmed
# As long as real phones are, and not a multiple of 16.
adb shell wm size 540x1194
adb shell wm density 240
for permission in RECORD_AUDIO POST_NOTIFICATIONS; do adb shell pm grant "$app" "android.permission.$permission" 2> /dev/null; done
# As if the person agreed that the app may work in the background.
adb shell dumpsys deviceidle whitelist "+$app"
# On a slow emulator its own programs stop answering, and the messages about it would cover the app.
adb shell settings put global hide_error_dialogs 1
adb logcat -c
adb shell am start -W -n "$app/.MainActivity"
tap 'Otwórz stronę logowania' || fail 'no login page'
sleep 5
adb shell am start -n "$app/.MainActivity"
# On a slow machine the browser can open after that and cover the app.
# It may also have had no network yet, and then the login starts again.
again() {
    adb shell am start -n "$app/.MainActivity"
    tap 'Włącz powiadomienia' && return
    tap 'Otwórz stronę logowania' || return 1
    sleep 5
    adb shell am start -n "$app/.MainActivity"
    tap 'Włącz powiadomienia'
}
tap 'Włącz powiadomienia' || again || fail 'the app does not ask about notices'
tap 'Ola' || fail 'no list of streams'
process=$(running)
sleep 12
[ "$(running)" = "$process" ] || fail 'the app closed after opening a stream'
shot playing
sleep 2
adb exec-out screencap -p > later.png
cmp -s playing.png later.png && fail 'the picture does not move'

# Leaving the app moves the stream to a small window, without connecting again.
# wait_for <seconds> <command...>
wait_for() { local end=$((SECONDS + $1)); shift; until "$@"; do [ $SECONDS -ge $end ] && return 1; sleep 1; done; }
small() { adb shell dumpsys activity activities | grep -qiE 'windowingMode=pinned|mode=pinned'; }
large() { ! small; }
connections=$(requests 'POST /api/ome/token ')
adb shell input keyevent KEYCODE_HOME
wait_for 10 small || fail 'the stream did not move to a small window'
sleep 7
shot small
sleep 2
adb exec-out screencap -p > later.png
cmp -s small.png later.png && fail 'the picture in the small window does not move'
[ "$(requests 'POST /api/ome/token ')" = "$connections" ] || fail 'the small window connected again'
# A locked phone plays nothing. The small window goes on after that.
adb shell input keyevent KEYCODE_SLEEP
sleep 5
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
reconnected() { [ "$(requests 'POST /api/ome/token ')" -gt "$connections" ]; }
wait_for 20 reconnected || fail 'the stream did not come back after the phone was locked'
sleep 5
shot unlocked
adb shell am start -n "$app/.MainActivity"
wait_for 10 large || fail 'the stream stayed in the small window'
sleep 5
[ "$(running)" = "$process" ] || fail 'the app closed after coming back to it'
shot resumed
# The button in the corner. The controls hide by themselves after 4 seconds, and the first tap shows them.
for _ in 1 2 3; do
    sleep 5
    adb shell input tap 270 800
    sleep 1
    adb shell input tap 498 42
    wait_for 5 small && break
done
small || fail 'the button does not open the small window'
# Coming back in the middle of the animation confuses Android 15, which then draws the app in the place of the small window.
sleep 4
shot button
adb shell am start -n "$app/.MainActivity"
wait_for 10 large || fail 'the stream stayed in the small window after the button'
sleep 4
shot returned
adb shell input keyevent KEYCODE_BACK
adb shell pm grant "$app" android.permission.CAMERA
tap 'Konto' || fail 'no way back to the list'
tap 'Zaloguj telewizor' || fail 'no scanner in the account menu'
sleep 6
[ "$(running)" = "$process" ] || fail 'the app closed after opening the scanner'
shot scanner
adb shell input keyevent KEYCODE_BACK

# The log goes to the downloads of the phone, without addresses.
tap 'Konto' || fail 'no account menu after the scanner'
tap 'Pobierz logi' || fail 'no log in the account menu'
saved() { adb shell 'cat /sdcard/Download/satr-logi-*.txt' > saved-log.txt 2> /dev/null && [ -s saved-log.txt ]; }
wait_for 20 saved || fail 'the log was not saved'
shot log
grep -m3 'picture after' saved-log.txt || fail 'the log does not say when the picture came'
grep -m1 'framesDecoded=' saved-log.txt || fail 'the log does not describe the picture'
grep -q '=== Android' saved-log.txt || fail 'the log has no messages of Android'
grep -nE '10\.0\.2\.[0-9]+|wss?://' saved-log.txt && fail 'the log has addresses'

tap 'Udostępnij ekran' || fail 'no button for sharing'
sleep 2
shot share
tap 'content-desc="Udostępnij"' || fail 'no way to start sharing'
tap 'android:id/button1' || fail 'Android did not ask for consent'
sleep 10
[ "$(running)" = "$process" ] || fail 'the app closed after sharing the screen'
[ "$(requests 'POST /api/streams ')" = 1 ] || fail 'the shared screen is not on the list'
adb logcat -d | grep 'Sharing the screen: 528x1184 of 540x1194' || fail 'the picture was not fitted to the encoder'
# A slow emulator can take long to open the sound.
for _ in $(seq 15); do adb logcat -d | grep -q 'Sharing the sound' && break; sleep 2; done
adb logcat -d | grep -m1 'Sharing the sound' || fail 'the sound of other apps is not read'
tap 'Udostępniasz ekran' || fail 'the app does not show that it shares'
sleep 3
shot sharing
adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
adb shell cat /sdcard/ui.xml | grep -oE '[1-9][0-9]*×[0-9]+, [1-9][0-9]* kl[^&"]*' || fail 'the app does not know what it sends'
# Another app is on the screen, and the sharing goes on. Whether its sound arrives is only reported: some images have no browser.
adb shell 'echo "chrome --disable-fre --no-default-browser-check --no-first-run --autoplay-policy=no-user-gesture-required" > /data/local/tmp/chrome-command-line'
adb shell am set-debug-app --persistent com.android.chrome
adb shell am start -a android.intent.action.VIEW -d http://10.0.2.2:4004/test/sound > /dev/null 2>&1
sleep 12
shot other
adb logcat -d | grep -m1 'Other apps can be heard' || echo 'No sound from another app'
[ "$(running)" = "$process" ] || fail 'the app closed while sharing another one'
[ "$(requests 'DELETE /api/streams/3 ')" = 0 ] || fail 'the sharing ended with another app on the screen'
adb shell cmd statusbar expand-notifications
sleep 2
shot notification
if ! tap 'Zakończ udostępnianie'; then
    echo 'The notification shows no button'
    adb shell cmd statusbar collapse
    adb shell am start -n "$app/.MainActivity"
    tap 'Zakończ udostępnianie' || fail 'no way to end the sharing'
fi
sleep 5
adb shell cmd statusbar collapse
[ "$(requests 'DELETE /api/streams/3 ')" = 1 ] || fail 'the shared screen stayed on the list'
adb shell dumpsys activity services "$app" | grep -q ShareService && fail 'the notification stayed'

# The camera, also after switching it and behind other apps. Without new pictures the app ends the stream by itself after 8 seconds.
adb shell cmd statusbar collapse
adb shell am start -n "$app/.MainActivity"
tap 'Udostępnij ekran' || fail 'no button for sharing after the first time'
tap 'Kamera' || fail 'the camera cannot be chosen'
for _ in $(seq 6); do
    sleep 3
    tap 'Zacznij stream' || fail 'the camera does not open'
    sleep 6
    [ "$(requests 'POST /api/streams ')" = 2 ] && break
done
shot camera
grep -q 'SAVED {"name":"Kamera: Ola","stream_url":"[^"]*/app/camera-' site.log || fail 'the camera is not on the list'
sends() {
    adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
    adb shell cat /sdcard/ui.xml | grep -oE '[1-9][0-9]*×[0-9]+, [1-9][0-9]* kl[^&"]*'
}
sends || fail 'the camera sends no picture'
adb logcat -d | grep -m1 'The microphone is in use' || fail 'the microphone was not given back'
adb shell dumpsys audio | grep -iE "rec (start|update).*$app" | tail -2
tap 'Przełącz kamerę' || fail 'the camera cannot be switched'
sleep 5
shot flipped
sends || fail 'no picture after switching the camera'
adb shell input keyevent KEYCODE_HOME
sleep 16
[ "$(running)" = "$process" ] || fail 'the app closed with the camera on'
[ "$(requests 'DELETE /api/streams/3 ')" = 1 ] || fail 'the camera stopped behind another app'
adb shell am start -n "$app/.MainActivity"
# On a slow emulator the connection can break. Then the app connects again, which takes a moment.
again=$(requests 'PUT /api/streams/3 ')
if [ "$again" != 0 ]; then
    echo "The camera connected again $again times"
    adb logcat -d | grep -E 'onConnectionChange|input_fps|Camera|flutter *:|SATR *:|freez|lowmem' | cut -c1-220 | tail -60
fi
wait_for 20 sends || fail 'the camera sends nothing after coming back'
tap 'Zakończ udostępnianie' || fail 'no way to end the camera'
sleep 4
[ "$(requests 'DELETE /api/streams/3 ')" = 2 ] || fail 'the camera stayed on the list'
adb shell dumpsys activity services "$app" | grep -q ShareService && fail 'the notification of the camera stayed'

# Notices about streams, with the app swiped away and the phone asleep.
notices() { adb shell dumpsys notification --noredact | grep -c "android.title=String ($1)"; }
watches() { adb shell dumpsys activity services "$app" | grep -q NoticeService; }
told() { [ "$(notices "$1")" -gt 0 ]; }
watches || fail 'nothing waits for streams'
adb shell input keyevent KEYCODE_BACK
adb shell input keyevent KEYCODE_HOME
adb shell am stack list 2> /dev/null | grep "$app" | grep -oE 'taskId=[0-9]+' | cut -d= -f2 | sort -u | while read -r task; do adb shell am stack remove "$task" < /dev/null; done
adb shell input keyevent KEYCODE_SLEEP
sleep 3
watches || fail 'closing the app ended the waiting for streams'
[ "$(notices 'Ewa nadaje na żywo')" = 0 ] || fail 'a notice came too early'
curl -s -X POST http://127.0.0.1:4004/test/live > /dev/null
wait_for 20 told 'Ewa nadaje na żywo' || fail 'no notice about a new stream'
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
sleep 2
adb shell cmd statusbar expand-notifications
sleep 2
shot started
playbacks=$(requests 'POST /api/ome/token ')
tap 'Ewa nadaje na żywo' || fail 'the notice is not visible'
plays() { [ "$(requests 'POST /api/ome/token ')" -gt "$playbacks" ]; }
wait_for 25 plays || fail 'the notice does not open the stream'
sleep 4
shot opened
adb shell input keyevent KEYCODE_HOME
curl -s -X POST http://127.0.0.1:4004/test/live > /dev/null
wait_for 40 told 'Koniec streamu' || fail 'no notice about the end'
[ "$(notices 'Ewa nadaje na żywo')" = 0 ] || fail 'the notice about the start stayed'

# The offered version is the same file, which Android installs again.
adb shell appops set "$app" REQUEST_INSTALL_PACKAGES allow
installed() { adb shell dumpsys package "$app" | grep -m1 lastUpdateTime; }
before=$(installed)
curl -s -X POST http://127.0.0.1:4004/test/offer > /dev/null
adb shell am force-stop "$app"
adb shell am start -W -n "$app/.MainActivity"
tap 'Aktualizuj' || fail 'the app does not ask about the new version'
sleep 12
shot update
tap 'android:id/button1' || fail 'Android did not ask about the new version'
for _ in $(seq 20); do sleep 2; [ "$(installed)" != "$before" ] && break; done
[ "$(installed)" != "$before" ] || fail 'the new version was not installed'
wait_for 30 watches || fail 'after the update nothing waits for streams'
echo PASSED
