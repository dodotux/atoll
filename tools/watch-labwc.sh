#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tells when labwc has a release Atoll does not stand on yet (.github/workflows/watch.yml, every day). The
# newest X.Y.Z tag of labwc's repository (foreign-source in checks.conf) is compared with labwc_base in
# meson.build, the release under Atoll. A newer one gets an issue under the label watch-labwc, opened once: an
# issue is known by its title, and one a person closed is not opened again. Any other open issue under that
# label is closed: its release was merged, or a newer one is out. The label belongs to the watch. By version, not by what the branch labwc holds:
# some old releases of labwc were made beside its main line and are on no branch.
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
source=$(sh "$root/tools/checks-conf.sh" foreign-source) || die "could not read checks.conf (above): changed nothing"
[ -n "$source" ] || die "checks.conf names no foreign-source: changed nothing"
work=$(mktemp -d "${TMPDIR:-/tmp}/watch-labwc.XXXXXX") || die "cannot make a work directory"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP

GIT_TERMINAL_PROMPT=0 git ls-remote --tags --refs "$source" >"$work/refs" || die "labwc's repository did not answer: changed nothing"
sed -n 's|^[0-9a-f]*	refs/tags/\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$|\1|p' "$work/refs" | sort -V >"$work/tags"
grep -Fxq -- "$base" "$work/tags" || die "labwc's repository has no tag $base, the release Atoll stands on: changed nothing"
newest=$(tail -n 1 "$work/tags")
title=
if [ "$newest" = "$base" ]; then echo "labwc $base is the newest release"
else title="labwc $newest is released (Atoll stands on $base)"; echo "$title"; fi

label=watch-labwc
gh label create "$label" --color FBCA04 --force --description "Opened and closed by .github/workflows/watch.yml" >/dev/null ||
	die "could not make the label $label"
gh issue list --label "$label" --state all --limit 500 --json number,state,title \
	--jq '.[] | "\(.number)\t\(.state)\t\(.title)"' >"$work/issues" || die "could not list the issues of the watch"
known=
while IFS='	' read -r n state t; do
	case $n in '' | *[!0-9]*) die "gh listed an issue without a number" ;; esac
	if [ -n "$title" ] && [ "$t" = "$title" ]; then known=1; continue; fi
	[ "$state" = OPEN ] || continue
	gh issue close "$n" --comment "Merged, or a newer release is out." >/dev/null || die "could not close issue $n"
	echo "closed issue $n"
done <"$work/issues"
if [ -n "$title" ] && [ -z "$known" ]; then
	printf '%s\n' "https://github.com/labwc/labwc/releases/tag/$newest" "" \
		"How a release is merged: CONTRIBUTING.md, \"Merging a labwc release\"." \
		"The watch closes this issue when labwc_base in meson.build is $newest." >"$work/body"
	gh issue create --label "$label" --title "$title" --body-file "$work/body" >/dev/null || die "could not open the issue"
	echo "opened an issue"
fi
