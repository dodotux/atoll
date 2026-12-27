# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of the names the installed compositor goes by. Atoll is a fork of labwc and installs beside it, so
# nothing it installs, reads or sets may be labwc's. Run by test.sh after pipemenu.sh, with its environment
# (headless, software GLES2).
#   - atoll --version names Atoll's version, the labwc release under it and the commit it was built from
#     (ATOLL_COMMIT, given by tools/ci-build.sh, which builds from git archive; empty: none is expected).
#     The two versions are read from meson.build. Built from a clone, the commit comes from git, with -dirty
#     when the clone has changes, and never from a repository the files were only copied into: read from the
#     build files of a meson setup on a copy of the tree.
#   - atoll --help names the program.
#   - The configuration is read from ~/.config/atoll, else from /etc/xdg/atoll, and never from labwc's
#     directories beside them: an autostart file in each writes its name. The root element of rc.xml is
#     atoll_config; labwc_config and openbox_config are taken too, so the files of both work, and any other
#     root is not.
#   - A program it starts has ATOLL_PID, the process atoll --exit and --reconfigure signal, and ATOLL_VER,
#     and no variable of labwc's. The variables the program knows are the eight of ATOLL_VARS below, read
#     from its strings, and each of them does its work.
#   - The session is called Atoll, in XDG_CURRENT_DESKTOP when nothing named it before and in the session
#     file of the login screen, and the portals file is installed under that name in lower case, as
#     xdg-desktop-portal looks it up. A name set before is kept. The systemd unit that marks the session
#     is installed.
#   - Super+Return, one of the default key bindings, starts atoll-sensible-terminal; an error in rc.xml and
#     a prompt are shown by atoll-nag. Terminal in the default root menu starts the same terminal, and that
#     menu speaks the user's language. A window without an icon gets one when rc.xml names no icon theme.
#   - The strings of the installed programs name labwc only where a format does (the theme directory, the
#     root element), as the release Atoll stands on, and as names from the source in assertions.
#   - The samples include xinitrc. No file of meson install has labwc's name, and the installed texts name labwc only where they mean it.
#     ATOLL_ROOT, given by tools/ci-build.sh, is the plain build installed into a directory of its own.
# Not seen here: the title and the app id of the window Atoll opens in when it runs inside another
# compositor. wlroots sends them with the first frame, and on software GLES2 there is none.
# Exit status 0 when every check passes, 2 when it could not test.
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
run=$(mktemp -d)
result=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; result=1; fi; }

echo "--- names, version"
version=$(sed -n "/^project(/,/^)/s/^  version: '\(.*\)',\$/\1/p" "$root/meson.build")
base=$(sed -n "s/^labwc_base = '\(.*\)'\$/\1/p" "$root/meson.build")
if [ -z "$version" ] || [ -z "$base" ]; then echo "names: no version or no labwc_base in meson.build" >&2; exit 2; fi
short=$(printf '%.12s' "${ATOLL_COMMIT:-}")
check "atoll --version names the version, the labwc release and the commit" \
	"atoll $version (labwc $base${short:+, $short})" "$(atoll --version | head -n 1)"
check "atoll --version: the second line says what is built in" "+xwayland +nls +rsvg +libsfdo wlroots" \
	"$(atoll --version | sed -n '2s/-[0-9.]*$//p')"
check "atoll --help names the program" "Usage: atoll [options...]" "$(atoll --help | head -n 1)"

# The clone: the files of the tree in a repository of their own, with data/commit as git keeps it. Outside
# the tree git would find no repository, or another project's.
g() { git -C "$run/clone" -c user.name=test -c user.email=test@example.org -c commit.gpgsign=false "$@"; }
# <build directory> [directory in the clone]: the base and commit the build is given, on one line
given() {
	meson setup "$1" "$run/clone${2:-}" > "$run/setup.log" 2>&1 || { tail -n 5 "$run/setup.log"; return; }
	sed -n 's/.*DATOLL_BASE="\([^"]*\)".*/\1/p' "$1/build.ninja" | tr -d '$' | sort -u
}
cp -r "$root" "$run/clone"
rm -rf "$run/clone/.git" # a worktree's names the repository it belongs to
# shellcheck disable=SC2016 # git's own placeholder
printf '$Format:%%H$\n' > "$run/clone/data/commit"
if ! { git init -q "$run/clone" && g add -A && g commit -q -m "a clone"; }; then
	echo "names: could not make the clone" >&2
	exit 2
