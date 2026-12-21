# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of patch 0009: a root pipe menu that fails gives the input back. Run by test.sh after
# keyboard.sh, with its environment (headless, software GLES2). Key bindings open root pipe menus
# (ShowMenu); Super+X writes a line to a file, so whether it runs tells whether labwc is still in
# the menu mode, where every key goes to the menu.
#   - A working root pipe menu opens and holds the input until Escape.
#   - One that prints nothing, prints no XML, prints broken XML, prints a menu with no items or does
#     not answer within labwc's 4 s gives the input back: the next binding runs.
#   - Escape before a slow one answers gives the input back at once; labwc lives through its late
#     answer (whether that answer draws a menu is not seen: keys pass either way).
#   - A pipe menu that fails under a static menu leaves the static menu open (it is on the screen);
#     one with no items there runs its program once, however often it is selected again.
#   - labwc exits cleanly.
# A pipe menu program that cannot be started at all (fork or pipe failing) is not provoked here:
# that path is checked by reading the patch.
# Exit status 0 when every check passes.
run=$(mktemp -d)
mkdir -p "$run/config"
export RUN="$run"

printf '#!/bin/sh\nprintf "<openbox_pipe_menu><item label=\\"a\\"/></openbox_pipe_menu>\\n"\n' > "$run/good.sh"
printf '#!/bin/sh\nsleep 2\nexec sh %s/good.sh\n' "$run" > "$run/late.sh"
# counts its runs
printf '#!/bin/sh\necho run >> %s/itemless-runs\necho "<openbox_pipe_menu/>"\n' "$run" > "$run/itemless.sh"

cat > "$run/config/rc.xml" <<EOF
<?xml version="1.0"?>
<labwc_config>
  <keyboard>
    <keybind key="W-x"><action name="Execute" command="sh -c 'echo x >> $run/marks'"/></keybind>
    <keybind key="W-1"><action name="ShowMenu" menu="good"/></keybind>
    <keybind key="W-2"><action name="ShowMenu" menu="empty"/></keybind>
    <keybind key="W-3"><action name="ShowMenu" menu="junk"/></keybind>
    <keybind key="W-4"><action name="ShowMenu" menu="broken"/></keybind>
    <keybind key="W-5"><action name="ShowMenu" menu="silent"/></keybind>
    <keybind key="W-6"><action name="ShowMenu" menu="late"/></keybind>
    <keybind key="W-7"><action name="ShowMenu" menu="outer"/></keybind>
    <keybind key="W-8"><action name="ShowMenu" menu="itemless"/></keybind>
    <keybind key="W-9"><action name="ShowMenu" menu="outer2"/></keybind>
  </keyboard>
</labwc_config>
EOF

cat > "$run/config/menu.xml" <<EOF
<?xml version="1.0"?>
<openbox_menu>
  <menu id="good" label="good" execute="sh $run/good.sh"/>
  <menu id="empty" label="empty" execute="true"/>
  <menu id="junk" label="junk" execute="echo hello"/>
  <menu id="broken" label="broken" execute="echo '&lt;openbox_pipe_menu&gt;&lt;item'"/>
  <menu id="silent" label="silent" execute="sleep 6"/>
  <menu id="itemless" label="itemless" execute="echo '&lt;openbox_pipe_menu/&gt;'"/>
  <menu id="late" label="late" execute="sh $run/late.sh"/>
  <menu id="outer" label="outer">
    <menu id="inner" label="inner" execute="true"/>
  </menu>
  <menu id="outer2" label="outer2">
    <item label="first"><action name="Execute" command="true"/></item>
    <menu id="inner2" label="inner2" execute="sh $run/itemless.sh"/>
  </menu>
</openbox_menu>
EOF

cat > "$run/scenario.sh" <<'EOF'
exec > "$RUN/out" 2>&1
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fi; }
sup() { wtype -M logo -k "$1" -m logo; sleep 0.6; }
esc() { wtype -k Escape; sleep 0.6; }
# "runs" when Super+X runs now, "swallowed" when a menu takes it
runs() {
	before=$(cat "$RUN/marks" 2>/dev/null | wc -l)
	sup x; sleep 0.4
	if [ "$(cat "$RUN/marks" 2>/dev/null | wc -l)" -gt "$before" ]; then echo runs; else echo swallowed; fi
}
sleep 1
check "a binding runs with no menu" "runs" "$(runs)"
sup 1; sleep 0.5
check "a working pipe menu opens and holds the input" "swallowed" "$(runs)"
esc
check "Escape closes it" "runs" "$(runs)"
sup 2; sleep 0.5
check "a pipe menu printing nothing gives the input back" "runs" "$(runs)"
sup 3; sleep 0.5
check "a pipe menu printing no XML gives the input back" "runs" "$(runs)"
sup 4; sleep 0.5
check "a pipe menu printing broken XML gives the input back" "runs" "$(runs)"
sup 8; sleep 0.5
check "a pipe menu with no items gives the input back" "runs" "$(runs)"
sup 5; sleep 4.5
check "a pipe menu that does not answer gives the input back" "runs" "$(runs)"
sup 6; esc
check "Escape before a slow pipe menu answers gives the input back" "runs" "$(runs)"
sleep 2.5 # the late answer comes and goes
# the static menu opens with nothing selected: Down selects "inner", Right opens it
sup 7; wtype -k Down; sleep 0.3; wtype -k Right; sleep 1
check "a pipe menu failing under a static menu leaves that menu open" "swallowed" "$(runs)"
esc
check "and Escape closes it" "runs" "$(runs)"
# Down selects "first", Down again "inner2" (its program runs), Up and Down select it again
sup 9; wtype -k Down; sleep 0.3; wtype -k Down; sleep 1; wtype -k Up; sleep 0.3; wtype -k Down; sleep 1
check "a pipe menu with no items under a static menu runs its program once" "1" \
	"$(cat "$RUN/itemless-runs" 2>/dev/null | wc -l)"
esc
echo DONE
labwc --exit
EOF

rc=0
timeout 120 stdbuf -o0 labwc -C "$run/config" -s "sh $run/scenario.sh" > "$run/log" 2>&1 || rc=$?
[ "$rc" != 124 ] || echo "pipe menu test: no end within 120 s"
echo "--- pipemenu"
cat "$run/out"
if [ "$rc" != 0 ] || ! grep -q '^DONE' "$run/out" || grep -q '^FAIL' "$run/out"; then
	echo "pipe menu test failed (labwc exit $rc); last lines of the labwc log:"
	grep -v -e '^ ' -e '^$' "$run/log" | tail -n 20
	exit 1
fi
