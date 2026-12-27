# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test that the keyboard and the pointer are where you expect them, and that a program lives through a title it
# cut badly. Run by test.sh after popups.sh, with its environment (headless, software GLES2). Two outputs of
# 1280x720 side by side with dynamic workspaces of their own; foot windows write the keys they get to a file, so
# a key typed shows which one has the keyboard. Every mode is a run of its own:
#   remove  the workspace you work on is removed: your window keeps the keyboard and stays above the others that
#           moved with it, and a fullscreen one stays above the panel. When you work on the other output, the
#           keyboard goes to the workspace that comes into view, as in any switch, and it does when an empty
#           one is removed.
#   order   the windows of two workspaces that become one stay in the order they were used in: the one you type in
#           stays on top when it is on all workspaces, and when a panel removes a workspace you are not on.
#   click   a click right after the removal, the mouse not moved, goes to the window under the pointer.
#   off     the output you work on is switched off and your window goes to a workspace that is not shown: the
#           keyboard goes to a window that is, and the workspace in view stays. The same when the output is back
#           and takes your window to a workspace that is not shown there.
#   off-launcher, off-shown, off-alone  a launcher that has the keyboard then keeps it, and so does a window that
#           is in view after the move; with no window in view none gets it.
#   menu    your window goes to a workspace that is not shown while a menu of the compositor is open and no window
#           has the keyboard: the compositor lives on, and the menu closed, a window that is shown gets it. A
#           launcher that had the keyboard before a menu has it after.
#   overview  the overview of workspaces is open on the output that stays, and your window is in view after the
#           move: it keeps the keyboard.
#   popup   the same while a menu of the window itself, which holds on to the keyboard, is open.
#   switcher-off, switcher-remove  the output goes, or a panel removes the workspace, while the window switcher shows
#           a window there: the compositor lives on.
#   start   <core><startOutput>HEADLESS-9, HEADLESS-2: the pointer starts in the middle of HEADLESS-2, the first of the
#           two that is there. It stays in the middle when the output is moved and scaled and when it comes
#           later, until the mouse is moved; from then on it is left alone.
#   focusoutput, warpcursor  the same after these actions, which take the pointer elsewhere from the keyboard.
#   plugged  the output is plugged in while a program runs, with the window that was on it: a click, the mouse not
#           moved, goes to that window.
#   reread  startOutput taken out of rc.xml and the file read again: the pointer is not placed any more.
#   nokey   without startOutput it is not put in the middle of an output, as in labwc.
#   title   a window title that ends in half a letter loses it, every byte that is no letter becomes "?", and a title
#           in Russian stays as it is. wlroots ends the connection of a program for a title that is not UTF-8.
# atoll exits cleanly in each.
# Exit status 0 when every check passes.
here=$(cd "$(dirname "$0")" && pwd)
run=$(mktemp -d)
mkdir -p "$run/config"
export WLR_HEADLESS_OUTPUTS=2 RUN="$run" HERE="$here"

