#!/usr/bin/env bash
# Bemo View CI: install the built APK on a fresh emulator, open real test files,
# capture a screenshot and logcat for each case. Does not modify the app.
set -u
PKG=app.gyrolet.mpvrx
mkdir -p shots logs
step() { echo "=== $(date -u +%H:%M:%S) $*"; }

step "wait for device"
timeout 300 adb wait-for-device || echo "wait-for-device timed out"
timeout 120 adb shell 'while [ -z "$(getprop sys.boot_completed)" ]; do sleep 2; done' || echo "boot not confirmed"
timeout 60 adb shell settings put global stay_on_while_plugged_in 3 >/dev/null 2>&1 || true

shot() { timeout 90 adb exec-out screencap -p > "shots/$1.png" 2>/dev/null; echo "shot $1 ($(stat -c%s "shots/$1.png" 2>/dev/null) bytes)"; }

tap_text() {
  timeout 60 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  timeout 30 adb pull /sdcard/ui.xml logs/ui.xml >/dev/null 2>&1 || true
  local coords
  coords=$(python3 - "$1" <<'PY'
import re,sys
needle=sys.argv[1].lower()
try:
    xml=open('logs/ui.xml',encoding='utf-8',errors='ignore').read()
except Exception:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', xml):
    attrs=dict(re.findall(r'([\w-]+)="([^"]*)"', m.group(0)))
    label=(attrs.get('text','')+' '+attrs.get('content-desc','')).lower()
    if needle in label:
        b=re.findall(r'\d+', attrs.get('bounds','0,0,0,0'))
        if len(b)==4:
            print((int(b[0])+int(b[2]))//2, (int(b[1])+int(b[3]))//2); break
PY
)
  if [ -n "${coords:-}" ]; then timeout 30 adb shell input tap $coords; echo "tapped '$1' at $coords"; else echo "not found: $1"; fi
}

step "start http server for HLS"
( cd media && nohup python3 -m http.server 8000 > ../logs/http.log 2>&1 & )
sleep 2

APK=$(ls out/*.apk | head -1)
step "install $APK ($(stat -c%s "$APK") bytes)"
timeout 420 adb install -r -g -t --no-streaming "$APK" > logs/install.txt 2>&1 || timeout 420 adb install -r -g -t "$APK" >> logs/install.txt 2>&1
tail -3 logs/install.txt
timeout 30 adb shell appops set $PKG MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1 || true
timeout 30 adb shell pm grant $PKG android.permission.READ_EXTERNAL_STORAGE >/dev/null 2>&1 || true
timeout 30 adb shell pm grant $PKG android.permission.READ_MEDIA_VIDEO >/dev/null 2>&1 || true
timeout 60 adb shell mkdir -p /sdcard/Download/bemotest
for f in media/*; do timeout 60 adb push "$f" /sdcard/Download/bemotest/ >/dev/null 2>&1; done
timeout 30 adb shell ls /sdcard/Download/bemotest > logs/pushed.txt 2>&1; cat logs/pushed.txt

step "launch app"
timeout 60 adb shell am start -n $PKG/.MainActivity > logs/start-home.txt 2>&1 || true
sleep 25
shot 01-home
timeout 60 adb logcat -d > logs/logcat-home.txt 2>/dev/null || true

step "settings screen"
tap_text "settings"
sleep 6
shot 02-settings
timeout 30 adb shell input keyevent 4 >/dev/null 2>&1 || true
sleep 2

play() {
  local name="$1" uri="$2" mime="$3"
  step "play $name"
  timeout 30 adb shell am force-stop $PKG >/dev/null 2>&1 || true
  sleep 2
  timeout 60 adb shell am start -a android.intent.action.VIEW -d "$uri" -t "$mime" > "logs/start-$name.txt" 2>&1 || true
  sleep 20
  shot "play-$name"
  timeout 60 adb logcat -d > "logs/logcat-$name.txt" 2>/dev/null || true
}

play mp4_h264 "file:///sdcard/Download/bemotest/h264.mp4" "video/mp4"
play mkv_h265 "file:///sdcard/Download/bemotest/h265.mkv" "video/x-matroska"
play avi "file:///sdcard/Download/bemotest/legacy.avi" "video/x-msvideo"
play mp3 "file:///sdcard/Download/bemotest/audio.mp3" "audio/mpeg"
play flac "file:///sdcard/Download/bemotest/flac.flac" "audio/flac"
play hls "http://10.0.2.2:8000/hls.m3u8" "application/x-mpegURL"

step "subtitles"
timeout 30 adb shell am force-stop $PKG >/dev/null 2>&1 || true
timeout 60 adb shell am start -a android.intent.action.VIEW -d "file:///sdcard/Download/bemotest/h264.mp4" -t "video/mp4" >/dev/null 2>&1 || true
sleep 20
shot 03-playing-with-subtitles
tap_text "subtitle"
sleep 5
shot 04-subtitles-menu
timeout 60 adb logcat -d > logs/logcat-subtitles.txt 2>/dev/null || true

step "done"
ls -la shots logs
