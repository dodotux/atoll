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
# gh stand-in. issue list: from the JSON list in $STUB/issues as gh answers, by --label, --state and --limit,
# with the fields of --json, through --jq. The rest is logged, the body of a new issue kept; an issue may only
# get a label "label create" made in this run, which --force lets succeed on one that is there. Any call fails
# when its first two words are in $STUB/fails.
[ ! -e "$STUB/fails" ] || ! grep -Fxq "$1 $2" "$STUB/fails" || { echo "gh stand-in: HTTP 502" >&2; exit 1; }
what="$1 $2" name=$3 all="$*"
label= state=open limit=30 json= jq= body= force=
while [ $# -gt 0 ]; do
	case $1 in
	--label) label=$2 ;; --state) state=$2 ;; --limit) limit=$2 ;; --json) json=$2 ;; --jq) jq=$2 ;;
	--body-file) body=$2 ;; --force) force=1 ;;
	esac
	shift
done
case $what in
"issue list")
	jq --arg l "$label" --arg s "$state" --argjson n "$limit" --arg f "$json" '
		map(select($l == "" or (.labels | index($l)))) | map(select($s == "all" or (.state | ascii_downcase) == $s))
		| .[:$n] | map(with_entries(select(.key as $k | $f | split(",") | index($k))))' "$STUB/issues" | jq -r "$jq"
	exit ;;
"label create")
	[ -n "$force" ] || { echo "gh stand-in: label with name $name already exists" >&2; exit 1; }
	echo "$name" >"$STUB/label" ;;
"issue create")
	[ -s "$STUB/label" ] && [ "$label" = "$(cat "$STUB/label")" ] || { echo "gh stand-in: no label '$label'" >&2; exit 1; }
	cp "$body" "$STUB/body" ;;
esac
echo "$all" >>"$STUB/log"
GH
chmod +x "$work/bin/gh"
cp "$root/tools/watch-labwc.sh" "$root/tools/checks-conf.sh" "$work/tree/tools/"
printf 'foreign-branch labwc\nforeign-source https://example.invalid/labwc\n' >"$work/tree/checks.conf"
git init -q "$work/up"
git -C "$work/up" -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false commit -q --allow-empty -m one
printf '[url "%s"]\n\tinsteadOf = https://example.invalid/labwc\n' "$work/up" >"$work/home/.gitconfig"

# <labwc_base> <issues as JSON> <tags...>: run the watch on that, with the line of labwc_skipped in $skipped
skipped='labwc_skipped = []'
watch() {
	printf "project('atoll')\nlabwc_base = '%s'\n%s\n" "$1" "$skipped" >"$work/tree/meson.build"
	printf '%s\n' "$2" >"$work/issues"
	shift 2
	git -C "$work/up" tag -l | while IFS= read -r t; do git -C "$work/up" tag -d "$t" >/dev/null; done
	for t in "$@"; do git -C "$work/up" -c tag.gpgsign=false tag "$t"; done
	rm -f "$work/log" "$work/body" "$work/label"
	out=$(HOME="$work/home" STUB="$work" PATH="$work/bin:$PATH" GIT_ALLOW_PROTOCOL=file sh "$work/tree/tools/watch-labwc.sh" 2>&1) && rc=0 || rc=$?
	did=$(sed -n 's/^issue create .*--title \(.*\) --body-file .*/open \1/p; s/^issue close \([0-9]*\) .*/close \1/p; s/^issue reopen \([0-9]*\) .*/reopen \1/p' "$work/log" 2>/dev/null | tr '\n' ';')
}
# <label> <want exit> <what gh did> [text of the output]
expect() {
	if [ "$rc" = "$2" ] && [ "$did" = "$3" ] && { [ -z "${4:-}" ] || printf '%s\n' "$out" | grep -qF -- "$4"; }; then echo "PASS $1"
	else echo "FAIL $1 (exit $rc, want $2; did '$did', want '$3'): $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"; failures=$((failures + 1)); fi
}
# <number> <state> <version> [label]: an issue of the watch, or a stranger's under another label
issue() { printf '{"number":%s,"state":"%s","labels":["%s"],"title":"labwc %s is released (Atoll stands on 0.20.3)"}' "$1" "$2" "${4:-watch-labwc}" "$3"; }
old="[$(issue 4 OPEN 0.20.4)]"

