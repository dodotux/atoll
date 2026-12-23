# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of the popups of X11 programs: one that shows by itself leaves the keyboard with the window you work
# in. Run by test.sh after pipemenu.sh, with its environment (headless, software GLES2). x-window.py stands
# for a call program: its "meeting" window, a "note" it shows for a new message (a managed window of the
# type UTILITY that takes input, transient for the meeting) and a "dialog". Two foot windows, "work" and
# "other", are the programs you work in. A key is typed, and the window that got it is the one with the
# keyboard.
#   - The meeting window and the dialog get the keyboard when they open, as any window does. The meeting has
#     the type _KDE_NET_WM_WINDOW_TYPE_OVERRIDE, which Qt gives every window without a frame.
#   - The note is shown above the other windows; "work" keeps the keyboard and stays above the meeting. The
#     same goes for the types TOOLBAR, TOOLTIP and NOTIFICATION.
#   - FocusOutput goes to the window under the note.
#   - A click gives the note the keyboard.
#   - The note asks to be activated: refused while another program or no window is active, granted while its
#     own program is.
#   - "work" closes while the note is there: the keyboard goes to the next window, not to the note.
#   - You come to a workspace where the note is on top: the keyboard goes to the window under it. This one
#     runs a second time with workspaces per output, which look for that window by a way of their own.
#   - The note shows on a workspace you are not on: you stay on yours.
#   - atoll exits cleanly.
# Exit status 0 when every check passes.
here=$(cd "$(dirname "$0")" && pwd)
run=$(mktemp -d)
mkdir -p "$run/config"
export RUN="$run" HERE="$here"

cat > "$run/scenario.sh" <<'EOF'
exec > "$RUN/out" 2>&1
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fi; }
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
# the windows of the scene from the lowest to the highest, without the dialog: it is there before it is shown
stack() {
	n=$(wc -c < "$RUN/log"); wtype -M alt -k F12 -m alt; sleep 0.8
	tail -c +$((n + 1)) "$RUN/log" | sed -n 's/.*+-- view (\([a-z]*\)).*/\1/p' | grep -v dialog | tr '\n' ' ' | sed 's/ $//'
}
ws() { python3 -I "$HERE/workspaces.py" | sed 's/.*: //'; }
sizes() { for w in dialog meeting note other work; do echo "$w $(cat "$RUN/$w.keys" 2>/dev/null | wc -c)"; done; }
# type a key and print the windows that got it (sizes is sorted, as comm wants it). The pause lets the
# program take the keymap of wtype's keyboard: without it the key may be lost.
gets() {
	sizes > "$RUN/before"
	wtype -s 400 x; sleep 0.4
	sizes | comm -13 "$RUN/before" - | cut -d' ' -f1 | tr '\n' ' ' | sed 's/ $//'
}
# a command to the X11 program, and the time for atoll to act on it
x() {
	n=$(wc -l < "$RUN/x.done")
	echo "$*" > "$RUN/x.ctl"
	until_ok eval "[ \$(wc -l < '$RUN/x.done') -gt $n ]"
	sleep 0.5
}
term() {
	foot --app-id "$1" sh -c "stty raw -echo; exec cat > '$RUN/$1.keys'" 2>/dev/null & last_term=$!
	until_ok [ -e "$RUN/$1.keys" ]
	sleep 0.4
}
focus() { wlrctl toplevel focus "app_id:$1"; sleep 0.4; }

mkfifo "$RUN/x.ctl"; : > "$RUN/x.done"
term other
term work; work=$last_term
python3 -I "$HERE/x-window.py" meeting:_KDE_NET_WM_WINDOW_TYPE_OVERRIDE,NORMAL:60,200,700,450 \
	note:UTILITY,_KDE_NET_WM_WINDOW_TYPE_OVERRIDE,NORMAL:420,480,300,117:meeting \
	dialog:DIALOG:800,60,300,200:meeting 2> "$RUN/x.err" &
until_ok grep -q ready "$RUN/x.done"

if [ "$MODE" = per-output ]; then
	x show meeting; focus work
	x show note
	key -M alt -k F2 -m alt; key -M alt -k F1 -m alt
	check "a workspace of one output with a note on top: the keyboard goes to the window under it" "work" "$(gets)"
	echo DONE; atoll --exit; exit
