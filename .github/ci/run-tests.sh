#!/usr/bin/env bash
# Bemo View CI: install the built APK on a fresh emulator, open real test files,
# capture a screenshot and logcat for each case. Does not modify the app.
set -u
PKG=${PKG:-app.gyrolet.mpvrx.debug}
mkdir -p shots logs
step() { echo "=== $(date -u +%H:%M:%S) $*"; }

step "prepare test media"
if ! command -v ffmpeg >/dev/null 2>&1; then
  sudo apt-get update -qq && sudo apt-get install -y -qq ffmpeg
fi
mkdir -p media
ffmpeg -y -loglevel error -f lavfi -i testsrc2=size=640x360:rate=25 -f lavfi -i sine=frequency=440:sample_rate=48000 -t 6 -c:v libx264 -pix_fmt yuv420p -c:a aac media/h264.mp4
ffmpeg -y -loglevel error -f lavfi -i testsrc2=size=640x360:rate=25 -f lavfi -i sine=frequency=440:sample_rate=48000 -t 6 -c:v libx265 -tag:v hvc1 -c:a aac media/h265.mkv
ffmpeg -y -loglevel error -f lavfi -i testsrc2=size=640x360:rate=25 -f lavfi -i sine=frequency=440:sample_rate=48000 -t 6 -c:v mpeg4 -c:a libmp3lame media/legacy.avi
ffmpeg -y -loglevel error -f lavfi -i sine=frequency=440:sample_rate=44100 -t 6 -c:a libmp3lame media/audio.mp3
ffmpeg -y -loglevel error -f lavfi -i sine=frequency=440:sample_rate=44100 -t 6 -c:a flac media/flac.flac
printf '1\n00:00:00,500 --> 00:00:04,000\nBemo View SRT subtitle test\n\n2\n00:00:04,200 --> 00:00:06,000\nSecond subtitle line\n' > media/h264.srt
printf '[Script Info]\nScriptType: v4.00+\nPlayResX: 640\nPlayResY: 360\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: Default,Arial,36,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,0,2,10,10,20,1\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:00.50,0:00:05.00,Default,,0,0,0,,ASS subtitle test line\n' > media/h264.ass
ffmpeg -y -loglevel error -i media/h264.mp4 -c copy -f hls -hls_time 2 -hls_list_size 0 media/hls.m3u8
ls -la media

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

