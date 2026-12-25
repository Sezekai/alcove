#!/bin/bash
# In the emulator: the self-test (saving with Android's own browser, then real pages), then the
# ordinary app: opening, a page shared from another app, folded and open screens.
pkg=com.sezekai.alcove; out=shots; mkdir -p $out
run() { # name apk seconds
  adb install -r $2; adb logcat -c; adb shell am start -n $pkg/.MainActivity
  for i in $(seq 1 $(($3 / 5))); do sleep 5; adb logcat -d -s flutter | grep -q "SELFTEST| SELFTEST" && break; done; sleep 4
  adb logcat -d -s flutter | sed 's/^.*flutter *: //' | grep "SELFTEST|" | tee $out/$1.txt | cut -c1-300 | head -90
  adb shell "run-as $pkg ls" >/dev/null 2>&1
  grep -q "SELFTEST PASSED" $out/$1.txt || { echo "::warning::$1 failed"; adb logcat -d | grep -iE "flutter|AndroidRuntime|chromium" | tail -80; }
  adb uninstall $pkg
}
run save save.apk 420
run real real.apk 900
adb install -r app.apk; adb shell pm grant $pkg android.permission.POST_NOTIFICATIONS
adb shell am start -n $pkg/.MainActivity; sleep 8; adb exec-out screencap -p > $out/1-start.png
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "'Look https://en.wikipedia.org/wiki/Lighthouse'" -n $pkg/.MainActivity; sleep 4
adb exec-out screencap -p > $out/2-shared.png
s=$(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1); w=${s%x*}; h=${s#*x}
adb shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1
adb shell input tap $((w / 2)) $((h - 330)); sleep 9; adb exec-out screencap -p > $out/3-saving.png
adb shell cmd statusbar expand-notifications; sleep 2; adb exec-out screencap -p > $out/4-notification.png; adb shell cmd statusbar collapse
adb shell input keyevent HOME; sleep 40; adb shell am start -n $pkg/.MainActivity; sleep 3; adb exec-out screencap -p > $out/5-back.png
adb shell wm size 2156x2344; adb shell wm density 420; sleep 5; adb exec-out screencap -p > $out/6-open.png
adb logcat -d -s flutter AndroidRuntime | tail -60
