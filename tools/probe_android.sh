#!/bin/bash
# Runs the saving test on the emulator and brings back what it saved.
adb install build/app/outputs/flutter-apk/app-release.apk
adb logcat -c
adb shell am start -n com.sezekai.alcove/.MainActivity
for i in $(seq 1 120); do
  sleep 10
  if adb logcat -d -s flutter | grep -q "PROBE DONE"; then break; fi
done
adb logcat -d -s flutter | grep PROBE
adb logcat -d | grep -iE "AndroidRuntime|FATAL" | head -20
mkdir -p probe-android
adb pull /sdcard/Android/data/com.sezekai.alcove/files/probe probe-android || true
exit 0