cat > "$run/scenario.sh" <<'EOF'
exec > "$RUN/out" 2>&1
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fi; }
# need WHAT EXPECTED GOT: the scene a check is about; says something only when it is not there
need() { [ "$2" = "$3" ] || echo "FAIL the scene, $1: expected '$2', got '$3'"; }
key() { wtype "$@"; sleep 0.4; }
# wait up to 10 s for a command to succeed
until_ok() {
	i=0
	until "$@" 2>/dev/null; do
		i=$((i + 1))
		[ $i -lt 100 ] || { echo "FAIL waited 10 s for: $*"; return; }
		sleep 0.1
	done
}
dump() { n=$(wc -c < "$RUN/log"); wtype -M alt -k F12 -m alt; sleep 0.8; tail -c +$((n + 1)) "$RUN/log"; }
# the windows of the scene from the lowest to the highest
stack() { dump | sed -n 's/.*+-- view (\([a-z]*\)).*/\1/p' | tr '\n' ' ' | sed 's/ $//'; }
# place NAME: the workspace the window is on, OUTPUT/NAME
place() { dump | python3 -I "$HERE/scene-views.py" | tr ' ' '\n' | sed -n "s/^$1=//p"; }
ws() { python3 -I "$HERE/workspaces.py" | tr '\n' '|' | sed 's/|$//'; }
ws_is() { [ "$(ws)" = "$1" ]; }
sizes() { for f in "$RUN"/*.keys; do echo "$(basename "$f" .keys) $(wc -c < "$f")"; done; }
# type a key and print the windows that got it. The pause lets the program take the keymap of wtype's
# keyboard: without it the key may be lost.
gets() {
	sizes > "$RUN/before"
	wtype -s 400 x; sleep 0.4
	sizes | comm -13 "$RUN/before" - | cut -d' ' -f1 | tr '\n' ' ' | sed 's/ $//'
}
at() { wlrctl pointer move -9000 -9000; wlrctl pointer move "$1" "$2"; sleep 0.3; }
# a window opens on the output the pointer is on, on its workspace in view
term() {
	# \033[?1000h: a click is written to the file too
	foot --app-id "$1" sh -c "stty raw -echo; printf '\033[?1000h'; exec cat > '$RUN/$1.keys'" 2>/dev/null &
	until_ok [ -e "$RUN/$1.keys" ]
	sleep 0.4
}
focus() { wlrctl toplevel focus "app_id:$1"; sleep 0.4; }
# a launcher that does not hold on to the keyboard; it writes what was typed into it to $RUN/typed
launcher() {
	(sleep 60 | fuzzel --dmenu --prompt-only=run --keyboard-focus=on-demand --no-exit-on-keyboard-focus-loss > "$RUN/typed" 2>/dev/null) &
	sleep 1.5
}
second() {
	case $1 in
		off) wlr-randr --output HEADLESS-2 --off; until_ok sh -c '! python3 -I "$HERE/workspaces.py" | grep -q HEADLESS-2' ;;
		on) wlr-randr --output HEADLESS-2 --on --pos 1280,0; until_ok sh -c 'python3 -I "$HERE/workspaces.py" | grep -q HEADLESS-2' ;;
	esac
	sleep 0.5
}
output_is_there() { wlr-randr | grep -q '^HEADLESS-9 '; }
shot() { grim -s 1 -t ppm "$RUN/shot.ppm"; }

wlr-randr --output HEADLESS-1 --pos 0,0 --output HEADLESS-2 --pos 1280,0
sleep 0.5
if [ "$MODE" = remove ]; then
	at 100 600; term there
	key -M alt -k a -m alt; key -M alt -k r -m alt
	until_ok ws_is "HEADLESS-1: *1|HEADLESS-2: *1"
	check "an empty workspace is removed: the keyboard goes to the window beside it" "there" "$(gets)"
	key -M alt -k a -m alt
	term under; term typed
	need "two windows on workspace 2, one of them is typed in" "HEADLESS-1: 1 *2|HEADLESS-2: *1 typed" "$(ws) $(gets)"
	key -M alt -k r -m alt
	until_ok ws_is "HEADLESS-1: *1|HEADLESS-2: *1"
	check "your workspace is removed: your window keeps the keyboard" "typed" "$(gets)"
	check "your window stays above those that moved with it" "there under typed" "$(stack)"
	at 1400 600; term beside
	at 100 600; key -M alt -k a -m alt
	focus beside; at 100 600
	key -M alt -k r -m alt
	until_ok ws_is "HEADLESS-1: *1|HEADLESS-2: *1"
	check "you work on the other output: the keyboard goes to the workspace that comes into view" "typed" "$(gets)"
	# atoll-nag stands for a panel: white, at the top of the first output, in the layer of panels
	bright() { shot; v=$(python3 -I "$HERE/check-shot.py" luma "$RUN/shot.ppm" 700 6); [ "$v" -gt 200 ] && echo panel || echo window; }
	panel() { [ "$(bright)" = panel ]; }
	key -M alt -k a -m alt
	atoll-nag -o HEADLESS-1 -y top -k none -m panel --background-color ffffff 2>/dev/null & nag=$!
	until_ok panel
	term full; key -M alt -k f -m alt
	need "a fullscreen window is above the panel" "window" "$(bright)"
	key -M alt -k r -m alt
	until_ok ws_is "HEADLESS-1: *1|HEADLESS-2: *1"
	check "its workspace is removed: it is still above the panel" "window" "$(bright)"
	kill $nag
fi
if [ "$MODE" = order ]; then
	at 100 600; term there
	key -M alt -k a -m alt; term other; term sticky; key -M alt -k o -m alt
	need "a window on all workspaces is typed in, on top" "HEADLESS-1: 1 *2|HEADLESS-2: *1 other sticky sticky" \
		"$(ws) $(stack | sed 's/there //') $(gets)"
	key -M alt -k r -m alt
	until_ok ws_is "HEADLESS-1: *1|HEADLESS-2: *1"
	check "a window on all workspaces stays above those that move" "there other sticky" "$(stack)"
	key -M alt -k o -m alt; key -M alt -k a -m alt; term full; key -M alt -k f -m alt
	key -M alt -k F1 -m alt; focus sticky
	need "you type on workspace 1" "HEADLESS-1: *1 2|HEADLESS-2: *1 sticky" "$(ws) $(gets)"
	python3 -I "$HERE/workspaces.py" HEADLESS-1 2 remove
	until_ok ws_is "HEADLESS-1: *1|HEADLESS-2: *1"
	order=$(stack)
	check "a workspace you are not on is removed: your window stays on top" "sticky sticky" "${order##* } $(gets)"
fi
if [ "$MODE" = click ]; then
	at 100 600; term under; key -M alt -k f -m alt
	key -M alt -k a -m alt; term typed; key -M alt -k f -m alt
	python3 -I "$HERE/virtual-pointer.py" 640 360 > /dev/null 2>&1 &
	until_ok grep -q there "$RUN/pointer"
	key -M alt -k r -m alt
	until_ok ws_is "HEADLESS-1: *1|HEADLESS-2: *1"
	sizes > "$RUN/before"
	: > "$RUN/click"; until_ok grep -q clicked "$RUN/pointer"; sleep 0.4
	check "a click after that, the mouse not moved, goes to the window you see" "typed" \
		"$(sizes | comm -13 "$RUN/before" - | cut -d' ' -f1)"
fi
if [ "$MODE" = off ]; then
	at 100 600; term near
	at 1400 600; key -M alt -k a -m alt; term far
	need "you type in a window on workspace 2 of the second output" "HEADLESS-2/2 far" "$(place far) $(gets)"
	second off
	need "its output is off: the window is on a workspace that is not shown" "HEADLESS-1: *1 2 HEADLESS-1/2" "$(ws) $(place far)"
	check "the keyboard goes to a window that is shown" "near" "$(gets)"
	key -M alt -k F2 -m alt; at 100 600; term note; focus far
	need "you type in it again, there" "HEADLESS-1: 1 *2 far" "$(ws) $(gets)"
	second on
	need "its output is back: the window is on a workspace that is not shown" "HEADLESS-1: 1 *2|HEADLESS-2: *1 2 HEADLESS-2/2" "$(ws) $(place far)"
	check "back: the keyboard goes to a window that is shown" "note" "$(gets)"
fi
if [ "$MODE" = off-launcher ]; then
	at 100 600; term near
	at 1400 600; key -M alt -k a -m alt; term far
	at 100 600; launcher
	second off
	wtype -s 400 y; wtype -k Return; sleep 0.6
	check "a launcher keeps the keyboard when the output goes" "y" "$(cat "$RUN/typed")"
fi
if [ "$MODE" = off-shown ]; then
	at 1400 600; term seen; term lower; key -M alt -k l -m alt
	need "you type in a window under another, on workspace 1 of the second output" "lower seen lower" "$(stack) $(gets)"
	second off
	check "a window that is shown after the move keeps the keyboard" "lower" "$(gets)"
fi
if [ "$MODE" = off-alone ]; then
	at 1400 600; key -M alt -k a -m alt; term far
	need "it is the only window" "far far" "$(stack) $(gets)"
	second off
	check "no window is shown: none gets the keyboard" "" "$(gets)"
fi
if [ "$MODE" = popup ]; then
	at 100 600; term near
	at 1400 600; key -M alt -k a -m alt
	python3 -I "$HERE/menu-window.py" far > /dev/null 2>&1 &
	until_ok [ -e "$RUN/far.keys" ]; sleep 0.5
	need "a window opens its menu on workspace 2 of the second output" "far open" "$(gets) $(cat "$RUN/far.menu")"
	at 100 600; second off
	check "an output goes while a window has a menu open: the keyboard goes to a window that is shown" "near" "$(gets)"
fi
case $MODE in switcher-*)
	at 100 600; term near
	at 1400 600; key -M alt -k a -m alt; term far
	focus near
	wtype -M alt -k Tab -s 4000 -m alt & held=$!
	sleep 1
	# with the switcher open no window gets a key
	need "the window switcher is open" "" "$(gets)"
	if [ "$MODE" = switcher-off ]; then second off; else python3 -I "$HERE/workspaces.py" HEADLESS-2 2 remove; fi
	wait $held; sleep 0.4
	;;
esac
if [ "$MODE" = overview ]; then
	at 100 600; key -M alt -k a -m alt; term beside
	at 1400 600; key -M alt -k a -m alt; term far
	at 100 600; key -M alt -k v -m alt
	need "the overview is open: no window gets a key" "" "$(gets)"
	second off
	need "its output is off: the window is on a workspace that is shown" "HEADLESS-1: 1 *2 HEADLESS-1/2" "$(ws) $(place far)"
	check "an output goes while the overview is open on another: your window, still shown, keeps the keyboard" "far" "$(gets)"
fi
if [ "$MODE" = menu ]; then
	at 100 600; term near
	launcher; key -M alt -k m -m alt; key -k Escape
	wtype -s 400 z; wtype -k Return; sleep 0.6
	check "a menu is opened and closed over a launcher: it has the keyboard back" "z" "$(cat "$RUN/typed")"
	at 1400 600; key -M alt -k a -m alt; term far
	need "you type in a window on workspace 2 of the second output" "HEADLESS-2/2 far" "$(place far) $(gets)"
	at 100 600; key -M alt -k m -m alt
	need "a menu is open: no window gets a key" "" "$(gets)"
	second off
	key -k Escape
	check "the menu is closed: the keyboard goes to a window that is shown" "near" "$(gets)"
fi
# mark X Y: "here" when the pointer is at this place of the layout. Only the piece around it is looked at: what
# grim paints where no output is would be taken for the pointer.
mark() {
	grim -s 1 -g "$(($1 - 40)),$(($2 - 40)) 80x80" -t ppm "$RUN/shot.ppm"
	python3 -I "$HERE/check-shot.py" mark "$RUN/shot.ppm" 40 40
}
case $MODE in start | focusoutput | warpcursor | reread | nokey) swaybg -c ffffff 2>/dev/null & sleep 1 ;; esac
if [ "$MODE" = start ]; then
	check "the pointer starts in the middle of the output that is there" "here" "$(mark 1920 360)"
	wlr-randr --output HEADLESS-2 --pos 0,0 --scale 2 --output HEADLESS-1 --pos 640,0; sleep 1
	check "the output is moved and scaled: the pointer is in its middle" "here" "$(mark 320 180)"
	wlr-randr --output HEADLESS-2 --off --output HEADLESS-1 --pos 0,0; sleep 1
	wlr-randr --output HEADLESS-2 --on --scale 1 --pos 1280,0; sleep 1
	check "the output comes later: the pointer goes to its middle" "here" "$(mark 1920 360)"
	wlrctl pointer move -1000 -100; sleep 0.3
	wlr-randr --output HEADLESS-2 --pos 1280,100; sleep 1
	check "the mouse was moved: the pointer is left alone" "here" "$(mark 920 260)"
fi
if [ "$MODE" = focusoutput ] || [ "$MODE" = warpcursor ]; then
	key -M alt -k "$([ "$MODE" = focusoutput ] && echo F3 || echo F4)" -m alt
	wlr-randr --output HEADLESS-2 --pos 1280,100; sleep 1
	case $MODE in
		focusoutput) check "FocusOutput took the pointer to another output: it is left alone" "here" "$(mark 640 360)" ;;
		warpcursor) check "WarpCursor took the pointer elsewhere: it is left alone" "here" "$(mark 1480 200)" ;;
	esac
fi
if [ "$MODE" = plugged ]; then
	python3 -I "$HERE/virtual-pointer.py" > /dev/null 2>&1 &
	until_ok grep -q there "$RUN/pointer"
	key -M alt -k p -m alt; until_ok output_is_there; sleep 0.5
	term back
	key -M alt -k u -m alt; until_ok eval '! output_is_there'; sleep 0.5
	key -M alt -k p -m alt; until_ok output_is_there; sleep 0.5
	need "the window is back on the output that was plugged in again" "HEADLESS-9/1" "$(place back)"
	sizes > "$RUN/before"
	: > "$RUN/click"; until_ok grep -q clicked "$RUN/pointer"; sleep 0.4
	check "startOutput is plugged in: a click there, the mouse not moved, goes to the window in its middle" "back" \
		"$(sizes | comm -13 "$RUN/before" - | cut -d' ' -f1)"
fi
if [ "$MODE" = reread ]; then
	need "the pointer is in the middle of the second output" "here" "$(mark 1920 360)"
	sed -i '/startOutput/d' "$RUN/config/rc.xml"; atoll --reconfigure; sleep 1
	wlr-randr --output HEADLESS-2 --pos 1280,100; sleep 1
	check "startOutput is gone from rc.xml: the pointer is left alone" "here" "$(mark 1920 360)"
fi
if [ "$MODE" = nokey ]; then
	check "no startOutput: the pointer is put in the middle of no output" "nowhere nowhere" "$(mark 640 360) $(mark 1920 360)"
fi
if [ "$MODE" = title ]; then
	# hex TEXT: its bytes in hexadecimal
	hex() { printf %s "$1" | od -An -v -tx1 | tr -d ' \n'; }
	# title NAME HEX...: open a window with these titles, wait for its answer and print the title it has
	title() {
		python3 -I "$HERE/bad-title.py" "$@" > /dev/null &
		until_ok [ -s "$RUN/$1.title" ]
		echo "$(cat "$RUN/$1.title") $(wlrctl toplevel list | sed -n "s/^$1: //p")"
	}
	letters=$(printf '\320\224\320\276\320\264\320\276') # four Russian letters, two bytes each
	check "a title in Russian stays as it is" "shown $letters" "$(title whole "$(hex "$letters")")"
	check "a title that ends in half a letter loses it" "shown $letters" "$(title cut "$(hex "$letters")d0")"
	check "a title that ends inside a sign of four bytes loses it" "shown a" "$(title sign 61f09f98)"
	check "a byte that is no letter becomes ?" "shown $letters?b" "$(title inside "$(hex "$letters")ff62")"
	check "every byte that is no letter becomes ?" "shown ?b?c" "$(title more ff62ff63)"
	check "half a letter with text after it becomes ?" "shown ?b" "$(title half d062)"
fi
echo DONE
atoll --exit
EOF

result=0
for MODE in remove order click off off-launcher off-shown off-alone overview menu popup switcher-off switcher-remove start focusoutput warpcursor plugged reread nokey title; do
	start=
	case $MODE in start | focusoutput | warpcursor | plugged | reread) start='<core><startOutput>HEADLESS-9, HEADLESS-2</startOutput></core>' ;; esac
	rm -f "$run/out" "$run/"*.keys "$run/"*.title "$run/"*.menu "$run/typed" "$run/pointer" "$run/click"
	cat > "$run/config/rc.xml" <<EOF
<?xml version="1.0"?>
<atoll_config>
  $start
  <desktops perOutput="yes" dynamic="yes" prefix="" popupTime="0"/>
  <keyboard>
    <keybind key="A-F1"><action name="GoToDesktop" to="1"/></keybind>
    <keybind key="A-F2"><action name="GoToDesktop" to="2"/></keybind>
    <keybind key="A-F3"><action name="FocusOutput" output="HEADLESS-1"/></keybind>
    <keybind key="A-F4"><action name="WarpCursor" to="output" x="200" y="200"/></keybind>
    <keybind key="A-m"><action name="ShowMenu" menu="root-menu"/></keybind>
    <keybind key="A-a"><action name="AddDesktop"/></keybind>
    <keybind key="A-r"><action name="RemoveDesktop"/></keybind>
    <keybind key="A-f"><action name="ToggleFullscreen"/></keybind>
    <keybind key="A-o"><action name="ToggleOmnipresent"/></keybind>
    <keybind key="A-Tab"><action name="NextWindow"/></keybind>
    <keybind key="A-v"><action name="ToggleDesktopOverview"/></keybind>
    <keybind key="A-p"><action name="VirtualOutputAdd" output_name="HEADLESS-9"/></keybind>
    <keybind key="A-u"><action name="VirtualOutputRemove" output_name="HEADLESS-9"/></keybind>
    <keybind key="A-l"><action name="Lower"/></keybind>
    <keybind key="A-F12"><action name="Debug"/></keybind>
  </keyboard>
</atoll_config>
EOF
	rc=0
	MODE=$MODE timeout 120 stdbuf -o0 atoll -C "$run/config" -s "sh $run/scenario.sh" > "$run/log" 2>&1 || rc=$?
	[ "$rc" != 124 ] || echo "focus test: no end within 120 s"
	echo "--- focus, $MODE"
	cat "$run/out"
	# a compositor that is gone takes the scenario with it
	lives=
	case $MODE in
		menu) lives="an output goes while a menu is open: the compositor lives on" ;;
		switcher-off) lives="an output goes while the window switcher shows a window there: the compositor lives on" ;;
		switcher-remove) lives="a workspace is removed while the window switcher shows a window there: the compositor lives on" ;;
	esac
	[ -z "$lives" ] || { [ "$rc" = 0 ] && echo "ok   $lives" || echo "FAIL $lives: exit $rc"; }
	if [ "$rc" != 0 ] || ! grep -q '^DONE' "$run/out" || grep -q '^FAIL' "$run/out"; then
		echo "focus test failed ($MODE, atoll exit $rc); last lines of the atoll log:"
		grep -v -e '^ ' -e '^$' -e '^>' "$run/log" | tail -n 20
		result=1
	fi
done
exit $result
