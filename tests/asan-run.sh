# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Headless runs of a build with AddressSanitizer and UndefinedBehaviorSanitizer (tools/ci-build.sh).
# First three short ones. In each the compositor starts on software GLES2 (Mesa llvmpipe) and opens a foot
# window with server-side decorations, rounded corners and a shadow, and a screenshot is taken:
#   window    then it exits;
#   overview  then the desktop overview is opened, which dims the white background, and it exits with the
#             overview still open;
#   lock      then the session is locked three times by lock-surface.py, whose lock surface is gone together
#             with its first frame: destroyed, unlocked, and its client dropped; a last lock is unlocked as
#             usual, and it exits.
# A run passes when the window was there, the compositor exits with 0 and neither sanitizer reported
# anything: a memory error or undefined behaviour stops it at once (halt_on_error), a leak fails the exit,
# but those tests/lsan.supp names. The same environment as tests/test.sh, which explains the software
# cursor.
#
# Then the tests of the installed program, workspaces.sh, outputs.sh, keyboard.sh, pipemenu.sh, popups.sh and focus.sh, on the
# sanitized one, all at once. Each looks at the exit status of the compositor in every run, and a report of
# the sanitizers, a leak too, makes that a failure.
#
# Usage: sh tests/asan-run.sh BUILD   BUILD: the meson build directory that holds the sanitized program
# Exit: 0 passed, 1 failed, 2 could not run (no /dev/udmabuf in CI, no program).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
build=${1:?usage: sh tests/asan-run.sh BUILD}
prog=$build/atoll
[ -x "$prog" ] || { echo "asan-run: no program at $prog" >&2; exit 2; }
if [ ! -e /dev/udmabuf ]; then
	if [ "${CI:-}" = true ]; then
		echo "asan-run: no /dev/udmabuf in this container, and CI must render" >&2
		exit 2
	fi
	echo "asan-run: skipped, no /dev/udmabuf in this container"
	exit 0
fi
run=$(mktemp -d)
mkdir "$run/config" "$run/xdg"
chmod 700 "$run/xdg"
export XDG_RUNTIME_DIR="$run/xdg" WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=gles2 \
	WLR_RENDERER_FORCE_SOFTWARE=1 WLR_NO_HARDWARE_CURSORS=1 LANG=C.UTF-8
export ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 \
	LSAN_OPTIONS="suppressions=$here/lsan.supp:print_suppressions=0"
cat > "$run/config/rc.xml" <<'XML'
<?xml version="1.0"?>
<atoll_config>
  <core><decoration>server</decoration></core>
  <theme><cornerRadius>12</cornerRadius><dropShadows>yes</dropShadows></theme>
  <keyboard>
    <keybind key="C-A-Up"><action name="ToggleDesktopOverview"/></keybind>
  </keyboard>
</atoll_config>
XML
cat > "$run/startup.sh" <<SH
swaybg -c ffffff 2>/dev/null &
foot --app-id asan-win sh -c 'sleep 60' &
windows() { python3 -I $here/toplevels.py 2>/dev/null | wc -l; }
i=0
while [ "\$(windows)" -lt 1 ] && [ \$i -lt 60 ]; do
	sleep 0.5; i=\$((i + 1))
done
sleep 1
windows > $run/windows
grim -t ppm $run/screen.ppm
if [ "\$MODE" = overview ]; then
	wtype -M ctrl -M alt -k Up -m alt -m ctrl
	sleep 1
	grim -t ppm $run/overview.ppm
fi
if [ "\$MODE" = lock ]; then
	mkdir $run/ctl
	for how in vanish unlock kill show; do
		rm -f $run/ctl/unlock
		python3 -I $here/lock-surface.py \$how $run/ctl >> $run/locks &
		sleep 1
		touch $run/ctl/unlock
		wait \$!
	done
fi
$prog --exit
SH
# The brightness at the bottom right of a screenshot, clear of the window and the overview's strip.
luma() { python3 -I "$here/check-shot.py" luma "$1" 1240 700 2>/dev/null || echo none; }
result=0
for MODE in window overview lock; do
	rm -f "$run/windows" "$run/screen.ppm" "$run/overview.ppm"
	rc=0
	bad=0
	fail() { echo "FAIL the sanitized build, $MODE: $*"; bad=1; }
	MODE=$MODE timeout 180 "$prog" -d -C "$run/config" -s "sh $run/startup.sh" > "$run/log" 2>&1 || rc=$?
	grep -q 'Creating scenefx FX renderer' "$run/log" || fail "renders with SceneFX"
	n=$(cat "$run/windows" 2>/dev/null) || n=none
	[ "$n" = 1 ] || fail "opens one window (counted: $n)"
	[ -s "$run/screen.ppm" ] || fail "is captured"
	if [ "$MODE" = overview ]; then
		before=$(luma "$run/screen.ppm") after=$(luma "$run/overview.ppm")
		case $before$after in
			*[!0-9]*) fail "shows the overview (brightness $before, then $after)" ;;
			*) [ "$before" -ge 200 ] && [ "$after" -lt 200 ] || fail "shows the overview (brightness $before, then $after)" ;;
		esac
	fi
	if [ "$MODE" = lock ]; then
		n=$(tr '\n' ' ' < "$run/locks" 2>/dev/null) || n=none
		[ "$n" = "shown shown dropped shown " ] || fail "is locked four times (the clients: $n)"
	fi
	if grep -q -E 'ERROR: (AddressSanitizer|LeakSanitizer)|runtime error:' "$run/log"; then
		fail "the sanitizers report nothing:"
		grep -E -A 30 'ERROR: (AddressSanitizer|LeakSanitizer)|runtime error:' "$run/log" | head -n 80
	fi
	[ "$rc" = 0 ] || fail "exits with 0 (exit $rc)"
	if [ "$bad" = 0 ]; then
		echo "ok   the sanitized build, $MODE: renders with SceneFX, opens a window, exits with 0 and the sanitizers report nothing"
	else
		echo "last lines of the log:"
		tail -n 40 "$run/log"
		result=1
	fi
done

# The other tests find the sanitized programs first in PATH: focus.sh shows atoll-nag as a panel.
mkdir "$run/bin"
ln -s "$(cd "$build" && pwd)/atoll" "$(cd "$build" && pwd)/clients/atoll-nag" "$run/bin/"
export PATH="$run/bin:$PATH"
# They start the compositor through stdbuf, whose preloaded library comes ahead of the sanitizer's.
export ASAN_OPTIONS="$ASAN_OPTIONS:verify_asan_link_order=0"
tests="workspaces outputs keyboard pipemenu popups focus"
for t in $tests; do
	mkdir -m 700 "$run/xdg-$t"
	{ XDG_RUNTIME_DIR="$run/xdg-$t" sh "$here/$t.sh" > "$run/$t.log" 2>&1 && : > "$run/$t.passed"; } &
done
wait
for t in $tests; do
	n=$(grep -c '^ok ' "$run/$t.log") || :
	if [ -e "$run/$t.passed" ] && [ "$n" -gt 0 ]; then
		echo "ok   the sanitized build, $t.sh: $n checks pass and the sanitizers report nothing"
	else
		echo "FAIL the sanitized build, $t.sh:"
		sed 's/^ok /passed /' "$run/$t.log"
		result=1
	fi
done
exit "$result"