fi
head=$(g rev-parse --short=12 HEAD)
check "built from a clone, the commit comes from git" "labwc $base, $head" "$(given "$run/b1")"
echo >> "$run/clone/README.md"
check "built from a clone with changes, the commit says so" "labwc $base, $head-dirty" "$(given "$run/b2")"
g add -A && g commit -q -m "more"
mkdir "$run/clone/inner" && (cd "$root" && tar -cf - --exclude=.git .) | tar -xf - -C "$run/clone/inner"
cp "$run/clone/data/commit" "$run/clone/inner/data/commit"
check "files copied into another repository do not take its commit" "labwc $base" "$(given "$run/b3" /inner)"

# <name=value...>: the installed compositor with these variables and no -C, until its startup command,
# $run/look.sh, is done
export HOME="$run/home"
unset XDG_CONFIG_HOME XDG_CONFIG_DIRS
start() {
	rc=0
	env "$@" timeout 60 stdbuf -o0 atoll -d -s "sh $run/look.sh" > "$run/log" 2>&1 || rc=$?
	[ "$rc" = 0 ] && return
	echo "FAIL the compositor exits with 0 (exit $rc); last lines of its log:"
	tail -n 15 "$run/log"
	result=1
}

echo "--- names, configuration"
printf 'sleep 0.5\natoll --exit\n' > "$run/look.sh"
for d in "$HOME/.config" /etc/xdg; do
	for n in atoll labwc; do
		mkdir -p "$d/$n"
		echo "echo $d/$n >> $run/read" > "$d/$n/autostart"
	done
done
start RUN="$run"
check "the user's configuration is ~/.config/atoll" "$HOME/.config/atoll" "$(cat "$run/read" 2>/dev/null)"
rm -rf "$run/read" "$HOME/.config/atoll"
start RUN="$run"
check "without it, the system's in /etc/xdg/atoll" /etc/xdg/atoll "$(cat "$run/read" 2>/dev/null)"
rm -rf /etc/xdg/atoll /etc/xdg/labwc "$HOME/.config/labwc"
mkdir -p "$HOME/.config/atoll"
# <root element>: how the parser names a setting under it
node() {
	echo "<$1><core><gap>7</gap></core></$1>" > "$HOME/.config/atoll/rc.xml"
	start ATOLL_DEBUG_CONFIG_NODENAMES=1
	grep '^gap' "$run/log"
}
for r in atoll labwc openbox; do
	check "the root element ${r}_config is taken" "gap.core: 7" "$(node "${r}_config")"
done
check "another root element is not" "gap.core.other_config: 7" "$(node other_config)"
rm "$HOME/.config/atoll/rc.xml"

echo "--- names, environment"
# shellcheck disable=SC2016 # look.sh expands them
printf '%s\n' 'env > '"$run/env" 'cat /proc/$ATOLL_PID/comm > '"$run/comm" 'atoll --exit' > "$run/look.sh"
start RUN="$run"
var() { sed -n "s/^$1=//p" "$run/env"; }
check "ATOLL_PID is the compositor's" atoll "$(cat "$run/comm" 2>/dev/null)"
check "ATOLL_VER is its version" "$version" "$(var ATOLL_VER)"
check "a program gets no variable of labwc's" "" "$(grep -i labwc "$run/env")"
ATOLL_VARS="ATOLL_DEBUG_CONFIG_NODENAMES ATOLL_DEBUG_DIR_CONFIG_AND_THEME ATOLL_DEBUG_KEY_STATE
ATOLL_DEBUG_LIBSFDO ATOLL_FALLBACK_OUTPUT ATOLL_PID ATOLL_UPDATE_ACTIVATION_ENV ATOLL_VER"
check "the variables it knows" "$(echo "$ATOLL_VARS" | tr '\n' ' ')" \
	"$(strings -d "$(command -v atoll)" | grep -E '^(ATOLL|LABWC)_[A-Z_]+$' | sort -u | tr '\n' ' ')"
