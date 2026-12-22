#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Atoll's own cases of the hook tests (docs/checks.md, "The repository's part"): how
# .githooks/pre-commit-repo calls tools/check-atoll.sh and its tests. Read by tools/test-hooks.sh with `.`
# after the core's cases, in its throwaway repository and with its helpers (put, commit, ok, bad); not run
# on its own. What the check itself decides is tested by tools/test-check-atoll.sh; here, that the hook
# hands it what the commit changes, from the index, with the foreign commits (cases at the end write the
# keys and a branch of their own), and stops on what it says.
command -v put >/dev/null || { echo "test-hooks-repo: read by tools/test-hooks.sh, not run on its own" >&2; exit 2; }
spdx='// SPDX-License-Identifier: GPL-2.0-or-later'
# A stand-in for the tests of the check, failing when tools/check-fail is next to it: the hook tests judge
# the hook, the real tests are run by pre-commit and lint.yml in this repository.
# shellcheck disable=SC2016 # the stand-in is text; $0 must stay literal
put tools/test-check-atoll.sh '#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Test stand-in for the tests of tools/check-atoll.sh: fails when tools/check-fail is next to it.
[ ! -e "$(dirname "$0")/check-fail" ]'
git commit -q --no-verify -m "chore: a stand-in for the tests of the check"

put src/a.c "int a;"
commit "a C source without an SPDX line: refused" fail "feat: a source" "src/a.c: no SPDX"
put src/a.c "$spdx
int a;"
commit "a C source with its SPDX line: goes through" pass "feat: a source"
put src/b.c "int b;"
printf '%s\nint b;\n' "$spdx" >src/b.c
commit "the working tree has the line, the index does not: refused" fail "feat: another source" "src/b.c: no SPDX"
put src/b.c "$spdx
int b;"
printf 'int b;\n' >src/b.c
commit "the index has the line, the working tree does not: goes through" pass "feat: another source"
put src/s.c "$spdx
#include <wlr/types/wlr_scene.h>"
commit "a source including the wlroots scene header: refused" fail "feat: a scene user" "includes the wlroots scene header"
git rm -q --ignore-unmatch src/b.c
git commit -q --no-verify --allow-empty -m "chore: no b"
printf 'int b;\n' >src/b.c && git add src/b.c
git commit -q --no-verify -m "chore: a source without its line, past the hook"
git rm -q --ignore-unmatch src/b.c
commit "a source without its line, deleted: goes through" pass "chore: drop b"
ln -s a.c src/l.c && git add src/l.c
git commit -q --no-verify -m "chore: a link to a source"
rm src/l.c && put src/l.c "int l;"
commit "a link that becomes a source without the line: refused" fail "feat: a source for a link" "src/l.c: no SPDX"
git rm -q -f --ignore-unmatch src/l.c
git commit -q --no-verify --allow-empty -m "chore: no link"
put docs/n.md "a document needs no licence line"
commit "a document without an SPDX line: goes through" pass "docs: a note"

put tools/check-atoll.sh '#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
exit 3'
commit "the check cannot run (exit 3): refused" fail "chore: a broken check" "could not run"
git rm -q tools/check-atoll.sh
commit "the commit removes the check: refused" fail "chore: no check" "holds no tools/check-atoll.sh"

put tools/check-fail "x"
printf '# changed\n' >>tools/check-atoll.sh && git add tools/check-atoll.sh
commit "the check staged, its tests fail: refused" fail "chore: change the check" "tools/test-check-atoll.sh"
put tools/check-fail "x"
printf '# changed\n' >>tools/test-check-atoll.sh && git add tools/test-check-atoll.sh
commit "its tests staged, they fail: refused" fail "chore: change the tests of the check"
printf 'x\n' >tools/check-fail
printf '# again\n' >>tools/check-atoll.sh && git add tools/check-atoll.sh
commit "the working tree fails the tests, the index does not: goes through" pass "chore: the index decides"
put tools/check-fail "x"
put docs/m.md "another note"
commit "neither the check nor its tests staged: the tests do not run" pass "docs: another note"
git rm -q --ignore-unmatch tools/check-fail
git commit -q --no-verify --allow-empty -m "chore: the tests pass again"
git rm -q tools/test-check-atoll.sh
printf '# once more\n' >>tools/check-atoll.sh && git add tools/check-atoll.sh
commit "the check staged and its tests removed: refused" fail "chore: the check without tests" "did NOT run"

# The other tools of Atoll's own: a stand-in for each and for its tests, which fail when the tool says so.
for t in watch-labwc release; do
	put "tools/$t.sh" '#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
echo works'
	put "tools/test-$t.sh" "#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
grep -q works \"\$(dirname \"\$0\")/$t.sh\""
	commit "$t.sh and its tests staged, they pass: goes through" pass "chore: $t"
	put "tools/$t.sh" '#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
echo broken'
	commit "$t.sh staged, its tests fail: refused" fail "chore: break $t" "tools/test-$t.sh"
	git reset -q --hard
done

# With foreign history the hook hands the check two foreign commits: the foreign branch and the one HEAD
# stands on (they differ while a labwc release is merged: the branch is moved first). The throwaway
# repository takes checks.conf without the keys (docs/checks.md), so these cases write them and a branch
# labwc of their own: a history of its own with one C file of labwc's that has no SPDX line, merged in, as
# the fork stands on labwc. Only that file is labwc's: the scripts of the hooks stay ours and are linted.
idx=$(git rev-parse --absolute-git-dir)/foreign-index
blob=$(printf 'int old;\n' | git hash-object -w --stdin)
GIT_INDEX_FILE=$idx git update-index --add --cacheinfo "100644,$blob,src/old.c"
tree=$(GIT_INDEX_FILE=$idx git write-tree)
rm -f "$idx"
git branch -f labwc "$(git commit-tree "$tree" -m "the other project")"
git merge -q --no-verify --allow-unrelated-histories -m "chore: stand on the other project" labwc
printf 'foreign-branch labwc\nforeign-source https://example.invalid/labwc\n' >>checks.conf && git add checks.conf
git commit -q --no-verify -m "chore: the foreign keys"
put src/old.c "int old;
int more;"
commit "a file of labwc's without an SPDX line, changed: goes through" pass "feat: change a file of labwc's"
put src/ours.c "int ours;"
commit "with the keys, a source of ours without the line: refused" fail "feat: a source of ours" "src/ours.c: no SPDX"
# A release: the branch moves to a commit that adds src/next.c and drops src/old.c; HEAD still stands on
# the one before, which holds src/old.c.
GIT_INDEX_FILE=$idx git read-tree labwc
blob=$(printf 'int next;\n' | git hash-object -w --stdin)
GIT_INDEX_FILE=$idx git update-index --add --cacheinfo "100644,$blob,src/next.c"
GIT_INDEX_FILE=$idx git update-index --force-remove src/old.c
tree=$(GIT_INDEX_FILE=$idx git write-tree)
rm -f "$idx"
git branch -f labwc "$(git commit-tree "$tree" -p labwc -m "a release of the other project")"
put src/next.c "int next;"
commit "a file only the moved foreign branch holds: goes through" pass "feat: take a file of the release"
put src/old.c "int old;
int more;
int again;"
commit "a file only the foreign commit HEAD stands on holds: goes through" pass "feat: change a file the release drops"
