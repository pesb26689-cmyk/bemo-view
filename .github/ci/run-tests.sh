#!/usr/bin/env bash
# Bemo View CI: install the built APK on a fresh emulator, open real test files,
# capture screenshots and logcat for each case. Nothing here modifies the app.
set -u
PKG=app.gyrolet.mpvrx
mkdir -p shots logs
adb wait-for-device
adb shell settings put global stay_on_while_plugged_in 3 >/dev/null 2>&1 || true

shot() { adb exec-out screencap -p > "shots/$1.png" 2>/dev/null; echo "shot $1"; }

tap_text() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > logs/ui.xml 2>/dev/null
  local coords
  coords=$(python3 - "$1" <<'PY'
import re,sys
needle=sys.argv[1].lower()
try:
    xml=open('logs/ui.xml',encoding='utf-8',errors='ignore').read()
except Exception:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', xml):
    tag=m.group(0)
    attrs=dict(re.findall(r'([\w-]+)="([^"]*)"', tag))
    label=(attrs.get('text','')+' '+attrs.get('content-desc','')).lower()
    if needle in label:
        b=re.findall(r'\d+', attrs.get('bounds','0,0,0,0'))
        if len(b)==4:
            print((int(b[0])+int(b[2]))//2, (int(b[1])+int(b[3]))//2)
            break
PY
)
  if [ -n "${coords:-}" ]; then adb shell input tap $coords; echo "tapped '$1' at $coords"; else echo "not found: $1"; fi
}

# local HTTP server so HLS/DASH can be tested over the network (10.0.2.2 = host)
( cd media && nohup python3 -m http.server 8000 > ../logs/http.log 2>&1 & )
sleep 2

APK=$(ls out/*.apk | head -1)
echo "installing $APK"
adb install -r -g "$APK" > logs/install.txt 2>&1 || adb install -r "$APK" >> logs/install.txt 2>&1
adb shell appops set $PKG MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1 || true
adb shell pm grant $PKG android.permission.READ_EXTERNAL_STORAGE >/dev/null 2>&1 || true
adb shell mkdir -p /sdcard/Download/bemotest
for f in media/*; do adb push "$f" /sdcard/Download/bemotest/ >/dev/null 2>&1; done
adb shell ls /sdcard/Download/bemotest > logs/pushed.txt 2>&1

# 1. app launch / library
adb shell am start -n $PKG/.MainActivity >/dev/null 2>&1
sleep 20
shot 01-home
adb logcat -d > logs/logcat-home.txt 2>/dev/null || true

# 2. settings
tap_text "settings" || true
sleep 6
shot 02-settings
tap_text "إعدادات" || true
sleep 4
shot 02b-settings-ar
adb shell input keyevent 4 >/dev/null 2>&1

# 3. playback cases
play() {
  local name="$1" uri="$2" mime="$3"
  adb shell am force-stop $PKG >/dev/null 2>&1
  sleep 2
  adb shell am start -a android.intent.action.VIEW -d "$uri" -t "$mime" > "logs/start-$name.txt" 2>&1
  sleep 18
  shot "play-$name"
  adb logcat -d > "logs/logcat-$name.txt" 2>/dev/null || true
}

play mp4_h264 "file:///sdcard/Download/bemotest/h264.mp4" "video/mp4"
play mkv_h265 "file:///sdcard/Download/bemotest/h265.mkv" "video/x-matroska"
play avi "file:///sdcard/Download/bemotest/legacy.avi" "video/x-msvideo"
play mp3 "file:///sdcard/Download/bemotest/audio.mp3" "audio/mpeg"
play flac "file:///sdcard/Download/bemotest/audio.flac" "audio/flac"
play hls "http://10.0.2.2:8000/hls.m3u8" "application/x-mpegURL"

# 4. subtitles: sidecar files next to the video, then the subtitle file itself
adb shell am force-stop $PKG >/dev/null 2>&1
adb shell am start -a android.intent.action.VIEW -d "file:///sdcard/Download/bemotest/h264.mp4" -t "video/mp4" >/dev/null 2>&1
sleep 15
tap_text "subtitle" || true
sleep 5
shot 03-subtitles-menu
adb shell input keyevent 4 >/dev/null 2>&1
sleep 2
shot 04-playing-with-subtitles
adb logcat -d > logs/logcat-subtitles.txt 2>/dev/null || true

echo "=== done"
ls -la shots logs
