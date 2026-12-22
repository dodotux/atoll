# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of the window sizes: a floating window taken to a smaller output fits it. Run by test.sh after
# workspaces.sh, with its environment (headless, software GLES2). Two outputs side by side, a
# small one of 1280x720 whose usable area starts 30 px down (<margin>, as a top panel reserves)
# and a large one of 2560x1440; windows are sized-window.py clients, which report the size they
# are given, and their places come from atoll's scene dump (the Debug action).
#   - The large output switched off: a window larger than the small one is fitted into its usable
#     area, title bar visible; a window with a minimum size larger than that is not asked for less
#     (sized-window.py writes what it is asked for), title bar at the top left. Switched on
#     again: both are back in their places and sizes. A window moved by the user while its output
#     was off stays where it was dropped, and a drag back gives it the size it had there.
#   - Dragged (the Move action, the pointer moved by wlrctl, a click to drop) on the same output:
#     the size stays. Dropped on the small output: fitted. Resized there by hand, dragged back:
#     the size it had on the large output. Dragged to the small one again: the size given there.
#   - MoveToOutput does the same as a drag, and places the window for its new size.
#   - A window across both outputs keeps its size when nudged; dropped across them where it fits,
#     it stays in the workspaces of the output most of it is on. A window made smaller by hand is
#     not made larger to a size that was only fitted. fixedPosition windows are never fitted.
# Exit status 0 when every check passes.
here=$(cd "$(dirname "$0")" && pwd)
run=$(mktemp -d)
mkdir -p "$run/config"
export WLR_HEADLESS_OUTPUTS=2 RUN="$run" HERE="$here"

cat > "$run/config/rc.xml" <<'EOF'
<?xml version="1.0"?>
<labwc_config>
  <desktops perOutput="yes" dynamic="yes" prefix="" popupTime="0"/>
  <margin top="30" output="HEADLESS-1"/>
  <keyboard>
    <keybind key="A-F12"><action name="Debug"/></keybind>
    <keybind key="A-F10"><action name="Move"/></keybind>
    <keybind key="A-F9"><action name="Resize"/></keybind>
    <keybind key="A-F1"><action name="MoveToOutput" output="HEADLESS-1"/></keybind>
    <keybind key="A-F2"><action name="MoveToOutput" output="HEADLESS-2"/></keybind>
  </keyboard>
  <windowRules>
    <windowRule identifier="wide"><action name="MoveTo" x="900" y="300"/></windowRule>
    <windowRule identifier="fixed" fixedPosition="yes"/>
  </windowRules>
</labwc_config>
EOF

