#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests of tools/check-atoll.sh: each case writes a few files into a throwaway tree, hands the script their
# names on stdin, with the commits of a throwaway foreign history when the case needs them, and expects its
# exit code (0 passed, 1 refused, 2 could not check) and, when given, a text in what it says.
#
# Usage: tools/test-check-atoll.sh
# Exit: 0 every case passed, 1 a case failed, 2 could not test.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
check=$root/tools/check-atoll.sh
command -v git >/dev/null || { echo "test-check-atoll: git is missing: tested nothing" >&2; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/test-check-atoll.XXXXXX") || { echo "test-check-atoll: cannot make a work directory" >&2; exit 2; }
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
failures=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; failures=$((failures + 1)); }
spdx='// SPDX-License-Identifier: GPL-2.0-or-later'

# The foreign history: one commit holding a C file and a header without an SPDX line, then a second (the
# release a merge brings) adding one more. Its own repository, as the clone's labwc branch would be.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX GIT_OBJECT_DIRECTORY
up=$work/up
git init -q "$up"
git -C "$up" config user.name test
git -C "$up" config user.email test@example.org
git -C "$up" config commit.gpgsign false
mkdir -p "$up/src" "$up/include"
printf 'int old;\n' >"$up/src/old.c"
printf '#pragma once\n' >"$up/include/old.h"
git -C "$up" add -A
git -C "$up" commit -q -m one
v1=$(git -C "$up" rev-parse HEAD)
printf 'int next;\n' >"$up/src/next.c"
git -C "$up" add -A
git -C "$up" commit -q -m two
v2=$(git -C "$up" rev-parse HEAD)
export GIT_DIR="$up/.git"

tree=
fresh() { tree=$(mktemp -d "$work/tree.XXXXXX"); }
put() { mkdir -p "$tree/$(dirname "$1")"; printf '%s\n' "$2" >"$tree/$1"; }
# <label> <want exit> <paths, one a line> [text the output must hold] [foreign commits...]
case_() {
	label=$1 want=$2 paths=$3 text=${4:-}
	shift 3
	[ "$#" = 0 ] || shift
	out=$(printf '%s\n' "$paths" | sh "$check" "$tree" "$@" 2>&1) && rc=0 || rc=$?
	if [ "$rc" = "$want" ] && { [ -z "$text" ] || printf '%s\n' "$out" | grep -qF -- "$text"; }; then ok "$label"
	else bad "$label (exit $rc, want $want): $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"; fi
}

echo "== the SPDX line"
fresh
put src/a.c "$spdx
int a;"
put include/a.h "/* SPDX-License-Identifier: GPL-2.0-or-later */"
put meson.build "# SPDX-License-Identifier: GPL-2.0-or-later"
put README.md "no licence line in a document"
case_ "sources with their SPDX line and a document without one: pass" 0 "src/a.c
include/a.h
meson.build
README.md"
put src/b.c "int b;"
case_ "a C source of ours without an SPDX line: refused" 1 "src/b.c" "src/b.c: no SPDX"
put include/b.h "#pragma once"
case_ "a header of ours without one: refused" 1 "include/b.h" "include/b.h: no SPDX"
for d in clients protocols data t tests; do
	put "$d/x.xml" "<x/>"
	case_ "an XML file of ours under $d/ without one: refused" 1 "$d/x.xml" "$d/x.xml: no SPDX"
done
put data/atoll.desktop "[Desktop Entry]"
case_ "a desktop entry of ours without one: refused" 1 "data/atoll.desktop" "no SPDX"
put tests/run "#!/bin/sh
exit 0"
case_ "a script known by its #! line, without one: refused" 1 "tests/run" "tests/run: no SPDX"
put src/sub/meson.build "executable('x', 'x.c')"
case_ "a meson.build in a subdirectory without one: refused" 1 "src/sub/meson.build" "no SPDX"
put meson_options.txt "option('x', type: 'boolean', value: true)"
case_ "meson_options.txt without one: refused" 1 "meson_options.txt" "no SPDX"
put src/late.c "int a;
int b;
int c;
int d;
int e;
int f;
int g;
int h;
int i;
int j;
int k;
int l;
$spdx"
case_ "an SPDX line below the first 12 lines: refused" 1 "src/late.c" "src/late.c: no SPDX"
put tools/x.sh "#!/bin/sh"
put scripts/y.sh "#!/bin/sh"
put .github/workflows/x.yml "name: x"
put .githooks/z "#!/bin/sh"
put x.c "int x;"
case_ "outside the program's directories, scripts, a workflow and a C file without one: pass" 0 "tools/x.sh
scripts/y.sh
.github/workflows/x.yml
.githooks/z
x.c"
put src/d.txt "a text file"
case_ "a text file under src/: pass" 0 "src/d.txt"
case_ "a deleted path: skipped" 0 "src/gone.c"
case_ "an empty line among the paths: skipped" 0 "
src/a.c"

echo "== the files of labwc"
fresh
put src/old.c "int old;"
put include/old.h "#pragma once"
case_ "files the foreign commit holds, without the line: left as labwc wrote them" 0 "src/old.c
include/old.h" "" "$v1"
put src/next.c "int next;"
case_ "a file only the second foreign commit holds: left as labwc wrote it" 0 "src/next.c" "" "$v1" "$v2"
case_ "a file no foreign commit given holds: ours, refused" 1 "src/next.c" "src/next.c: no SPDX" "$v1"
case_ "no foreign commit: every file is ours" 1 "src/old.c" "src/old.c: no SPDX"
case_ "a foreign commit git does not know: could not check" 2 "src/old.c" "is not in this repository" "$(printf '%040d' 0)"

