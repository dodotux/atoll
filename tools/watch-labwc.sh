#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tells when labwc has a release Atoll neither stands on nor skips (.github/workflows/watch.yml, every day).
# The X.Y.Z tags of labwc's repository (foreign-source in checks.conf) are compared with two lines of
# meson.build: labwc_base, the release under Atoll, and labwc_skipped, the ones we chose not to merge. The
# newest release above the base that is not skipped has an issue, and it is open. What a person decides is
# written there, never read from an issue: a closed issue is opened again until the release is merged or
# skipped. Every other open issue under the label watch-labwc, which belongs to the watch, is closed. By
# version, not by what the branch labwc holds: some old releases of labwc were made beside its main line and
# are on no branch.
#
# Only a tag of three numbers is ever read or printed, so no text from outside reaches the log or an issue.
#
# Usage: tools/watch-labwc.sh
# Exit: 0 done, 2 could not tell or gh failed (labwc's repository did not answer, or has no tag of
# labwc_base): no issue is opened or closed on a guess.
# Needs git and gh, authenticated (CI: GH_TOKEN with issues: write, GH_REPO).
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
die() { echo "watch-labwc: $*" >&2; exit 2; }
for t in git gh; do command -v "$t" >/dev/null || die "$t is missing: changed nothing"; done
base=$(sed -n "s/^labwc_base = '\([0-9]*\.[0-9]*\.[0-9]*\)'\$/\1/p" "$root/meson.build")
[ -n "$base" ] || die "meson.build says no labwc_base: changed nothing"
# One line, as ['0.20.4', '0.20.5'], or [] for none.
v="'[0-9]+\.[0-9]+\.[0-9]+'"
grep -Eqx "labwc_skipped = \[($v(, $v)*)?\]" "$root/meson.build" ||
	die "meson.build says no labwc_skipped, a list of releases on one line: changed nothing"
skipped=$(sed -n "s/^labwc_skipped = \[\(.*\)\]\$/\1/p" "$root/meson.build" | tr -d "',")
source=$(sh "$root/tools/checks-conf.sh" foreign-source) || die "could not read checks.conf (above): changed nothing"
[ -n "$source" ] || die "checks.conf names no foreign-source: changed nothing"
work=$(mktemp -d "${TMPDIR:-/tmp}/watch-labwc.XXXXXX") || die "cannot make a work directory"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP

GIT_TERMINAL_PROMPT=0 git ls-remote --tags --refs "$source" >"$work/refs" || die "labwc's repository did not answer: changed nothing"
sed -n 's|^[0-9a-f]*	refs/tags/\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$|\1|p' "$work/refs" | sort -V >"$work/tags"
grep -Fxq -- "$base" "$work/tags" || die "labwc's repository has no tag $base, the release Atoll stands on: changed nothing"
# The releases above the base, without the skipped ones.
awk -v b="$base" 'above; $0 == b { above = 1 }' "$work/tags" >"$work/above"
for v in $skipped; do
	grep -Fxq -- "$v" "$work/tags" || die "labwc's repository has no tag $v, which labwc_skipped names: changed nothing"
	grep -Fxv -- "$v" "$work/above" >"$work/left" || :
	mv "$work/left" "$work/above"
done
newest=$(tail -n 1 "$work/above")
title=
if [ -z "$newest" ]; then echo "no release of labwc above $base${skipped:+ but the skipped $skipped}"
else title="labwc $newest is released (Atoll stands on $base)"; echo "$title"; fi

label=watch-labwc
gh label create "$label" --color FBCA04 --force --description "Opened and closed by .github/workflows/watch.yml" >/dev/null ||
	die "could not make the label $label"
gh issue list --label "$label" --state all --limit 500 --json number,state,title \
	--jq '.[] | "\(.number)\t\(.state)\t\(.title)"' >"$work/issues" || die "could not list the issues of the watch"
open=''
closed=''
while IFS='	' read -r n state t; do
	case $n in '' | *[!0-9]*) die "gh listed an issue without a number" ;; esac
	if [ -n "$title" ] && [ "$t" = "$title" ]; then
		if [ "$state" != OPEN ]; then closed=${closed:-$n}; continue; fi
		if [ -z "$open" ]; then open=$n; continue; fi
	fi
	[ "$state" = OPEN ] || continue
	gh issue close "$n" --comment "Merged, skipped, or a newer release is out." >/dev/null || die "could not close issue $n"
	echo "closed issue $n"
done <"$work/issues"
if [ -z "$title" ] || [ -n "$open" ]; then exit 0; fi
if [ -n "$closed" ]; then
	gh issue reopen "$closed" --comment "labwc $newest is neither merged nor in labwc_skipped in meson.build." >/dev/null ||
		die "could not reopen issue $closed"
	echo "reopened issue $closed"
	exit 0
fi
printf '%s\n' "https://github.com/labwc/labwc/releases/tag/$newest" "" \
	"How a release is merged, and how one is skipped: CONTRIBUTING.md, \"Merging a labwc release\"." \
	"This issue follows meson.build: it closes when labwc_base is $newest or labwc_skipped names it, and opens" \
	"again if it is closed before." >"$work/body"
gh issue create --label "$label" --title "$title" --body-file "$work/body" >/dev/null || die "could not open the issue"
echo "opened an issue"