cat > "$run/scenario.sh" <<'EOF'
exec > "$RUN/out" 2>&1
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fi; }
# "x y width height" of a window: its place in the scene dump, its size as the client has it
geo() {
	n=$(wc -c < "$RUN/log"); wtype -M alt -k F12 -m alt; sleep 0.8
	xy=$(tail -c +$((n + 1)) "$RUN/log" |
		sed -n "s/.*+-- view ($1) *\(-\{0,1\}[0-9]*\) *\(-\{0,1\}[0-9]*\) .*/\1 \2/p")
	echo "$xy $(cat "$RUN/$1.size")"
}
size() { geo "$1" | cut -d' ' -f3-; }
# The workspace a window is on, OUTPUT/NAME (scene-views.py)
ws_of() {
	n=$(wc -c < "$RUN/log"); wtype -M alt -k F12 -m alt; sleep 0.8
	tail -c +$((n + 1)) "$RUN/log" | python3 -I "$HERE/scene-views.py" | tr ' ' '\n' | sed -n "s/^$1=//p"
}
# "yes" unless the compositor asked APP for less than WIDTH x HEIGHT (asking nothing is fine)
not_below() {
	[ -f "$RUN/$1.asked" ] || { echo yes; return; }
	read -r w h < "$RUN/$1.asked"
	if [ "$w" -ge "$2" ] && [ "$h" -ge "$3" ]; then echo yes; else echo "asked $w $h"; fi
}
# The small output's usable area is 0,30 1280x690; a window inside it has its 1 px borders and,
# above it, its 27 px title bar inside too
fits() {
	set -- $(geo "$1")
	if [ $# -eq 4 ] && [ "$1" -ge 1 ] && [ "$2" -ge 57 ] && [ $(($1 + $3)) -le 1279 ] \
		&& [ $(($2 + $4)) -le 719 ]; then echo yes; else echo "no: $*"; fi
}
# The pixel 8 px above a window's top edge is its title bar, not the black background
title() {
	set -- $(geo "$1")
	grim -t ppm "$RUN/t.ppm"
	v=$(python3 -I "$HERE/check-shot.py" luma "$RUN/t.ppm" $(($1 + 40)) $(($2 - 8)))
	case $v in '' | *[!0-9]*) echo "no-shot($v)" ;; *) [ "$v" -gt 100 ] && echo yes || echo "no: $v" ;; esac
}
at() { wlrctl pointer move -9000 -9000; wlrctl pointer move "$1" "$2"; sleep 0.3; }
# drag X0 Y0 X1 Y1 [KEY]: start Move (or Resize with F9) with the pointer at X0,Y0, take it to
# X1,Y1 and click to finish
drag() {
	at "$1" "$2"; wtype -M alt -k "${5:-F10}" -m alt; sleep 0.3
	wlrctl pointer move $(($3 - $1)) $(($4 - $2)); sleep 0.3
	wlrctl pointer click left; sleep 0.8
}
by_title() { set -- $(geo "$1") "$2" "$3"; drag $(($1 + 60)) $(($2 - 12)) "$5" "$6"; }
win() { python3 -I "$HERE/sized-window.py" "$@" 2>/dev/null & sleep 1.2; }

wlr-randr --output HEADLESS-1 --custom-mode 1280x720 --pos 0,0 \
	--output HEADLESS-2 --custom-mode 2560x1440 --pos 1280,0
sleep 0.5
swaybg -c 000000 2>/dev/null & sleep 0.5
at 2000 700
win big 2000 1200; pids=$!
win minw 1000 600 1600 900; pids="$pids $!"
big=$(geo big) minw=$(geo minw)
check "start: big on the large output" "1560" "$(echo "$big" | cut -d' ' -f1)"

wlr-randr --output HEADLESS-2 --off; sleep 1
check "off: big fitted to the small output" yes "$(fits big)"
check "off: big keeps its title bar" yes "$(title big)"
check "off: minw is not asked below its minimum" yes "$(not_below minw 1600 900)"
check "off: minw's title bar at the top left" "1 57" "$(geo minw | cut -d' ' -f1-2)"
wlr-randr --output HEADLESS-2 --on --custom-mode 2560x1440 --pos 1280,0; sleep 1
check "on: big back in place and size" "$big" "$(geo big)"
check "on: minw back in place and size" "$minw" "$(geo minw)"

set -- $(geo big)
by_title big $(($1 + 160)) $(($2 + 88))
check "dragged on the same output: size kept" "2000 1200" "$(size big)"
# dropped near the top edge: it goes inside with room for its title bar
by_title big 200 40
check "dropped on the small output: fitted" yes "$(fits big)"
set -- $(geo big)
drag $(($1 + $3 - 5)) $(($2 + $4 - 5)) $(($1 + 895)) $(($2 + 495)) F9
check "resized by hand on the small output" "900 500" "$(size big)"
by_title big 1600 300
check "dragged back: the size it had on the large output" "2000 1200" "$(size big)"
by_title big 300 200
check "dragged to the small output again: the size given there" "900 500" "$(size big)"

