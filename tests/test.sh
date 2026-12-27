# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of the compositor's own behaviour, what it adds to labwc (ATOLL.md). Run by
# tools/ci-build.sh as root in a clean Debian container, after the compositor is installed into the
# system (meson install); the packages it needs are installed there by tools/ci-build.sh.
#   1. atoll links libscenefx-0.5, ahead of wlroots (they export the same wlr_scene_* symbols).
#   2. With /dev/udmabuf: atoll starts headless on software GLES2 (Mesa llvmpipe) with two foot
#      windows on a white background, one with server-side decorations and one with client-side
#      ones, then
#      - grim captures the screen, and check-shot.py checks that both windows have all four corners
#        rounded, are not cut and cast a soft shadow;
#      - toplevels.py lists the windows (ext-foreign-toplevel-list), grim -T captures each one
#        (ext-image-copy-capture with a toplevel source), and check-shot.py checks the size and
#        the rounded corners of each capture;
#      - atoll exits cleanly;
#      - workspaces.sh checks workspaces per output and dynamic workspaces, the slide
#        and the desktop overview;
#      - outputs.sh checks that a window taken to a smaller output fits it and gets its size
#        back;
#      - keyboard.sh checks the keyboard layout protocol, SetKeyboardLayout and <layoutOnLock>,
#        and that a lock takes the keyboard from the window under the overview, a launcher
#        and an open context menu, and outlives a lock surface gone with its first frame;
#      - pipemenu.sh checks that a root pipe menu that fails gives the input back;
#      - popups.sh checks that a popup an X11 program shows by itself leaves the keyboard alone;
#      - focus.sh checks that the keyboard and the pointer are where you expect them when a workspace or an
#        output goes away and at the start, and that a program lives through a broken window title;
#      - names.sh checks what the program calls itself.
#      Without the device this part is skipped, and says so; in CI that fails the run (exit 2).
#   Screenshots go to /test-out when the caller provides that directory.
#
# Software cursor (WLR_NO_HARDWARE_CURSORS=1): on the headless backend wlroots would draw the cursor
# into a "hardware" cursor buffer of its own, 10x16 from the udmabuf allocator, whose stride is
# width * 4 = 40 bytes; llvmpipe on x86 reads colour rows with aligned 16-byte loads and crashes on
# it (Mesa 26.1.6, wlroots 0.20.2; arm64 tolerates the unaligned rows). Not SceneFX: wlroots' own
# renderer crashes the same way. Found with labwc/tools/llvmpipe-probe of dodotux/dodotux (wlr:cursor-hw,
# gl:tex-small-dmabuf). A software cursor is drawn into the frame instead, so grim sees it too.
#
# Window sizes are multiples of 4: a window capture renders into a udmabuf buffer of exactly the
# window's size, and llvmpipe writes it in 4x4 tiles, past the end of the buffer when the height is
# not a multiple of 4. It crashes when that runs over the last page (stock labwc as well, on amd64
# and arm64). The decorated window captures as its content, 440x300; foot adds an invisible 5 px
# resize border around its client-side decorations, so the other window, 442x302, captures as
# 452x312.
prog=$(command -v atoll) || { echo "atoll is not installed: tested nothing" >&2; exit 2; }
libs=$(readelf -d "$prog" | sed -n 's/.*Shared library: \[\(.*\)\]/\1/p')
first=$(echo "$libs" | grep -E '^lib(scenefx|wlroots)' | head -n1)
case "$first" in
libscenefx-0.5*) echo "links $first ahead of wlroots" ;;
*) echo "atoll does not link libscenefx-0.5 ahead of wlroots:"; echo "$libs"; exit 1 ;;
esac

# On a developer's machine a missing device skips the rendering part; in CI (CI=true, which GitHub
# sets and tools/ci-build.sh passes in) it is a run that could not check, exit 2: a green job must
# mean the windows were drawn and looked at (docs/shell.md 35).
if [ ! -e /dev/udmabuf ]; then
	if [ "${CI:-}" = true ]; then
		echo "headless run not possible: no /dev/udmabuf in this container (the runner lacks it, or tools/ci-build.sh could not start a container with it), and CI must render" >&2
		exit 2
	fi
	echo "headless run skipped: no /dev/udmabuf in this container"
	exit 0
fi
here=$(dirname "$0")
run=$(mktemp -d)
mkdir "$run/config" "$run/xdg" "$run/shots"
chmod 700 "$run/xdg"
export XDG_RUNTIME_DIR="$run/xdg" WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=gles2 \
	WLR_RENDERER_FORCE_SOFTWARE=1 WLR_NO_HARDWARE_CURSORS=1 LANG=C.UTF-8

