#!/bin/sh
# The grid dialogs (Choose layout, Presentation overview) in a private Xvfb:
# a click on a cell and the keyboard (arrows, Home/End, Enter) must act, at
# several window sizes and UI font sizes, also when the grid has to scroll.
# Usage: tests/dialog_grid.sh PATH/TO/nirupres [SCREENSHOT_DIR]
set -eu
BIN=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
SHOTS=${2:-}
SB=$(mktemp -d)
PIDS=""
APP=""
cleanup() { for p in $APP $PIDS; do kill "$p" 2>/dev/null || true; done; rm -rf "$SB"; }
trap cleanup EXIT INT TERM
export NIRUPRES_NIRUCTL=none NIRUPRES_HITLOG=1 NIRUPRES_KEYLOG=1
D=:${NIRUPRES_TEST_DISPLAY:-$((90 + $$ % 20))}
Xvfb "$D" -screen 0 3000x2000x24 -nolisten tcp >/dev/null 2>&1 &
PIDS="$PIDS $!"
export DISPLAY=$D
sleep 1
CASE=""
fail() {
  echo "FAIL [$CASE]: $*" >&2
  [ -n "$APP" ] && ps -o pid,pcpu,rss,stat,etime -p "$APP" >&2
  [ -f "$SB/err" ] && grep -v 'nirupres: dhit\|dialog-frame' "$SB/err" | tail -30 >&2
  shot fail
  exit 1
}
shot() {
  [ -n "$SHOTS" ] || return 0
  mkdir -p "$SHOTS"
  xwd -root -silent | convert xwd:- "$SHOTS/$(echo "$CASE" | tr ' ' _)-$1.png" 2>/dev/null || true
}
k() { xdotool key --delay 40 "$@"; sleep 0.35; }

# Where is the cell with CODE in the newest dialog frame (written after line
# FROM of the log)? Prints "ok X Y WINS", "scroll X Y up|down" or "none".
cell() {
  python3 - "$SB/err" "$1" "$2" <<'PY'
import sys
lines = open(sys.argv[1], errors="replace").read().splitlines()
code, start = int(sys.argv[2]), int(sys.argv[3])
marks = [i for i, l in enumerate(lines) if l == "nirupres: dialog-frame" and i >= start]
if not marks:
    print("none"); sys.exit()
cells = {}
for l in lines[marks[-1] + 1:]:
    p = l.split()
    if len(p) == 8 and p[1] == "dhit":
        cells[int(p[2])] = tuple(int(v) for v in p[3:])
fam = [c for c in cells if (c >= 1000) == (code >= 1000) and c >= 100]
if not fam:
    print("none"); sys.exit()
full = max(cells[c][3] for c in fam)
if code in cells and cells[code][3] >= full:
    x, y, w, h, wins = cells[code]
    print("ok", x + w // 2, y + h // 2, wins)
else:
    v = max(fam, key=lambda c: cells[c][3])
    x, y, w, h, _ = cells[v]
    down = code > max(fam) or (code in cells and cells[code][1] > y)
    print("scroll", x + w // 2, y + h // 2, "down" if down else "up")
PY
}

lines() { wc -l <"$SB/err"; }
# Keyboard focus may be left on nothing when a dialog closes (no window
# manager here): give it back to the editor.
refocus() { xdotool windowfocus "$WIN" 2>/dev/null || true; sleep 0.15; }

# Click the cell CODE in the open dialog, scrolling the grid to it first.
click_cell() {
  code=$1 from=$2 n=0
  while :; do
    set -- $(cell "$code" "$from")
    case $1 in
      ok)
        [ "$4" = 1 ] || fail "cell $code is drawn at $2,$3 but the pointer gets another hit there"
        xdotool mousemove "$2" "$3"
        sleep 0.2
        xdotool click 1
        sleep 0.5
        return 0
        ;;
      scroll)
        from=$(lines)
        xdotool mousemove "$2" "$3"
        if [ "$4" = down ]; then xdotool click 5; else xdotool click 4; fi
        ;;
      *) ;;
    esac
    n=$((n + 1))
    [ $n -lt 30 ] || fail "cell $code never became visible"
    sleep 0.3
  done
}

# Open the layout picker (Ctrl+Return) and wait for its first frame; FROM
# is the log line the frame came after. Never send the key twice: a late
# first one would open the picker and the second would then pick a layout.
open_picker() {
  refocus
  from=$(lines)
  k ctrl+Return
  n=0
  while set -- $(cell 100 "$from") && [ "$1" = none ]; do
    n=$((n + 1))
    [ $n -lt 60 ] || fail "the layout picker did not open"
    sleep 0.2
  done
  [ $n -lt 10 ] || echo "  slow: the picker opened after $n x 0.2 s"
}

