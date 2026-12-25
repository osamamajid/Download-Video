#!/usr/bin/env bash
# Runs inside the Android emulator job: starts the real server and a small
# media site, installs the APK, drives the app with adb and saves screenshots.
set -uo pipefail
OUT=e2e
mkdir -p "$OUT"
PKG=com.example.video_downloader
APK=build/app/outputs/flutter-apk/app-release.apk

shot() { adb exec-out screencap -p > "$OUT/$1.png"; echo "shot $1"; }

# Taps the view whose text or description starts with $1 (uiautomator sees
# Flutter's accessibility labels).
tap() {
  for i in $(seq 1 20); do
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb pull /sdcard/ui.xml /tmp/ui.xml >/dev/null 2>&1
    xy=$(python3 - "$1" "${2:-first}" <<'PY'
import re, sys, xml.etree.ElementTree as ET
want, which = sys.argv[1], sys.argv[2]
hits = []
for n in ET.parse('/tmp/ui.xml').iter('node'):
    label = (n.get('content-desc') or '') + '|' + (n.get('text') or '')
    if any(part.strip().startswith(want) for part in re.split(r'[|\n]', label)):
        x1, y1, x2, y2 = map(int, re.findall(r'\d+', n.get('bounds')))
        hits.append(((x1 + x2) // 2, (y1 + y2) // 2))
if hits:
    x, y = hits[-1] if which == 'last' else hits[0]
    print(x, y)
PY
)
    if [ -n "$xy" ]; then adb shell input tap $xy; sleep 1.5; echo "tap $1 at $xy"; return 0; fi
    sleep 1
  done
  echo "NOT FOUND: $1"; return 1
}

# --- server and media site -------------------------------------------------
mkdir -p site
ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=1280x720:rate=30:duration=30" \
  -f lavfi -i "aevalsrc='0.3*sin(2*PI*330*t)|0.3*sin(2*PI*440*t)':s=44100:d=30" \
  -c:v libx264 -preset veryfast -b:v 3M -c:a aac -shortest "site/trip.mp4"
ffmpeg -loglevel error -y -f lavfi -i "aevalsrc='0.4*sin(2*PI*(220+40*sin(2*PI*0.25*t))*t)|0.3*sin(2*PI*330*t)':s=44100:d=60" \
  -c:a libmp3lame -b:a 192k "site/podcast.mp3"
(cd backend && npm ci --silent)
# Background helpers must not hold the step's output open, or the emulator
# step never ends; they are stopped on exit.
(cd site && exec python3 -m http.server 8090 </dev/null > ../site.log 2>&1) &
SITE_PID=$!
(cd backend && PORT=3000 DOWNLOADS_DIR="$PWD/../dl" exec node server.js </dev/null > ../server.log 2>&1) &
SERVER_PID=$!
trap 'kill $SITE_PID $SERVER_PID 2>/dev/null; cp server.log site.log "$OUT"/ 2>/dev/null' EXIT
for i in $(seq 1 30); do curl -sf localhost:3000/api/health && break; sleep 1; done
echo

# --- app -------------------------------------------------------------------
adb install -r "$APK"
adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS || true
adb shell am start -n $PKG/.MainActivity
sleep 8
shot 01-home

# A link shared from another app, as YouTube's Share button does.
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "'شاهد هذا http://localhost:8090/trip.mp4'" -n $PKG/.MainActivity
sleep 8
shot 02-shared-link-sheet
tap "تحميل" last
sleep 3
shot 03-downloading
adb shell cmd statusbar expand-notifications; sleep 2
shot 04-notification
adb shell cmd statusbar collapse; sleep 1

# Sound only.
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "http://localhost:8090/podcast.mp3" -n $PKG/.MainActivity
sleep 8
tap "صوت فقط"
shot 05-audio-sheet
tap "تحميل" last
for i in $(seq 1 60); do
  curl -s localhost:3000/api/jobs | python3 -c "import json,sys; j=json.load(sys.stdin)['jobs']; sys.exit(0 if j and all(x['status'] in ('done','error') for x in j) else 1)" && break
  sleep 2
done
sleep 3
shot 06-done

tap "ملفاتي"
sleep 3
shot 07-files
tap "podcast"
sleep 4
shot 08-player
adb shell input keyevent KEYCODE_BACK; sleep 2
tap "الإعدادات"
sleep 2
shot 09-settings

curl -s localhost:3000/api/jobs > "$OUT/jobs.json"
adb logcat -d > "$OUT/logcat.txt"
if grep -q "FATAL EXCEPTION" "$OUT/logcat.txt"; then echo "APP CRASHED"; exit 1; fi
python3 -c "import json; j=json.load(open('$OUT/jobs.json'))['jobs']; print([(x['title'],x['status']) for x in j]); assert len(j)>=2 and all(x['status']=='done' for x in j)"