cat > "$run/config/rc.xml" <<'EOF'
<?xml version="1.0"?>
<atoll_config>
  <core><decoration>server</decoration></core>
  <theme><cornerRadius>12</cornerRadius><dropShadows>yes</dropShadows></theme>
  <windowRules>
    <windowRule identifier="ssd-win">
      <action name="MoveTo" x="120" y="140"/>
      <action name="ResizeTo" width="440" height="300"/>
    </windowRule>
    <windowRule identifier="csd-win">
      <action name="MoveTo" x="700" y="140"/>
      <action name="ResizeTo" width="442" height="302"/>
    </windowRule>
  </windowRules>
</atoll_config>
EOF
# One blue for title, border and terminal background, so a window is one blue area.
cat > "$run/config/themerc-override" <<'EOF'
border.width: 2
window.active.title.bg.color: #3060c0
window.inactive.title.bg.color: #3060c0
window.active.border.color: #3060c0
window.inactive.border.color: #3060c0
window.active.shadow.size: 30
window.inactive.shadow.size: 30
window.active.shadow.color: #000000a0
window.inactive.shadow.color: #000000a0
window.active.shadow.offset.y: 8
window.inactive.shadow.offset.y: 8
EOF
cat > "$run/startup.sh" <<EOF
swaybg -c '#ffffff' &
foot -o resize-by-cells=no -o colors-dark.background=3060c0 --app-id ssd-win sh -c 'sleep 120' &
foot -o resize-by-cells=no -o colors-dark.background=3060c0 -o csd.preferred=client \
	-o csd.color=ff3060c0 --app-id csd-win sh -c 'sleep 120' &
# Wait for both windows, then for them to be placed and drawn.
i=0
while [ "\$(python3 -I $here/toplevels.py 2>/dev/null | wc -l)" -lt 2 ] && [ \$i -lt 40 ]; do
	sleep 0.5; i=\$((i + 1))
done
sleep 2
grim -t ppm $run/shots/screen.ppm
grim $run/shots/screen.png
python3 -I $here/toplevels.py > $run/shots/toplevels.txt
while read -r id app; do grim -t ppm -T "\$id" $run/shots/\$app.ppm; done < $run/shots/toplevels.txt
atoll --exit
EOF

# headless: start atoll once; exit status 0 only for a clean run with the SceneFX renderer and
# all screenshots.
headless() {
	rm -f "$run/shots/"*
	rc=0
	timeout 90 atoll -d -C "$run/config" -s "sh $run/startup.sh" > "$run/log" 2>&1 || rc=$?
	renderer=$(grep -o 'GL renderer: .*' "$run/log" | head -n1)
	[ -d /test-out ] && cp "$run/shots/"* /test-out/ 2>/dev/null
	[ "$rc" = 0 ] && grep -q 'Creating scenefx FX renderer' "$run/log" \
		&& file "$run/shots/screen.png" 2>/dev/null | grep -q 'PNG image' \
		&& [ -s "$run/shots/ssd-win.ppm" ] && [ -s "$run/shots/csd-win.ppm" ]
}

if headless; then
	echo "headless run: $(file -b "$run/shots/screen.png") ($renderer)"
	echo "--- screenshot checks"
	ok=0
	python3 -I "$here/check-shot.py" screen "$run/shots/screen.ppm" 2 || ok=1
	python3 -I "$here/check-shot.py" capture "$run/shots/ssd-win.ppm" 440 300 || ok=1
	python3 -I "$here/check-shot.py" capture "$run/shots/csd-win.ppm" 452 312 || ok=1
	sh "$here/workspaces.sh" || ok=1
	sh "$here/outputs.sh" || ok=1
	sh "$here/keyboard.sh" || ok=1
	sh "$here/pipemenu.sh" || ok=1
	sh "$here/popups.sh" || ok=1
	sh "$here/focus.sh" || ok=1
	sh "$here/names.sh" || ok=1
	exit "$ok"
fi

set +e # from here on, report as much as possible
# shellcheck disable=SC2012 # a listing for a human to read, not parsed
echo "headless run failed (exit $rc), screenshots: $(ls "$run/shots" | tr '\n' ' ')"
echo "last lines of the atoll log:"
tail -n 40 "$run/log"
# In CI, run it again under gdb, with the debug symbols of SceneFX (the compositor is built with its own).
[ "${CI:-}" = true ] || exit 1
echo "--- backtrace"
export DEBIAN_FRONTEND=noninteractive
# shellcheck source=/dev/null # the container's own file
. /etc/os-release
echo "Types: deb
URIs: http://deb.debian.org/debian-debug
Suites: $VERSION_CODENAME-debug
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg" > /etc/apt/sources.list.d/debug.sources
apt-get update -qq
apt-get install -y -qq --no-install-recommends gdb >/dev/null
apt-get install -y -qq libscenefx-0.5-dbgsym >/dev/null 2>&1 || echo "(no SceneFX debug symbols)"
timeout 120 gdb --batch -ex run -ex 'bt full' \
	--args atoll -C "$run/config" -s "sh $run/startup.sh" 2>&1 | grep -v -E '^\[(New|Thread)' | tail -n 80
exit 1