echo "== the wlroots scene header"
fresh
put src/a.c "$spdx
#include <wlr/types/wlr_scene.h>"
case_ "a C source including the wlroots scene header: refused" 1 "src/a.c" "src/a.c: includes the wlroots scene header"
put include/a.h "$spdx
#  include \"wlr/types/wlr_scene.h\""
case_ "a header including it with quotes and blanks: refused" 1 "include/a.h" "include/a.h: includes the wlroots scene header"
put src/old.c "#include <wlr/types/wlr_scene.h>
int old;"
case_ "a file of labwc including it: refused all the same" 1 "src/old.c" "src/old.c: includes the wlroots scene header" "$v1"
put x.c "#include <wlr/types/wlr_scene.h>"
case_ "a C file outside the program's directories including it: refused" 1 "x.c" "x.c: includes"
put src/b.c "$spdx
#include <scenefx/types/wlr_scene.h>
/* not <wlr/types/wlr_scene.h>: SceneFX's */"
case_ "SceneFX's header, the wlroots one named in a comment: pass" 0 "src/b.c"
put src/c.py "# SPDX-License-Identifier: GPL-2.0-or-later
#include <wlr/types/wlr_scene.h>"
case_ "the include in a file that is not C: pass" 0 "src/c.py"

echo "== the labwc release"
# Two foreign commits more, saying a version as labwc's meson.build does, and an own meson.build.
theirs() {
	printf "project(\n  'labwc',\n  'c',\n  version: '%s',\n)\nx = dependency('x',\n  version: '9.9.9',\n)\n" "$1" >"$up/meson.build"
	git --work-tree="$up" add -A
	git --work-tree="$up" commit -q -m "$1"
	git rev-parse HEAD
}
r1=$(theirs 0.20.3)
r2=$(theirs 0.20.4)
base() { put meson.build "# SPDX-License-Identifier: GPL-2.0-only
project(
  'atoll',
  version: '0.1.0',
)
$1"; }
fresh
base "labwc_base = '0.20.3'"
case_ "labwc_base is the release of the foreign commit: pass" 0 "meson.build" "" "$r1"
case_ "during a merge, still the release before: pass" 0 "meson.build" "" "$r2" "$r1"
case_ "labwc_base left behind after a merge: refused" 1 "meson.build" "labwc_base is '0.20.3', the labwc release it stands on is 0.20.4 0.20.4" "$r2" "$r2"
case_ "no foreign commit: labwc_base is not judged" 0 "meson.build"
base "labwc_base = '9.9.9'"
case_ "a version of a dependency there is not the release: refused" 1 "meson.build" "labwc_base is '9.9.9'" "$r1"
base "# no base"
case_ "no labwc_base: refused" 1 "meson.build" "labwc_base is ''" "$r1"
put src/meson.build "# SPDX-License-Identifier: GPL-2.0-only"
case_ "a meson.build below the top: not asked for the release" 0 "src/meson.build" "" "$r1"
case_ "a foreign commit whose meson.build says no version: could not check" 2 "meson.build" "says no version" "$v1"

echo "== the files of labwc's repository"
mkdir -p "$up/.github/workflows"
printf 'name: theirs\n' >"$up/.github/workflows/new.yml"
printf 'name: build of theirs\n' >"$up/.github/workflows/build.yml"
: >"$up/.github/empty"
git --work-tree="$up" add -A
git --work-tree="$up" commit -q -m workflows
w=$(git rev-parse HEAD)
fresh
put .github/workflows/new.yml "name: theirs"
put .github/workflows/build.yml "name: ours"
put .github/workflows/lint.yml "name: ours"
: >"$tree/.github/empty"
case_ "a workflow of labwc's as it is: refused" 1 ".github/workflows/new.yml" "new.yml: labwc's own file" "$w"
case_ "an empty file of labwc's there: refused" 1 ".github/empty" "empty: labwc's own file" "$w"
case_ "a workflow of ours where labwc has one, and one it does not have: pass" 0 ".github/workflows/build.yml
.github/workflows/lint.yml" "" "$w"
: >"$tree/.github/ours"
case_ "an empty file labwc does not have: pass" 0 ".github/ours" "" "$w"
case_ "the workflow brought by the second foreign commit: refused" 1 ".github/workflows/new.yml" "labwc's own file" "$v1" "$w"
mkdir -p "$tree/src"; cp "$up/src/old.c" "$tree/src/old.c"
case_ "a source of labwc's as it is: pass" 0 "src/old.c" "" "$w"

echo "== usage"
fresh
put '"src/q.c' "int q;"
case_ "a name git quotes: could not check" 2 '"src/q.c' "plain ASCII"
out=$(sh "$check" 2>&1 </dev/null) && rc=0 || rc=$?
if [ "$rc" = 2 ]; then ok "no ROOT: could not check"; else bad "no ROOT: could not check (exit $rc, want 2): $out"; fi
out=$(sh "$check" "$work/none" 2>&1 </dev/null) && rc=0 || rc=$?
if [ "$rc" = 2 ]; then ok "a ROOT that is not there: could not check"; else bad "a ROOT that is not there: could not check (exit $rc, want 2): $out"; fi

echo "$failures failed"
[ "$failures" = 0 ]
