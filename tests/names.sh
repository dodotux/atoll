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
#     when the clone has changes: read from the build files of a meson setup on a copy of the tree.
#   - atoll --help names the program.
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
# <build directory>: the base and commit the build is given, on one line
given() {
	meson setup "$1" "$run/clone" > "$run/setup.log" 2>&1 || { tail -n 5 "$run/setup.log"; return; }
	sed -n 's/.*DATOLL_BASE="\([^"]*\)".*/\1/p' "$1/build.ninja" | tr -d '$' | sort -u
}
cp -r "$root" "$run/clone"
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
exit $result
