#!/usr/bin/env bash
# Bemo View CI: video-player checks on a fresh emulator.
# Installs the built APK, plays real video files, and captures a screenshot + logcat
# for every step: first frame, controls, seek, subtitles (srt + ass), playlist next,
# gestures, rotation. Does not modify the app.
set -u
PKG=com.bemoview.app.debug
mkdir -p shots logs media
step() { echo "=== $(date -u +%H:%M:%S) $*"; }
shot() { timeout 90 adb exec-out screencap -p > "shots/$1.png" 2>/dev/null; echo "shot $1 ($(stat -c%s "shots/$1.png" 2>/dev/null) bytes)"; }
anr_check() {
  timeout 60 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  timeout 30 adb pull /sdcard/ui.xml "logs/ui-$1.xml" >/dev/null 2>&1 || true
  if grep -qi "responding" "logs/ui-$1.xml" 2>/dev/null; then echo "ANR dialog present at $1"; return 0; fi
  return 1
}
tap_xy() { timeout 30 adb shell input tap "$1" "$2" >/dev/null 2>&1 || true; }
swipe() { timeout 30 adb shell input swipe "$1" "$2" "$3" "$4" "${5:-300}" >/dev/null 2>&1 || true; }
tap_label() { # $1 = text or content-desc to look for, $2 = dump name
  timeout 90 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  timeout 30 adb pull /sdcard/ui.xml "logs/ui-$2.xml" >/dev/null 2>&1 || true
  local xy
  xy=$(python3 - "$1" "logs/ui-$2.xml" <<'PYEOF'
import re, sys
import xml.etree.ElementTree as ET

label, path = sys.argv[1], sys.argv[2]
try:
    root = ET.parse(path).getroot()
except Exception:
    print('')
    raise SystemExit

parent = {}
for p in root.iter():
    for c in list(p):
        parent[c] = p


def center(node):
    m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', node.get('bounds') or '')
    if not m:
        return None
    x1, y1, x2, y2 = map(int, m.groups())
    if x2 <= x1 or y2 <= y1:
        return None
    return (x1 + x2) // 2, (y1 + y2) // 2


best = None
for node in root.iter('node'):
    vals = [node.get('text') or '', node.get('content-desc') or '']
    exact = any(v.strip() == label for v in vals)
    loose = any(label in v for v in vals)
    if not (exact or loose):
        continue
    # Tap the row, not the label inside it: walk up to the nearest clickable ancestor.
    # A settings section header carries the same text as the row below it, so tapping the
    # text node itself lands on the header and nothing happens.
    target, hops = node, 0
    while target is not None and target.get('clickable') != 'true' and hops < 6:
        target = parent.get(target)
        hops += 1
    if target is None or target.get('clickable') != 'true':
        target = node
    c = center(target)
    if c is None:
        continue
    score = (4 if exact else 0) + (3 if target.get('clickable') == 'true' else 0)
    if best is None or score > best[0]:
        best = (score, "%d %d" % c)

print(best[1] if best else '')
PYEOF
)
  if [ -n "$xy" ]; then echo "tap '$1' at $xy"; tap_xy $xy; return 0; else echo "label '$1' not found"; return 1; fi
}
have_text() { # $1 = pattern, $2 = dump name; true when the dump contains it
  timeout 90 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  timeout 30 adb pull /sdcard/ui.xml "logs/ui-$2.xml" >/dev/null 2>&1 || true
  grep -q "$1" "logs/ui-$2.xml" 2>/dev/null
}
open_settings() { # get to the settings list, retrying once if the gear tap missed
  tap_any settings-open "الإعدادات" "Settings"
  sleep 8
  if have_text 'البحث في\|Search settings' settings-open-check; then return 0; fi
  echo "settings list not on screen - retrying"
  tap_any settings-open2 "الإعدادات" "Settings"
  sleep 8
  have_text 'البحث في\|Search settings' settings-open-check2
}
tap_any() { # $1 = dump name, remaining args = candidate labels (any language); first hit wins
  local name=$1; shift
  local l
  for l in "$@"; do
    if tap_label "$l" "$name"; then return 0; fi
  done
  echo "none of the labels found for $name"
  return 1
}
dismiss_dialogs() { # clear a system ANR/crash dialog that would swallow the next tap
  timeout 60 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  timeout 30 adb pull /sdcard/ui.xml logs/ui-dialog-check.xml >/dev/null 2>&1 || true
  if grep -qi 'responding' logs/ui-dialog-check.xml 2>/dev/null; then
    echo "system dialog on screen - dismissing"
    tap_label "Wait" dialog-wait || tap_label "انتظار" dialog-wait || true
    sleep 2
    timeout 30 adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
    sleep 2
  fi
}
front() { timeout 30 adb shell dumpsys activity activities 2>/dev/null | grep -m1 -oE 'mResumedActivity[^}]*' ; }
session() { timeout 30 adb shell dumpsys media_session 2>/dev/null | grep -m2 -E 'state=PlaybackState|metadata:' ; }