fi

x show meeting
check "a window without a frame gets the keyboard when it opens" "meeting" "$(gets)"
focus work
check "the window you work in has the keyboard" "work" "$(gets)"

focus meeting; focus work
x show note
order=$(stack)
check "a note of the background program is shown above the windows" "note" "${order##* }"
check "its program stays under the window you work in" "other meeting work" "${order% note}"
check "the window you work in keeps the keyboard" "work" "$(gets)"

key -M alt -k F3 -m alt
check "FocusOutput with a note on top: the keyboard goes to the window under it" "work" "$(gets)"

x ask note
check "a note asking to be activated does not get the keyboard from another program" "work" "$(gets)"
# the note lies over the meeting, which was raised after the note was made: the X server must know it is above
wlrctl pointer move -5000 -5000; wlrctl pointer move 570 540; wlrctl pointer click; sleep 0.4
check "a click gives the note the keyboard" "note" "$(gets)"
focus meeting
check "its own program has the keyboard back" "meeting" "$(gets)"
x ask note
check "a note asking within its own program gets the keyboard" "note" "$(gets)"
x hide note

for type in TOOLBAR TOOLTIP NOTIFICATION; do
	focus work
	x type note $type,NORMAL
	x show note
	check "a window of the type $type leaves the keyboard alone" "work" "$(gets)"
	x hide note
done
x type note UTILITY,_KDE_NET_WM_WINDOW_TYPE_OVERRIDE,NORMAL

x show dialog
check "a dialog gets the keyboard when it opens" "dialog" "$(gets)"
x hide dialog

focus other; focus work
x show note
kill "$work"; sleep 0.8
check "a window closed beside a note: the keyboard goes to the next window" "other" "$(gets)"
key -M alt -k F2 -m alt; key -M alt -k F1 -m alt
check "a workspace with a note on top: the keyboard goes to the window under it" "other" "$(gets)"
x hide note

key -M alt -k F2 -m alt
check "on workspace 2" "1 *2" "$(ws)"
x show note
check "a note on another workspace: you stay on yours" "1 *2" "$(ws)"
x ask note
check "a note asking there, with no window active: you stay on yours" "1 *2" "$(ws)"
echo DONE
atoll --exit
EOF

result=0
for MODE in stock per-output; do
	per_output=no; [ "$MODE" = stock ] || per_output=yes
	rm -f "$run/out" "$run/x.ctl" "$run/"*.keys
	cat > "$run/config/rc.xml" <<EOF
<?xml version="1.0"?>
<atoll_config>
  <desktops number="2" perOutput="$per_output" prefix="" popupTime="0"/>
  <keyboard>
    <keybind key="A-F1"><action name="GoToDesktop" to="1"/></keybind>
    <keybind key="A-F2"><action name="GoToDesktop" to="2"/></keybind>
    <keybind key="A-F3"><action name="FocusOutput" output="HEADLESS-1"/></keybind>
    <keybind key="A-F12"><action name="Debug"/></keybind>
  </keyboard>
  <windowRules>
    <windowRule identifier="other"><action name="MoveTo" x="40" y="60"/><action name="ResizeTo" width="400" height="300"/></windowRule>
    <windowRule identifier="work"><action name="MoveTo" x="300" y="100"/><action name="ResizeTo" width="400" height="300"/></windowRule>
  </windowRules>
</atoll_config>
EOF
	rc=0
	MODE=$MODE timeout 120 stdbuf -o0 atoll -C "$run/config" -s "sh $run/scenario.sh" > "$run/log" 2>&1 || rc=$?
	[ "$rc" != 124 ] || echo "popup test: no end within 120 s"
	echo "--- popups, $MODE"
	cat "$run/out"
	if [ "$rc" != 0 ] || ! grep -q '^DONE' "$run/out" || grep -q '^FAIL' "$run/out"; then
		echo "popup test failed ($MODE, atoll exit $rc); the X11 program said:"
		cat "$run/x.err"
		echo "last lines of the atoll log:"
		grep -v -e '^ ' -e '^$' -e '^>' "$run/log" | tail -n 20
		result=1
	fi
done
exit $result
