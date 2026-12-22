#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests of tools/watch-labwc.sh without GitHub and without the network: labwc's repository is a local one,
# reached through git's insteadOf in a HOME of the test's own, and gh is a stand-in that lists the issues of a
# file and logs what it is asked to do.
#
# Usage: tools/test-watch-labwc.sh
# Exit: 0 every case passed, 1 a case failed, 2 could not test. Needs git and jq.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
for t in git jq; do command -v "$t" >/dev/null || { echo "test-watch-labwc: $t is missing: tested nothing" >&2; exit 2; }; done
work=$(mktemp -d "${TMPDIR:-/tmp}/test-watch-labwc.XXXXXX") || { echo "test-watch-labwc: cannot make a work directory" >&2; exit 2; }
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
failures=0
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
mkdir -p "$work/bin" "$work/home" "$work/tree/tools"
cat >"$work/bin/gh" <<'GH'
#!/bin/sh
# gh stand-in: issue list from the JSON list in $STUB/issues through the caller's --jq; the rest logged, the
# body of a new issue kept. Any call fails when its first two words are in $STUB/fails.
[ ! -e "$STUB/fails" ] || ! grep -Fxq "$1 $2" "$STUB/fails" || { echo "gh stand-in: HTTP 502" >&2; exit 1; }
what="$1 $2"
[ "$what" != "issue list" ] || { while [ "$1" != --jq ]; do shift; done; jq -r "$2" "$STUB/issues"; exit; }
echo "$*" >>"$STUB/log"
while [ $# -gt 0 ]; do [ "$1" != --body-file ] || cp "$2" "$STUB/body"; shift; done
GH
chmod +x "$work/bin/gh"
cp "$root/tools/watch-labwc.sh" "$root/tools/checks-conf.sh" "$work/tree/tools/"
printf 'foreign-branch labwc\nforeign-source https://example.invalid/labwc\n' >"$work/tree/checks.conf"
git init -q "$work/up"
git -C "$work/up" -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false commit -q --allow-empty -m one
printf '[url "%s"]\n\tinsteadOf = https://example.invalid/labwc\n' "$work/up" >"$work/home/.gitconfig"

# <labwc_base> <issues as JSON> <tags...>: run the watch on that
watch() {
	printf "project('atoll')\nlabwc_base = '%s'\n" "$1" >"$work/tree/meson.build"
	printf '%s\n' "$2" >"$work/issues"
	shift 2
	git -C "$work/up" tag -l | while IFS= read -r t; do git -C "$work/up" tag -d "$t" >/dev/null; done
	for t in "$@"; do git -C "$work/up" -c tag.gpgsign=false tag "$t"; done
	rm -f "$work/log" "$work/body"
	out=$(HOME="$work/home" STUB="$work" PATH="$work/bin:$PATH" GIT_ALLOW_PROTOCOL=file sh "$work/tree/tools/watch-labwc.sh" 2>&1) && rc=0 || rc=$?
	did=$(sed -n 's/^issue create .*--title \(.*\) --body-file .*/open \1/p; s/^issue close \([0-9]*\) .*/close \1/p' "$work/log" 2>/dev/null | tr '\n' ';')
}
# <label> <want exit> <what gh did> [text of the output]
expect() {
	if [ "$rc" = "$2" ] && [ "$did" = "$3" ] && { [ -z "${4:-}" ] || printf '%s\n' "$out" | grep -qF -- "$4"; }; then echo "PASS $1"
	else echo "FAIL $1 (exit $rc, want $2; did '$did', want '$3'): $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"; failures=$((failures + 1)); fi
}
old='[{"number":4,"title":"labwc 0.20.4 is released (Atoll stands on 0.20.3)"}]'

watch 0.20.3 '[]' 0.9.8 0.20.2 0.20.3
expect "the newest release is the base: nothing opened" 0 "" "labwc 0.20.3 is the newest release"
watch 0.20.3 '[]' 0.9.8 0.20.3 0.20.4
expect "a newer release: an issue" 0 "open labwc 0.20.4 is released (Atoll stands on 0.20.3);"
if grep -q '/releases/tag/0\.20\.4$' "$work/body" 2>/dev/null; then echo "PASS the issue links the release"
else echo "FAIL the issue links the release"; failures=$((failures + 1)); fi
watch 0.20.3 "$old" 0.20.3 0.20.4
expect "its issue is open: nothing done" 0 ""
watch 0.20.3 "$old" 0.20.3 0.20.4 0.20.10
expect "a release newer still, by version: its issue, the former closed" 0 "close 4;open labwc 0.20.10 is released (Atoll stands on 0.20.3);"
watch 0.20.4 "$old" 0.20.3 0.20.4
expect "the release merged: its issue closed" 0 "close 4;"
watch 0.20.3 '[]' 0.20.3 0.21.0-rc1 v0.22.0 '1.0.0;x'
expect "tags of another form: not releases" 0 "" "labwc 0.20.3 is the newest release"
watch 0.20.3 "$old" 0.20.2 0.20.4
expect "no tag of the base: could not tell, nothing done" 2 "" "no tag 0.20.3"
printf '[url "%s/none"]\n\tinsteadOf = https://example.invalid/labwc\n' "$work" >"$work/home/.gitconfig"
watch 0.20.3 "$old" 0.20.3
expect "labwc's repository does not answer: could not tell, nothing done" 2 "" "did not answer"
printf '[url "%s"]\n\tinsteadOf = https://example.invalid/labwc\n' "$work/up" >"$work/home/.gitconfig"
watch '' "$old" 0.20.3
expect "no base in meson.build: could not tell, nothing done" 2 "" "no labwc_base"
echo "issue list" >"$work/fails"
watch 0.20.3 "$old" 0.20.3 0.20.4
expect "the issues cannot be listed: none opened" 2 "" "could not list"
echo "issue create" >"$work/fails"
watch 0.20.3 '[]' 0.20.3 0.20.4
expect "the issue cannot be opened: says so" 2 "" "could not open"
echo "issue close" >"$work/fails"
watch 0.20.4 "$old" 0.20.4
expect "an issue cannot be closed: says so" 2 "" "could not close"
echo "$failures failed"
[ "$failures" = 0 ]