step "prepare media"
if ! command -v ffmpeg >/dev/null 2>&1; then sudo apt-get update -qq && sudo apt-get install -y -qq ffmpeg; fi
ffmpeg -y -loglevel error -f lavfi -i "testsrc2=size=1280x720:rate=30" -f lavfi -i "sine=frequency=440:sample_rate=48000" -t 120 -c:v libx264 -profile:v high -pix_fmt yuv420p -c:a aac media/clip1.mp4
ffmpeg -y -loglevel error -f lavfi -i "testsrc2=size=1280x720:rate=30" -f lavfi -i "sine=frequency=660:sample_rate=48000" -t 90 -c:v libx264 -pix_fmt yuv420p -c:a aac media/clip2.mp4
ffmpeg -y -loglevel error -f lavfi -i "testsrc2=size=1280x720:rate=30" -f lavfi -i "sine=frequency=880:sample_rate=48000" -t 90 -c:v libx264 -pix_fmt yuv420p -c:a aac media/clip3.mp4
ffmpeg -y -loglevel error -f lavfi -i "testsrc2=size=1280x720:rate=30" -f lavfi -i "sine=frequency=440:sample_rate=48000" -t 120 -c:v libx265 -tag:v hvc1 -c:a aac media/primary.mkv
ffmpeg -y -loglevel error -f lavfi -i "testsrc2=size=1280x720:rate=30" -f lavfi -i "sine=frequency=440:sample_rate=48000" -t 90 -c:v mpeg4 -c:a libmp3lame media/clip_legacy.avi
printf '1\n00:00:01,000 --> 00:00:29,000\nBEMO VIEW SRT SUBTITLE LINE\n\n2\n00:00:05,000 --> 00:00:10,000\nSecond SRT line\n' > media/clip1.srt
printf '[Script Info]\nScriptType: v4.00+\nPlayResX: 1280\nPlayResY: 720\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: Default,DejaVu Sans,54,&H0000FFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,3,0,2,10,10,40,1\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:01.00,0:01:50.00,Default,,0,0,0,,BEMO VIEW ASS SUBTITLE LINE\n' > media/primary_hand.ass
FONT=$(fc-match -f "%{file}" "DejaVu Sans" 2>/dev/null || ls /usr/share/fonts/truetype/dejavu/DejaVuSans.ttf 2>/dev/null | head -1)
echo "font: $FONT"
ffmpeg -y -loglevel error -i media/primary.mkv -i media/primary_hand.ass -map 0 -map 1 -c copy -metadata:s:s:0 language=eng media/primary_embedded.mkv
ffmpeg -y -loglevel error -i media/primary_embedded.mkv -map 0:s:0 media/primary.ass
echo "--- sidecar ass head:"; head -5 media/primary.ass
if [ -n "$FONT" ] && [ -f "$FONT" ]; then cp "$FONT" media/subfont.ttf; ffmpeg -y -loglevel error -i media/primary_embedded.mkv -attach media/subfont.ttf -metadata:s:t mimetype=application/x-truetype-font media/primary_embedded_font.mkv; fi
ls -la media/*.mkv
ls -la media

step "wait for device"
timeout 300 adb wait-for-device || echo "wait-for-device timed out"
timeout 180 adb shell 'while [ -z "$(getprop sys.boot_completed)" ]; do sleep 2; done' || echo "boot not confirmed"
timeout 60 adb shell settings put global stay_on_while_plugged_in 3 >/dev/null 2>&1 || true
timeout 60 adb shell settings put secure immersive_mode_confirmations confirmed >/dev/null 2>&1 || true
timeout 60 adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1 || true
timeout 60 adb shell settings put system accelerometer_rotation 0 >/dev/null 2>&1 || true

INSTALLED=0
for APK in $(ls out/*x86_64*signed*.apk out/*x86_64*.apk out/*signed*.apk out/*universal*.apk out/*.apk 2>/dev/null | awk '!seen[$0]++'); do
  step "install $APK ($(stat -c%s "$APK") bytes)"
  if timeout 420 adb install -r -g -t --no-streaming "$APK" > "logs/install-$(basename "$APK").txt" 2>&1; then INSTALLED=1; break; fi
  tail -2 "logs/install-$(basename "$APK").txt"
done
if [ "$INSTALLED" != "1" ]; then step "INSTALL FAILED"; ls -la out; exit 1; fi
REL=$(adb shell pm list packages 2>/dev/null | tr -d '\r' | sed 's/^package://' | grep -x 'com.bemoview.app' || true)
DBG=$(adb shell pm list packages 2>/dev/null | tr -d '\r' | sed 's/^package://' | grep -x 'com.bemoview.app.debug' || true)
if [ -n "$REL" ]; then PKG=com.bemoview.app; elif [ -n "$DBG" ]; then PKG=com.bemoview.app.debug; fi
step "native library directory (downloader engine must exist as a file)"
timeout 30 adb shell "ls -l /data/app/*/$PKG*/lib/arm64/ 2>/dev/null | head -30" > logs/native-libs.txt 2>&1 || true
timeout 30 adb shell "ls /data/app/*/$PKG*/lib/arm64/libytdl.so 2>/dev/null" | tr -d '\r' | tee -a logs/native-libs.txt
if grep -q 'libytdl.so' logs/native-libs.txt; then
  echo "engine binary present on disk: yes"
