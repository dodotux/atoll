#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Atoll's own checks of its files, the ones that take seconds and need no build. The pre-commit hook
# (.githooks/pre-commit-repo) runs them on what a commit changes, read from the snapshot of the index; a
# merge of a labwc release goes through the same hook (pre-merge-commit). lint.yml runs them on every file
# of the tree:
#   - no C source or header includes the wlroots scene header, <wlr/types/wlr_scene.h>: Atoll renders its
#     scene graph with SceneFX, which exports the same wlr_scene_* API, and a file that saw the wlroots
#     header would build against the wrong structures. A labwc release that brings the include back is
#     refused until the merge includes <scenefx/types/wlr_scene.h> instead (docs/merging-labwc.md);
#   - a file of ours in the program carries an SPDX line (SPDX-License-Identifier:) in its first 12 lines:
#     under src/, include/, clients/, protocols/, data/, t/ and tests/ every C source and header, meson
#     file, script (by its #! line or by .sh, .py), XML, template (.in) and desktop entry, and the top
#     meson.build and meson_options.txt. A file of labwc's, one the foreign commits hold at that path, is
#     left as labwc wrote it. tools/, .githooks/, scripts/ and the workflows are left out: most of tools/
#     is the check core, whose own tests commit files without the line.
# The paths come on stdin, one a line, relative to ROOT; a path that is not there was deleted and is
# skipped. A name git quotes (it starts with ") is refused: name files in plain ASCII. FOREIGN is a commit
# of the foreign branch (tools/foreign-history.sh ref, base); with none, every file is ours.
#
# Usage: git ls-files | tools/check-atoll.sh ROOT [FOREIGN...]
# Exit: 0 passed, 1 refused (said why on stderr), 2 could not check (bad usage, a foreign commit git
# does not know).
set -eu
export LC_ALL=C
die() { echo "check-atoll: $*" >&2; exit 2; }
[ "$#" -ge 1 ] || die "usage: tools/check-atoll.sh ROOT [FOREIGN...], the paths on stdin"
root=$1
shift
[ -d "$root" ] || die "no directory $root"
for c in "$@"; do
	git rev-parse -q --verify "$c^{commit}" >/dev/null || die "the foreign commit $c is not in this repository: checked nothing"
done
bad=0
refuse() { echo "check-atoll: $*" >&2; bad=1; }

# foreign PATH: true when one of the foreign commits holds a file at PATH.
foreign() {
	p=$1
	shift
	for c in "$@"; do
		git cat-file -e "$c:$p" 2>/dev/null && return 0
	done
	return 1
}

while IFS= read -r f; do
	case $f in
	'') continue ;;
	'"'*) die "a file name git quotes ($f): name files in plain ASCII; checked nothing" ;;
	esac
	p=$root/$f
	[ -f "$p" ] || continue
	case $f in
	*.c | *.h)
		if grep -q -E '^[[:space:]]*#[[:space:]]*include[[:space:]]*[<"]wlr/types/wlr_scene\.h[>"]' "$p"; then
			refuse "$f: includes the wlroots scene header; include <scenefx/types/wlr_scene.h> instead"
		fi
		;;
	esac
	kind=
	case $f in
	meson.build | meson_options.txt | meson.options) kind=source ;;
	src/* | include/* | clients/* | protocols/* | data/* | t/* | tests/*)
		case $f in
		*.c | *.h | *.sh | *.py | *.xml | *.in | *.desktop | */meson.build) kind=source ;;
		*) if head -c 2 "$p" | grep -q '^#!'; then kind=source; fi ;;
		esac
		;;
	esac
	if [ "$kind" = source ] && ! head -n 12 "$p" | grep -q 'SPDX-License-Identifier: ' && ! foreign "$f" "$@"; then
		refuse "$f: no SPDX-License-Identifier line in its first 12 lines"
	fi
done
[ "$bad" = 0 ]