key() { at "$1" "$2"; wlrctl pointer click left; sleep 0.3; wtype -M alt -k "$3" -m alt; sleep 0.8; }
key 400 400 F2
check "MoveToOutput to the large output: the size it had there" "2000 1200" "$(size big)"
key 2000 700 F1
check "MoveToOutput back: the size given there" "900 500" "$(size big)"
# placed (centred, the default) for that size, not for the size it had: 902 x 528 with its
# border and title bar, in the small output's usable area 0,30 1280x690
check "MoveToOutput back: centred for that size" "190 138" "$(geo big | cut -d' ' -f1-2)"
set -- $(geo minw)
key $(($1 + 100)) $(($2 + 100)) F1
check "MoveToOutput: minw is not asked below its minimum" yes "$(not_below minw 1600 900)"
check "MoveToOutput: minw's title bar at the top left" "1 57" "$(geo minw | cut -d' ' -f1-2)"
# Moved by the user while its output was off, a window stays where it was moved, and a drag
# back to the large output still gives it the size it had there
kill $pids; sleep 0.5
at 2000 700
win mid 1800 1000; pids=$!
wlr-randr --output HEADLESS-2 --off; sleep 1
# the layout changes again while it is away (as when a panel moves over): its size on the large
# output must stay its own, not the fitted one
wlr-randr --output HEADLESS-1 --pos 0,10; sleep 0.5
wlr-randr --output HEADLESS-1 --pos 0,0; sleep 1
fitted=$(size mid)
by_title mid 400 200
wlr-randr --output HEADLESS-2 --on --custom-mode 2560x1440 --pos 1280,0; sleep 1
check "moved while off: mid stays where it was dropped" "340 212 $fitted" "$(geo mid)"
by_title mid 2000 300
check "dragged back after that: mid's size on the large output" "1800 1000" "$(size mid)"

# A window across both outputs (MoveTo 900,300: its middle on the large one), grabbed on its part
# over the small one and nudged, keeps its size; taken wholly to the small one, it is fitted
kill $pids; sleep 0.5
at 1600 700
win wide 1800 600; pids=$!
set -- $(geo wide)
drag $(($1 + 60)) $(($2 - 12)) $(($1 + 65)) $(($2 - 7))
check "nudged across two outputs: size kept" "1800 600" "$(size wide)"
by_title wide 300 200
check "taken wholly to the small output by its part there: fitted" yes "$(fits wide)"
# Fitted there, back on the large output, made smaller by hand: on the small output it is not
# made larger again to the fitted size
by_title wide 1600 300
check "back on the large output: its own size" "1800 600" "$(size wide)"
set -- $(geo wide)
drag $(($1 + $3 - 5)) $(($2 + $4 - 5)) $(($1 + 795)) $(($2 + 495)) F9
check "made smaller by hand on the large output" "800 500" "$(size wide)"
by_title wide 300 200
check "on the small output again: not made larger to the fitted size" "800 500" "$(size wide)"
# Grabbed on the large output and dropped with the pointer on the small one while most of it
# stays on the large one: it fits, so it stays where dropped, in the large output's workspaces
by_title wide 1600 300
by_title wide 1240 300
check "dropped across two outputs: in the workspaces of the output most of it is on" \
	"HEADLESS-2/1" "$(ws_of wide)"
# A window that keeps its place by rule (fixedPosition) is not fitted when its output goes away
kill $pids; sleep 0.5
at 2000 700
win fixed 2000 1200; pids=$!
wlr-randr --output HEADLESS-2 --off; sleep 1
check "fixedPosition: not fitted" "2000 1200" "$(size fixed)"
wlr-randr --output HEADLESS-2 --on --custom-mode 2560x1440 --pos 1280,0; sleep 1
echo DONE
atoll --exit
EOF

rc=0
timeout 300 stdbuf -o0 atoll -C "$run/config" -s "sh $run/scenario.sh" > "$run/log" 2>&1 || rc=$?
[ "$rc" != 124 ] || echo "outputs test: no end within 300 s"
echo "--- outputs"
cat "$run/out"
if [ "$rc" != 0 ] || ! grep -q '^DONE' "$run/out" || grep -q '^FAIL' "$run/out"; then
	echo "outputs test failed (atoll exit $rc); last lines of the atoll log:"
	grep -v -e '^ ' -e '^$' "$run/log" | tail -n 20
	exit 1
fi
