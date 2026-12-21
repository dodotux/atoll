# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# A short headless run of a build with AddressSanitizer and UndefinedBehaviorSanitizer (tools/ci-build.sh):
# the compositor starts on software GLES2 (Mesa llvmpipe), opens a foot window with server-side
# decorations, rounded corners and a shadow, takes a screenshot and exits. It passes when the compositor
# exits with 0 after the window was drawn and neither sanitizer reported anything: a memory error or
# undefined behaviour stops it at once (halt_on_error), a leak fails the exit, but those tests/lsan.supp
# names. The same environment as tests/test.sh, which explains the software cursor.
#
# Usage: sh tests/asan-run.sh BUILD   BUILD: the meson build directory that holds the sanitized program
# Exit: 0 passed, 1 failed, 2 could not run (no /dev/udmabuf in CI, no program).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
build=${1:?usage: sh tests/asan-run.sh BUILD}
prog=$build/labwc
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
<labwc_config>
  <core><decoration>server</decoration></core>
  <theme><cornerRadius>12</cornerRadius><dropShadows>yes</dropShadows></theme>
</labwc_config>
XML
cat > "$run/startup.sh" <<SH
foot --app-id asan-win sh -c 'sleep 60' &
i=0
while [ "\$(python3 -I $here/toplevels.py 2>/dev/null | wc -l)" -lt 1 ] && [ \$i -lt 60 ]; do
	sleep 0.5; i=\$((i + 1))
done
sleep 1
grim -t ppm $run/screen.ppm
$prog --exit
SH
rc=0
timeout 180 "$prog" -d -C "$run/config" -s "sh $run/startup.sh" > "$run/log" 2>&1 || rc=$?
bad=0
grep -q 'Creating scenefx FX renderer' "$run/log" || { echo "FAIL the sanitized build renders with SceneFX"; bad=1; }
[ -s "$run/screen.ppm" ] || { echo "FAIL the sanitized build drew a window and was captured"; bad=1; }
if grep -q -E 'ERROR: (AddressSanitizer|LeakSanitizer)|runtime error:' "$run/log"; then
	echo "FAIL the sanitizers reported nothing:"
	grep -E -A 30 'ERROR: (AddressSanitizer|LeakSanitizer)|runtime error:' "$run/log" | head -n 80
	bad=1
fi
[ "$rc" = 0 ] || { echo "FAIL the sanitized build exits with 0 (exit $rc)"; bad=1; }
if [ "$bad" = 0 ]; then
	echo "ok   the sanitized build renders with SceneFX, draws a window, exits with 0 and the sanitizers report nothing"
	exit 0
fi
echo "last lines of the log:"
tail -n 40 "$run/log"
exit 1