INSTALLED=0
for APK in $(ls out/*release*-signed*.apk out/*signed*.apk out/*universal*.apk out/*x86_64*.apk out/*.apk 2>/dev/null | awk '!seen[$0]++'); do
  step "install $APK ($(stat -c%s "$APK") bytes)"
  if timeout 420 adb install -r -g -t --no-streaming "$APK" > "logs/install-$(basename "$APK").txt" 2>&1; then INSTALLED=1; break; fi
  tail -2 "logs/install-$(basename "$APK").txt"
done
if [ "$INSTALLED" != "1" ]; then step "INSTALL FAILED - no APK matched the emulator ABI"; ls -la out; exit 1; fi
REL=$(adb shell pm list packages 2>/dev/null | tr -d '\r' | sed 's/^package://' | grep -x 'app.gyrolet.mpvrx' || true)
DBG=$(adb shell pm list packages 2>/dev/null | tr -d '\r' | sed 's/^package://' | grep -x 'app.gyrolet.mpvrx.debug' || true)
if [ -n "$REL" ]; then PKG=app.gyrolet.mpvrx; elif [ -n "$DBG" ]; then PKG=app.gyrolet.mpvrx.debug; fi
step "installed package: $PKG"
timeout 30 adb shell appops set $PKG MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1 || true
timeout 30 adb shell pm grant $PKG android.permission.READ_EXTERNAL_STORAGE >/dev/null 2>&1 || true
timeout 30 adb shell pm grant $PKG android.permission.READ_MEDIA_VIDEO >/dev/null 2>&1 || true
timeout 60 adb shell mkdir -p /sdcard/Download/bemotest
for f in media/*; do timeout 60 adb push "$f" /sdcard/Download/bemotest/ >/dev/null 2>&1; done
timeout 30 adb shell ls /sdcard/Download/bemotest > logs/pushed.txt 2>&1; cat logs/pushed.txt

step "launch app"
sleep 15
timeout 60 adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 > logs/start-home.txt 2>&1 || true
sleep 25
timeout 60 adb shell dumpsys window > logs/window-home.txt 2>/dev/null || true
grep -m3 -i 'mCurrentFocus\|mFocusedApp' logs/window-home.txt || true
shot 01-home
timeout 60 adb logcat -d > logs/logcat-home.txt 2>/dev/null || true
grep -m5 -i 'FATAL\|AndroidRuntime' logs/logcat-home.txt || true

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
  timeout 30 adb logcat -c >/dev/null 2>&1 || true
  sleep 5
  timeout 60 adb shell am start -W -a android.intent.action.VIEW -d "$uri" -t "$mime" -n $PKG/app.gyrolet.mpvrx.ui.player.PlayerActivity > "logs/start-$name.txt" 2>&1 || true
  sleep 15
  timeout 30 adb shell input tap 364 700 >/dev/null 2>&1 || true
  sleep 4
  shot "play-$name"
  timeout 60 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  timeout 30 adb pull /sdcard/ui.xml logs/ui-$name.xml >/dev/null 2>&1 || true
  if grep -qi "responding" "logs/ui-$name.xml" 2>/dev/null; then
    echo "ANR dialog present for $name - tapping Wait"
    timeout 30 adb shell input tap 364 870 >/dev/null 2>&1 || true
    sleep 12
    shot "play-$name-after-wait"
  fi
  timeout 60 adb shell dumpsys activity activities > "logs/activity-$name.txt" 2>/dev/null || true
  grep -m2 -E 'mResumedActivity|topResumedActivity' "logs/activity-$name.txt" || true
  timeout 60 adb shell dumpsys media_session > "logs/session-$name.txt" 2>/dev/null || true
  grep -m4 -E 'state=PlaybackState|metadata:' "logs/session-$name.txt" || true
  timeout 60 adb logcat -d > "logs/logcat-$name.txt" 2>/dev/null || true
  grep ' V mpv ' "logs/logcat-$name.txt" 2>/dev/null | sed 's/.*V mpv *: //' > "logs/mpv-$name.txt" || true
  grep -m10 -E 'Opening|Track:|AO:|VO:|codec|error|failed|DR failed' "logs/mpv-$name.txt" || true
  timeout 60 adb logcat -d > "logs/logcat-$name.txt" 2>/dev/null || true
}

play mp4_h264 "file:///sdcard/Download/bemotest/h264.mp4" "video/mp4"
play mkv_h265 "file:///sdcard/Download/bemotest/h265.mkv" "video/x-matroska"
play avi "file:///sdcard/Download/bemotest/legacy.avi" "video/x-msvideo"
play mp3 "file:///sdcard/Download/bemotest/audio.mp3" "audio/mpeg"
play flac "file:///sdcard/Download/bemotest/flac.flac" "audio/flac"
play hls "http://10.0.2.2:8000/hls.m3u8" "video/mp4"

step "subtitles"
timeout 30 adb shell am force-stop $PKG >/dev/null 2>&1 || true
timeout 60 adb shell am start -a android.intent.action.VIEW -d "file:///sdcard/Download/bemotest/h264.mp4" -t "video/mp4" -n $PKG/app.gyrolet.mpvrx.ui.player.PlayerActivity >/dev/null 2>&1 || true
sleep 20
shot 03-playing-with-subtitles
tap_text "subtitle"
sleep 5
shot 04-subtitles-menu
timeout 60 adb logcat -d > logs/logcat-subtitles.txt 2>/dev/null || true

step "done"
pkill -f "http.server" >/dev/null 2>&1 || true
ls -la shots logs
