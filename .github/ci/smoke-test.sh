#!/usr/bin/env bash
# Smoke check on a fresh emulator: the published APK installs and the app launches.
# Used on an older API level than the full pass, so an install regression shows up early.
set -u
mkdir -p shots logs
step() { echo "=== $(date -u +%H:%M:%S) $*"; }
shot() { timeout 90 adb exec-out screencap -p > "shots/$1.png" 2>/dev/null; echo "shot $1 ($(stat -c%s "shots/$1.png" 2>/dev/null) bytes)"; }

step "wait for device"
timeout 300 adb wait-for-device || echo "wait-for-device timed out"
timeout 180 adb shell 'while [ -z "$(getprop sys.boot_completed)" ]; do sleep 2; done' || echo "boot not confirmed"
echo "android release: $(adb shell getprop ro.build.version.release | tr -d '\r') sdk: $(adb shell getprop ro.build.version.sdk | tr -d '\r')"
echo "device abilist: $(adb shell getprop ro.product.cpu.abilist | tr -d '\r')"

APK=$(ls out/*universal*.apk 2>/dev/null | head -1)
if [ -z "$APK" ]; then APK=$(ls out/*.apk 2>/dev/null | head -1); fi
step "install $APK ($(stat -c%s "$APK") bytes)"
if ! timeout 420 adb install -r -g --no-streaming "$APK" > "logs/install-smoke.txt" 2>&1; then
  echo "INSTALL FAILED"
  cat logs/install-smoke.txt
  exit 1
fi
echo "installed: $(adb shell pm list packages 2>/dev/null | tr -d '\r' | grep -x 'package:app.gyrolet.mpvrx' || echo missing)"

PKG=app.gyrolet.mpvrx
step "launch"
timeout 60 adb logcat -c >/dev/null 2>&1 || true
timeout 60 adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 > logs/start-smoke.txt 2>&1 || true
sleep 20
shot 01-smoke-launch
echo "resumed: $(timeout 30 adb shell dumpsys activity activities 2>/dev/null | grep -m1 -oE 'mResumedActivity[^}]*')"
timeout 60 adb logcat -d > logs/logcat-smoke.txt 2>/dev/null || true
echo "fatal exceptions: $(grep -c 'FATAL EXCEPTION' logs/logcat-smoke.txt 2>/dev/null || echo 0)"
ls -la shots logs