else
  echo "engine binary present on disk: NO"
fi
step "installed package: $PKG"
timeout 30 adb shell appops set $PKG MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1 || true

timeout 60 adb shell mkdir -p /sdcard/Movies/bemoview
for f in media/*; do timeout 90 adb push "$f" /sdcard/Movies/bemoview/ >/dev/null 2>&1; done
timeout 30 adb shell ls /sdcard/Movies/bemoview > logs/pushed.txt 2>&1; cat logs/pushed.txt

step "launch app"
timeout 30 adb logcat -c >/dev/null 2>&1 || true
timeout 60 adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 > logs/start-home.txt 2>&1 || true
sleep 20
shot 01-home
if have_text 'مقاطع فيديو\|الإعدادات\|الرئيسية' fresh-launch-locale; then
  echo "arabic ui on fresh launch: yes"
else
  echo "arabic ui on fresh launch: no"
fi
front
timeout 60 adb logcat -d > logs/logcat-home.txt 2>/dev/null || true

PLAY="am start -W -a android.intent.action.VIEW -n $PKG/app.gyrolet.mpvrx.ui.player.PlayerActivity"

step "primary video (HEVC/MKV): first frame"
timeout 30 adb shell am force-stop $PKG >/dev/null 2>&1 || true
timeout 30 adb logcat -c >/dev/null 2>&1 || true
sleep 3
timeout 60 adb shell $PLAY -d "file:///sdcard/Movies/bemoview/primary.mkv" -t "video/x-matroska" > logs/start-primary.txt 2>&1 || true
sleep 10
shot 02-video-first-frame
front
session
timeout 60 adb logcat -d > logs/logcat-primary.txt 2>/dev/null || true
grep ' V mpv ' logs/logcat-primary.txt 2>/dev/null | sed 's/.*V mpv *: //' > logs/mpv-primary.txt || true
grep -m8 -E 'VO:|AO:|Track switched|error' logs/mpv-primary.txt || true

step "controls"
tap_xy 790 364
sleep 4
shot 03-video-controls
anr_check controls && true

step "seek forward"
swipe 1200 364 500 364 400
sleep 6
shot 04-video-seek
session

step "subtitles: open menu"
tap_xy 790 364
sleep 3
shot 05-controls-before-subs
tap_xy 1400 300
sleep 4
shot 06-subtitle-menu
anr_check subtitle-menu && true
tap_xy 790 620
sleep 4
shot 07-subtitles-srt

step "rotation to landscape"
timeout 30 adb shell settings put system user_rotation 1 >/dev/null 2>&1 || true
sleep 5
shot 08-rotated-landscape
timeout 30 adb shell settings put system user_rotation 0 >/dev/null 2>&1 || true
sleep 3

step "ASS subtitles embedded in the container"
timeout 30 adb shell am force-stop $PKG >/dev/null 2>&1 || true
sleep 3
timeout 60 adb shell $PLAY -d "file:///sdcard/Movies/bemoview/primary_embedded.mkv" -t "video/x-matroska" > logs/start-ass-embedded.txt 2>&1 || true
sleep 12
shot 17-ass-embedded
timeout 60 adb logcat -d > logs/logcat-ass-embedded.txt 2>/dev/null || true

step "ASS subtitles embedded in the container, with a font attached"
timeout 30 adb shell am force-stop $PKG >/dev/null 2>&1 || true
timeout 30 adb push media/primary_embedded_font.mkv /sdcard/Movies/bemoview/ >/dev/null 2>&1 || true
sleep 3
timeout 60 adb shell $PLAY -d "file:///sdcard/Movies/bemoview/primary_embedded_font.mkv" -t "video/x-matroska" > logs/start-ass-embedded-font.txt 2>&1 || true
sleep 12
shot 18-ass-embedded-font
timeout 60 adb logcat -d > logs/logcat-ass-embedded-font.txt 2>/dev/null || true

step "secondary video (h264 mp4)"
timeout 30 adb shell am force-stop $PKG >/dev/null 2>&1 || true
timeout 30 adb logcat -c >/dev/null 2>&1 || true
sleep 3
timeout 60 adb shell $PLAY -d "file:///sdcard/Movies/bemoview/clip1.mp4" -t "video/mp4" > logs/start-mp4.txt 2>&1 || true
sleep 10
shot 09-video-h264
front
timeout 60 adb logcat -d > logs/logcat-mp4.txt 2>/dev/null || true
grep ' V mpv ' logs/logcat-mp4.txt 2>/dev/null | sed 's/.*V mpv *: //' > logs/mpv-mp4.txt || true

step "legacy avi"
timeout 30 adb shell am force-stop $PKG >/dev/null 2>&1 || true
timeout 30 adb logcat -c >/dev/null 2>&1 || true
sleep 3
timeout 60 adb shell $PLAY -d "file:///sdcard/Movies/bemoview/clip_legacy.avi" -t "video/x-msvideo" > logs/start-avi.txt 2>&1 || true
sleep 10
shot 10-video-avi
front
timeout 60 adb logcat -d > logs/logcat-avi.txt 2>/dev/null || true
grep ' V mpv ' logs/logcat-avi.txt 2>/dev/null | sed 's/.*V mpv *: //' > logs/mpv-avi.txt || true

step "playlist next"
timeout 30 adb shell input keyevent KEYCODE_MEDIA_NEXT >/dev/null 2>&1 || true
sleep 8
shot 11-playlist-next
session

step "gestures brightness"
swipe 250 620 250 200 500
sleep 3
shot 12-gesture-brightness
step "gestures volume"
swipe 1300 620 1300 200 500
sleep 3
shot 13-gesture-volume
step "gestures seek"
swipe 1200 364 400 364 400
sleep 4
shot 14-gesture-seek

step "library"
timeout 60 adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 12
shot 15-library
anr_check library && true

step "settings"
tap_xy 1290 250
sleep 5
shot 16-settings

step "identity: fresh portrait launch"
timeout 30 adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1 || true
timeout 30 adb shell settings put system accelerometer_rotation 0 >/dev/null 2>&1 || true
timeout 30 adb shell settings put system user_rotation 0 >/dev/null 2>&1 || true
dismiss_dialogs
timeout 30 adb shell am force-stop $PKG >/dev/null 2>&1 || true
sleep 3
timeout 60 adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 15
dismiss_dialogs
shot 19-home
front

step "identity: settings, top of the list"
dismiss_dialogs
open_settings
sleep 2
shot 20-settings-top
anr_check settings-top && true

step "identity: appearance and theme"
tap_any appearance "المظهر" "Appearance"
sleep 8
if have_text 'البحث في\|Search settings' appearance-check; then
  echo "appearance did not open - retrying"
  tap_any appearance2 "المظهر" "Appearance"
  sleep 8
fi
shot 21-appearance
anr_check appearance && true
timeout 30 adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
sleep 5
if ! have_text 'البحث في\|Search settings' back-to-settings; then
  echo "not back on the settings list - reopening"
  open_settings
fi

step "identity: settings, bottom of the list"
for i in 1 2 3 4 5 6; do swipe 540 2000 540 900 300; sleep 1; done
sleep 3
shot 22-settings-bottom

step "identity: about screen"
dismiss_dialogs
tap_any about-entry "حول" "About"
sleep 8
if ! have_text 'تطوير بلال محمد\|Developed by Belal Mohamed' about-check; then
  echo "about not open yet - retrying on the row subtitle"
  tap_any about-retry "شكر وتقدير" "Thanks and credits" "التراخيص" "Licenses"
  sleep 7
  have_text 'تطوير بلال محمد\|Developed by Belal Mohamed' about-check2 || true
fi
shot 23-about
timeout 90 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
timeout 30 adb pull /sdcard/ui.xml logs/ui-about-check.xml >/dev/null 2>&1 || true
echo "about credit ar: $(grep -c 'تطوير بلال محمد' logs/ui-about-check.xml 2>/dev/null || echo 0) en: $(grep -c 'Developed by Belal Mohamed' logs/ui-about-check.xml 2>/dev/null || echo 0)"
echo "original developer name on about: $(grep -ci 'ritesh' logs/ui-about-check.xml 2>/dev/null || echo 0)  upstream repo link: $(grep -ci 'github.com/.*mpvrx' logs/ui-about-check.xml 2>/dev/null || echo 0)"
swipe 540 1900 540 1000 400
sleep 3
shot 24-about-scrolled

step "identity: updates section on About"
swipe 540 900 540 2000 400
sleep 3
shot 30-updates-section
tap_any update-check "البحث عن تحديثات الآن" "Check for updates now"
sleep 10
shot 31-update-check-latest
if have_text 'أحدث إصدار\|latest version' update-latest-check; then
  echo "already-latest state: yes"
else
  echo "already-latest state: no"
fi

step "identity: update prompt against the previous real release"
# No invented release: install the arm64/x86_64 APK of the previous versioned release, a genuine
# earlier build, and let its own launch check find this build. The prompt then carries the real
# release title and the real package line.
tap_label "إلغاء" close-update-sheet || tap_label "Cancel" close-update-sheet || true
timeout 30 adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
sleep 3
if [ -n "${GH_TOKEN:-}" ] && [ -n "${CI_BASE_CODE:-}" ]; then
  PREV=$((CI_BASE_CODE - 1))
  mkdir -p prev
  if gh release download "ci-$PREV" -D prev -p '*x86_64*' --clobber >/dev/null 2>&1; then
    PREVAPK=$(ls prev/*.apk 2>/dev/null | head -1)
    echo "installing previous release ci-$PREV: $PREVAPK ($(stat -c%s "$PREVAPK" 2>/dev/null) bytes)"
    if timeout 420 adb install -r -d -g --no-streaming "$PREVAPK" > logs/install-previous.txt 2>&1; then
      echo "previous release installed: $(adb shell dumpsys package $PKG | grep -m1 versionCode | tr -d '\r')"
      sleep 5
      timeout 30 adb shell am force-stop $PKG >/dev/null 2>&1 || true
      sleep 3
      timeout 60 adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
      sleep 35
      shot 32-update-available
      if have_text 'Update Available\|يتوفر تحديث' update-sheet-check; then
        echo "update prompt: yes"
      else
        echo "update prompt: no"
      fi
      timeout 60 adb logcat -d > logs/logcat-update-check.txt 2>/dev/null || true
      tap_any update-download "تنزيل وتثبيت" "Download and install"
      sleep 20
      shot 33-update-downloading
      sleep 30
      shot 34-update-install-state
      timeout 30 adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
      sleep 3
    else
      echo "previous release install failed"; tail -3 logs/install-previous.txt
    fi
  else
    echo "previous release ci-$PREV has no x86_64 asset"
  fi
fi

step "identity: installed icon and label"
timeout 60 adb shell am start -a android.settings.APPLICATION_DETAILS_SETTINGS -d package:$PKG >/dev/null 2>&1 || true
sleep 8
shot 26-app-info

step "identity: launcher icon"
timeout 30 adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
sleep 6
dismiss_dialogs
shot 27-launcher
timeout 30 adb shell input swipe 540 2280 540 600 400 >/dev/null 2>&1 || true
sleep 5
shot 28-app-drawer

step "done"
pkill -f "http.server" >/dev/null 2>&1 || true
ls -la shots logs
