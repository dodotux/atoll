# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test that the keyboard is where you expect it. Run by test.sh after popups.sh, with its environment (headless, software GLES2). Two outputs of
# 1280x720 side by side with dynamic workspaces of their own; foot windows write the keys they get to a file, so
# a key typed shows which one has the keyboard. Every mode is a run of its own:
#   remove  the workspace you work on is removed: your window keeps the keyboard and stays above the others that
#           moved with it, and a fullscreen one stays above the panel. When you work on the other output, the
#           keyboard goes to the workspace that comes into view, as in any switch.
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
	foot --app-id "$1" sh -c "stty raw -echo; exec cat > '$RUN/$1.keys'" 2>/dev/null & last_term=$!
	until_ok [ -e "$RUN/$1.keys" ]
	sleep 0.4
}
gone() { ! wlrctl toplevel find "app_id:$1"; }
focus() { wlrctl toplevel focus "app_id:$1"; sleep 0.4; }
shot() { grim -s 1 -t ppm "$RUN/shot.ppm"; }

wlr-randr --output HEADLESS-1 --pos 0,0 --output HEADLESS-2 --pos 1280,0
sleep 0.5
if [ "$MODE" = remove ]; then
	at 100 600; term there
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
	atoll-nag -o HEADLESS-1 -y top -k none -m panel --background-color ffffff 2>/dev/null & nag=$!
	key -M alt -k a -m alt
	term full; key -M alt -k f -m alt
	bright() { shot; v=$(python3 -I "$HERE/check-shot.py" luma "$RUN/shot.ppm" 700 6); [ "$v" -gt 200 ] && echo panel || echo window; }
	need "a fullscreen window is above the panel" "window" "$(bright)"
	key -M alt -k r -m alt
	until_ok ws_is "HEADLESS-1: *1|HEADLESS-2: *1"
	check "its workspace is removed: it is still above the panel" "window" "$(bright)"
	kill $nag
fi
echo DONE
atoll --exit
EOF

result=0
# shellcheck disable=SC2043 # the next mode is to come
for MODE in remove; do
	rm -f "$run/out" "$run/"*.keys
	cat > "$run/config/rc.xml" <<EOF
<?xml version="1.0"?>
<atoll_config>
  <desktops perOutput="yes" dynamic="yes" prefix="" popupTime="0"/>
  <keyboard>
    <keybind key="A-a"><action name="AddDesktop"/></keybind>
    <keybind key="A-r"><action name="RemoveDesktop"/></keybind>
    <keybind key="A-f"><action name="ToggleFullscreen"/></keybind>
    <keybind key="A-F12"><action name="Debug"/></keybind>
  </keyboard>
</atoll_config>
EOF
	rc=0
	MODE=$MODE timeout 120 stdbuf -o0 atoll -C "$run/config" -s "sh $run/scenario.sh" > "$run/log" 2>&1 || rc=$?
	[ "$rc" != 124 ] || echo "focus test: no end within 120 s"
	echo "--- focus, $MODE"
	cat "$run/out"
	if [ "$rc" != 0 ] || ! grep -q '^DONE' "$run/out" || grep -q '^FAIL' "$run/out"; then
		echo "focus test failed ($MODE, atoll exit $rc); last lines of the atoll log:"
		grep -v -e '^ ' -e '^$' -e '^>' "$run/log" | tail -n 20
		result=1
	fi
done
exit $result