# Each of the others does its work: what the log holds with and without the switch.
# A window that takes the focus: the keys are looked at when they are handed to one.
printf 'python3 -I %s focus 300 200 &\nsleep 0.7\natoll --exit\n' "$here/sized-window.py" > "$run/look.sh"
logged() { if grep -qF -- "$1" "$run/log"; then echo yes; else echo no; fi; }
debug() { echo "paths $(logged "$HOME/.config/atoll/menu.xml") keys $(logged 'before - pressed') sfdo $(logged '[sfdo-')"; }
start RUN="$run"
check "without a debug switch, none of their output" "paths no keys no sfdo no" "$(debug)"
start RUN="$run" ATOLL_DEBUG_DIR_CONFIG_AND_THEME=1
check "ATOLL_DEBUG_DIR_CONFIG_AND_THEME prints the paths" "paths yes keys no sfdo no" "$(debug)"
start RUN="$run" ATOLL_DEBUG_KEY_STATE=1
check "ATOLL_DEBUG_KEY_STATE prints the keys" "paths no keys yes sfdo no" "$(debug)"
start RUN="$run" ATOLL_DEBUG_LIBSFDO=1
check "ATOLL_DEBUG_LIBSFDO logs libsfdo" "paths no keys no sfdo yes" "$(debug)"
printf 'wlr-randr > %s\natoll --exit\n' "$run/outputs" > "$run/look.sh"
start WLR_HEADLESS_OUTPUTS=0 ATOLL_FALLBACK_OUTPUT=NOOP-names
check "ATOLL_FALLBACK_OUTPUT names an output when there is none" NOOP-names "$(sed -n '1s/ .*//p' "$run/outputs")"
# The activation environment: stand-ins for the programs that are told of it.
mkdir "$run/bin"
for p in systemctl dbus-update-activation-environment; do
	printf '#!/bin/sh\necho "%s $*" >> %s\n' "$p" "$run/told" > "$run/bin/$p"
	chmod +x "$run/bin/$p"
done
echo 'atoll --exit' > "$run/look.sh"
start PATH="$run/bin:$PATH" DBUS_SESSION_BUS_ADDRESS=none ATOLL_UPDATE_ACTIVATION_ENV=1
vars="WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XCURSOR_SIZE XCURSOR_THEME XDG_SESSION_TYPE ATOLL_PID ATOLL_VER"
check "ATOLL_UPDATE_ACTIVATION_ENV hands its variables to D-Bus and systemd" \
	"dbus-update-activation-environment $vars|systemctl --user import-environment $vars" \
	"$(head -n 2 "$run/told" 2>/dev/null | tr '\n' '|' | sed 's/|$//')"
rm "$run/told"
start PATH="$run/bin:$PATH" DBUS_SESSION_BUS_ADDRESS=none ATOLL_UPDATE_ACTIVATION_ENV=0
check "ATOLL_UPDATE_ACTIVATION_ENV=0 tells nobody" "" "$(cat "$run/told" 2>/dev/null)"
printf '%s\n' 'env > '"$run/env" 'atoll --exit' > "$run/look.sh"

echo "--- names, session"
data=$(dirname "$(dirname "$(command -v atoll)")")/share
start -u XDG_CURRENT_DESKTOP
name=$(var XDG_CURRENT_DESKTOP)
check "the session is called Atoll" Atoll "$name"
start XDG_CURRENT_DESKTOP=Other
check "a name set before is kept" Other "$(var XDG_CURRENT_DESKTOP)"
check "the session file names it the same" "Atoll atoll" \
	"$(sed -n 's/^DesktopNames=//p; s/^Exec=//p' "$data/wayland-sessions/atoll.desktop" | sort | tr '\n' ' ' | sed 's/ $//')"
check "the portals file is found by that name" "default=wlr;*" \
	"$(grep '^default=' "$data/xdg-desktop-portal/$(echo "${name:-none}" | tr '[:upper:]' '[:lower:]')-portals.conf")"
check "the example environment file names it the same" "$name" \
	"$(sed -n 's/^# XDG_CURRENT_DESKTOP=//p' "$(dirname "$data")/share/doc/atoll/environment")"
check "the user unit of the session" "Description=Atoll session" \
	"$(grep '^Description=' /usr/lib/systemd/user/atoll-session.target)"

echo "--- names, helpers"
# The dialogs on the screen, by their command lines
cat > "$run/look.sh" <<'LOOK'
nags() { for p in /proc/[0-9]*; do [ "$(cat "$p/comm" 2>/dev/null)" = atoll-nag ] && tr '\0' ' ' < "$p/cmdline" && echo; done; }
wait_for() { i=0; while ! "$@" && [ $i -lt 40 ]; do sleep 0.1; i=$((i + 1)); done; }
wtype -M logo -k Return -m logo
wait_for test -s "$RUN/terminal"
nag() { nags | grep -q "$1"; }
wait_for nag 'Config errors'
nags > "$RUN/nag-errors"
wtype -M logo -k p -m logo
wait_for nag 'really'
nags > "$RUN/nag-prompt"
atoll --exit
LOOK
# The terminal: atoll-sensible-terminal runs $TERMINAL
printf '#!/bin/sh\necho started > %s\n' "$run/terminal" > "$run/term"
chmod +x "$run/term"
start RUN="$run" TERMINAL="$run/term"
check "Super+Return starts atoll-sensible-terminal" started "$(cat "$run/terminal" 2>/dev/null)"
cat > "$HOME/.config/atoll/rc.xml" <<'XML'
<atoll_config>
  <keyboard>
    <default/>
    <keybind key="W-p"><action name="If"><prompt message="really"/><then><action name="None"/></then></action></keybind>
    <keybind key="W-q"><action name="NoSuchAction"/></keybind>
  </keyboard>