# Open the layout picker, optionally scroll it all the way down first, and
# click the layout with index I.
pick() {
  i=$1 how=${2:-}
  open_picker
  if [ "$how" = scrolled ]; then
    set -- $(cell 100 "$from")
    from=$(lines)
    xdotool mousemove "$2" "$3" click --repeat 12 --delay 40 5
    sleep 0.4
    shot scrolled
  fi
  click_cell $((100 + i)) "$from"
}

overview() {
  refocus
  from=$(lines)
  k ctrl+k
  xdotool type --delay 20 "presentation overview"
  sleep 0.3
  k Return
}

run_case() {
  W=$1 H=$2 FONT=$3
  CASE="${W}x${H} font $FONT"
  rm -rf "$SB/home" "$SB/data" "$SB/config" "$SB/cache"
  export HOME=$SB/home XDG_DATA_HOME=$SB/data XDG_CONFIG_HOME=$SB/config XDG_CACHE_HOME=$SB/cache
  mkdir -p "$HOME/Documents" "$XDG_DATA_HOME" "$XDG_CONFIG_HOME/niruwm"
  printf '[font]\nsize = %s\n' "$FONT" >"$XDG_CONFIG_HOME/niruwm/appearance.toml"
  python3 - "$SB/deck.nirupres" <<'PY'
import json, sys, zipfile
deck = {"format": 9, "title": "Grid", "theme": "CARL LARSSON",
        "slides": [{"layout": "TITLE", "title": "Start", "body": ""}]}
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("project.json", json.dumps(deck))
PY
  "$BIN" "$SB/deck.nirupres" 2>"$SB/err" &
  APP=$!
  WIN=$(xdotool search --sync --classname '^nirupres$' | head -1)
  xdotool windowmove "$WIN" 0 0 windowsize "$WIN" "$W" "$H"
  sleep 0.8
  xdotool windowfocus "$WIN" mousemove 5 5
  sleep 0.3

  pick 0                       # first: TITLE
  pick 13                      # middle: BIG NUMBER
  open_picker
  shot picker
  click_cell 127 "$from"       # last: THREE COLUMN, scrolling if needed
  pick 17 scrolled             # after scrolling to the end: TIMELINE

  # Keyboard: from TITLE six rows down and three right is the last layout,
  # which must be scrolled into view.
  open_picker
  k Down Down Down Down Down Down Right Right Right
  set -- $(cell 127 "$from")
  [ "$1" = ok ] || fail "the keyboard selection was not scrolled into view"
  shot keyboard
  k Return

  # Overview: click the first slide, then add END after it.
  overview
  shot overview
  click_cell 1000 "$from"
  pick 24
  # Overview by keyboard: End selects the last slide; then the picker
  # by keyboard: Right from the first layout is STATEMENT.
  overview
  k End Return
  open_picker
  k Right Return

  n=0
  while [ $n -lt 4 ]; do
    refocus
    k ctrl+s
    sleep 0.8
    python3 - "$SB/deck.nirupres" <<'PY' && break
import json, sys, zipfile
sys.exit(len(json.loads(zipfile.ZipFile(sys.argv[1]).read("project.json"))["slides"]) == 1)
PY
    n=$((n + 1))
  done
  python3 - "$SB/deck.nirupres" <<'PY' || fail "wrong slides"
import json, sys, zipfile
got = [s["layout"] for s in json.loads(zipfile.ZipFile(sys.argv[1]).read("project.json"))["slides"]]
want = ["TITLE", "END", "TITLE", "BIG NUMBER", "THREE COLUMN", "TIMELINE",
        "THREE COLUMN", "STATEMENT"]
assert got == want, got
PY
  kill "$APP" 2>/dev/null || true
  wait "$APP" 2>/dev/null || true
  APP=""
  echo "ok $CASE"
}

# Window sizes as NIRUWM tiles them: a full HD screen, a laptop at scale 1.25
# and 1.5 (half and full width), a 2x HiDPI screen, and small tiles where the
# grid scrolls; font sizes over the NIRUX range (12 to 17 px).
for c in "1920 1080 14" "1536 960 15" "1280 800 17" "640 800 17" \
  "2880 1800 17" "900 560 17" "700 420 12"; do
  # shellcheck disable=SC2086
  run_case $c
done
echo "PASS"