watch 0.20.3 '[]' 0.9.8 0.20.2 0.20.3
expect "the newest release is the base: nothing opened" 0 "" "no release of labwc above 0.20.3"
watch 0.20.3 '[]' 0.9.8 0.20.3 0.20.4
expect "a newer release: an issue" 0 "open labwc 0.20.4 is released (Atoll stands on 0.20.3);"
if [ "$(cat "$work/body" 2>/dev/null)" = "https://github.com/labwc/labwc/releases/tag/0.20.4

How a release is merged, and how one is skipped: CONTRIBUTING.md, \"Merging a labwc release\".
This issue follows meson.build: it closes when labwc_base is 0.20.4 or labwc_skipped names it, and opens
again if it is closed before." ]; then echo "PASS the issue links the release and the recipe"
else echo "FAIL the issue links the release and the recipe: $(tr '\n' ' ' <"$work/body")"; failures=$((failures + 1)); fi
if grep -q '^## Merging a labwc release$' "$root/CONTRIBUTING.md"; then echo "PASS the recipe is where the issue says"
else echo "FAIL the recipe is where the issue says"; failures=$((failures + 1)); fi
watch 0.20.3 "[$(issue 4 CLOSED 0.20.4)]" 0.20.3 0.20.4
expect "its issue closed, the release neither merged nor skipped: the same one opened again" 0 "reopen 4;"
watch 0.20.3 "[$(issue 9 CLOSED 0.20.4),$(issue 4 CLOSED 0.20.4)]" 0.20.3 0.20.4
expect "two of its issues closed: the newer opened again" 0 "reopen 9;"
watch 0.20.3 "[$(issue 9 CLOSED 0.20.4),$(issue 4 OPEN 0.20.4)]" 0.20.3 0.20.4
expect "one closed and one open: nothing done" 0 ""
watch 0.20.3 "[$(issue 9 OPEN 0.20.4),$(issue 4 OPEN 0.20.4)]" 0.20.3 0.20.4
expect "two open for one release: one closed" 0 "close 4;"
skipped="labwc_skipped = ['0.20.4']"
watch 0.20.3 "$old" 0.20.3 0.20.4
expect "the release skipped: its issue closed, none opened" 0 "close 4;" "above 0.20.3 but the skipped 0.20.4"
watch 0.20.3 "[$(issue 4 CLOSED 0.20.4)]" 0.20.3 0.20.4 0.21.0
expect "a release above the skipped one: an issue" 0 "open labwc 0.21.0 is released (Atoll stands on 0.20.3);"
skipped="labwc_skipped = ['0.20.4', '0.20.6']"
watch 0.20.3 '[]' 0.20.3 0.20.4 0.20.5 0.20.6
expect "a release between two skipped ones: an issue" 0 "open labwc 0.20.5 is released (Atoll stands on 0.20.3);"
watch 0.20.3 "$old" 0.20.3 0.20.4
expect "a skipped release labwc does not have: could not tell, nothing done" 2 "" "no tag 0.20.6"
for l in '' "labwc_skipped = ['0.20']" "labwc_skipped = [" "# labwc_skipped = []"; do
	skipped=$l
	watch 0.20.3 "$old" 0.20.3 0.20.4
	expect "the line '$l' in meson.build: could not tell, nothing done" 2 "" "no labwc_skipped"
done
skipped='labwc_skipped = []'
watch 0.20.4 "[$(issue 7 OPEN 0.20.4 bug),$(issue 4 CLOSED 0.20.4)]" 0.20.3 0.20.4
expect "an issue without the label and one closed long ago: left alone" 0 ""
watch 0.20.4 "[$(issue 5 OPEN 0.20.2),$(issue 4 OPEN 0.20.4)]" 0.20.4
expect "two issues out of date: both closed" 0 "close 5;close 4;"
watch 0.20.4 '[{"number":"x","state":"OPEN","labels":["watch-labwc"],"title":"t"}]' 0.20.4
expect "a list that is not of issues: nothing closed" 2 "" "without a number"
watch 0.20.3 "$old" 0.20.3 0.20.4
expect "its issue is open: nothing done" 0 ""
watch 0.20.3 "$old" 0.20.3 0.20.4 0.20.10
expect "a release newer still, by version: its issue, the former closed" 0 "close 4;open labwc 0.20.10 is released (Atoll stands on 0.20.3);"
watch 0.20.4 "$old" 0.20.3 0.20.4
expect "the release merged: its issue closed" 0 "close 4;"
watch 0.20.3 '[]' 0.20.3 0.21.0-rc1 v0.22.0 '1.0.0;x'
expect "tags of another form: not releases" 0 "" "no release of labwc above 0.20.3"
watch 0.20.3 "$old" 0.20.2 0.20.30 0.20.4
expect "no tag of the base: could not tell, nothing done" 2 "" "no tag 0.20.3"
printf '[url "%s/none"]\n\tinsteadOf = https://example.invalid/labwc\n' "$work" >"$work/home/.gitconfig"
watch 0.20.3 "$old" 0.20.3
expect "labwc's repository does not answer: could not tell, nothing done" 2 "" "did not answer"
printf '[url "%s"]\n\tinsteadOf = https://example.invalid/labwc\n' "$work/up" >"$work/home/.gitconfig"
watch '' "$old" 0.20.3
expect "no base in meson.build: could not tell, nothing done" 2 "" "no labwc_base"
echo 'own-part yes' >"$work/tree/checks.conf"
watch 0.20.3 "$old" 0.20.3
expect "checks.conf names no source: could not tell, nothing done" 2 "" "names no foreign-source"
printf 'foreign-branch labwc\nforeign-source https://example.invalid/labwc\n' >"$work/tree/checks.conf"
echo "label create" >"$work/fails"
watch 0.20.3 "$old" 0.20.3 0.20.5
expect "the label cannot be made: nothing done" 2 "" "could not make the label"
echo "issue list" >"$work/fails"
watch 0.20.3 "$old" 0.20.3 0.20.4
expect "the issues cannot be listed: none opened" 2 "" "could not list"
echo "issue create" >"$work/fails"
watch 0.20.3 '[]' 0.20.3 0.20.4
expect "the issue cannot be opened: says so" 2 "" "could not open"
echo "issue close" >"$work/fails"
watch 0.20.4 "$old" 0.20.4
expect "an issue cannot be closed: says so" 2 "" "could not close"
echo "issue reopen" >"$work/fails"
watch 0.20.3 "[$(issue 4 CLOSED 0.20.4)]" 0.20.3 0.20.4
expect "the issue cannot be opened again: says so" 2 "" "could not reopen"
rm "$work/fails"
# The two lines of this tree's meson.build, with the releases they name as labwc's.
real=$(grep '^labwc_skipped' "$root/meson.build") || real=
base=$(sed -n "s/^labwc_base = '\(.*\)'\$/\1/p" "$root/meson.build")
skipped=$real
# shellcheck disable=SC2046 # one release a word
watch "$base" '[]' $(printf '%s\n' "$base" "$real" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | sort -u)
expect "the watch reads meson.build of this tree" 0 "" "no release of labwc above $base"
echo "$failures failed"
[ "$failures" = 0 ]