</atoll_config>
XML
rm "$run/terminal"
start RUN="$run" TERMINAL="$run/term"
rm "$HOME/.config/atoll/rc.xml"
check "an error in rc.xml is shown by atoll-nag" 1 "$(grep -c 'Config errors detected' "$run/nag-errors")"
check "a prompt is shown by atoll-nag" 1 "$(grep -c 'message really' "$run/nag-prompt")"
# The catalogues of translations are installed under the name the program looks them up by: the default root
# menu, drawn in English twice and in German once.
mkdir "$run/locale"
localedef -i de_DE -f UTF-8 "$run/locale/de_DE.UTF-8" || { echo "names: could not make a German locale" >&2; exit 2; }
cat > "$run/look.sh" <<'LOOK'
wlrctl pointer move 400 300; wlrctl pointer click right; sleep 0.5
grim -t ppm "$RUN/menu-$SHOT.ppm"
atoll --exit
LOOK
start RUN="$run" SHOT=1
start RUN="$run" SHOT=2
start RUN="$run" SHOT=de LOCPATH="$run/locale" LANG=de_DE.UTF-8
same() { [ -s "$run/menu-1.ppm" ] && if cmp -s "$run/menu-1.ppm" "$run/menu-$1.ppm"; then echo same; else echo other; fi; }
check "the root menu speaks the user's language" "same other" "$(same 2) $(same de)"
# The first item of the root menu that is there without a menu.xml
cat > "$run/look.sh" <<'LOOK'
wlrctl pointer move 400 300; wlrctl pointer click right; sleep 0.3
wtype -k Down; wtype -k Return
i=0; while [ ! -s "$RUN/terminal" ] && [ $i -lt 40 ]; do sleep 0.1; i=$((i + 1)); done
atoll --exit
LOOK
rm -f "$run/terminal"
start RUN="$run" TERMINAL="$run/term"
check "Terminal in the root menu starts atoll-sensible-terminal" started "$(cat "$run/terminal" 2>/dev/null)"
printf 'python3 -I %s nameless 300 200 &\nsleep 1\natoll --exit\n' "$here/sized-window.py" > "$run/look.sh"
start RUN="$run"
check "a window without an icon gets one from the default icon theme" yes "$(logged 'loaded fallback icon')"
check "atoll-nag --version names the program" "atoll-nag $version" "$(atoll-nag --version)"
atoll-nag --version > /dev/null; check "atoll-nag --version exits with 0" 0 $?
for p in atoll atoll-nag; do
	check "the strings of $p name labwc only where they may" "" \
		"$(strings -d "$(command -v $p)" | grep -iE 'labwc|labnag|lab-sens' |
			grep -vxF -e '%s/%s/%s/labwc/%s' -e .labwc_config -e "labwc $base${short:+, $short}" \
				-e build_theme_path_labwc -e ../clients/labnag.c -e ../../src/clients/labnag.c -e ../../../src/clients/labnag.c)"
done

echo "--- names, installed files"
files() { (cd "$ATOLL_ROOT" && find . -type f | sort); }
if [ -z "${ATOLL_ROOT:-}" ] || ! files | grep -q '/bin/atoll$'; then
	echo "names: ATOLL_ROOT does not name an installed tree" >&2
	exit 2
fi
check "the sample of xinitrc, which the README beside it names, is installed" 1 "$(files | grep -c '/doc/atoll/xinitrc$')"
check "no installed file has labwc's name" "" "$(files | grep -iE 'labwc|labnag|lab-sens')"
# What a text may say: the theme directory, the other root elements, a version or a link of labwc's, and
# that Atoll is its fork. Programs are read above, catalogues of translations are labwc's;
# the escapes of a man page are dropped.
allowed='<theme-name>/labwc/$|<labwc_config> and <openbox_config>|labwc 0\.[0-9]+\.[0-9]+|//github\.com/labwc/labwc/|//labwc\.github\.io/|a fork of labwc'
check "the installed texts name labwc only where they mean it" "" "$(cd "$ATOLL_ROOT" &&
	grep -rniE --exclude='*.mo' --exclude-dir=bin 'labwc|labnag|lab-sens' . |
	sed 's/\\&//g; s/\\-/-/g' | grep -vE "$allowed")"
exit $result
