# Contributing to Atoll

Atoll is a fork of [labwc](https://github.com/labwc/labwc), and new labwc
releases are merged into it. Most rules below exist to keep those merges cheap.
The Debian packages of the desktop live in
[dodotux/dodotux](https://github.com/dodotux/dodotux), so there is no `debian/`
here.

## Where things are

| Path | What |
|---|---|
| `src/`, `include/`, `clients/`, `protocols/`, `data/`, `docs/*.scd`, `po/`, `t/`, `scripts/` | labwc's tree, with our changes in it |
| `src/view-fx.c`, `src/workspace-slide.c`, `src/desktop-overview.c`, `src/keyboard-layout.c`, `protocols/dodo-keyboard-layout-v1.xml` | files that are only ours |
| `tests/` | our tests, run on the installed program and on a build with the sanitizers |
| `README.md`, `SCOPE.md`, `ATOLL.md`, `NEWS.md`, `docs/interface.md` | what Atoll is, what belongs in it, how it differs from labwc, what is new, what other programs may rely on |
| `tools/` | `ci-build.sh`, `check-atoll.sh`, `watch-labwc.sh`, `release.sh` and their tests. The rest is the check core that all Dodotux repositories share ([docs/checks.md](docs/checks.md)) |
| `.githooks/`, `checks.conf`, `.core/source` | the git hooks and their settings |
| `.github/workflows/` | CI. `lint.yml` runs the checks, `build.yml` builds and tests on amd64 and arm64, `watch.yml` opens an issue when labwc has a new release |

## Set up your clone

Git doesn't turn hooks on by itself, so run this once in every clone:

```sh
tools/setup-clone.sh --no-word-list
```

If you made a fork on GitHub with only the `dev` branch, fetch the `labwc` branch
too. The hooks refuse every commit without it.

```sh
git fetch https://github.com/dodotux/atoll labwc:labwc
```

Run it again after we merge a labwc release. With an old `labwc` branch the hooks
take the new lines for yours.

The tests of the setup have to say "0 failed". Maintainers leave the option out, because
they have a list of words that must not be published. You need gitleaks and
shellcheck installed.

The hooks look at commit messages, secrets, shell scripts and Cyrillic text, and
only in what you changed. labwc's own files and history are left alone. On top of
that, `tools/check-atoll.sh` refuses a C file that includes
`<wlr/types/wlr_scene.h>`, since Atoll needs `<scenefx/types/wlr_scene.h>`
there, and a new program file with no SPDX line. The hooks don't build anything.

## Build and test

```sh
tools/ci-build.sh
```

This needs docker and builds your last commit, not the working tree. It makes
one build with AddressSanitizer and UndefinedBehaviorSanitizer and runs labwc's
unit tests and `tests/asan-run.sh` on it, then installs a normal build and runs
`tests/test.sh`. The
rendering tests need `/dev/udmabuf`. On a machine without it they are skipped,
and in CI a missing device fails the run.

## Branches

- `dev` is where work happens. Open pull requests against it.
- `main` holds what has been released. Only `tools/release.sh` moves it, and the
  first release will create it.
- `labwc` is labwc's history up to the release we stand on. Nothing of ours is
  ever committed to it, and the hooks and CI check that.

Push only `labwc`, `dev`, `main` and our own `v*` tags. Never use
`git push --tags`, because a clone that has fetched from labwc also has labwc's
tags.

## Merging a labwc release

Maintainers do this, because the `labwc` branch of the repository has to move with
the merge. Move the branch to the release first, then merge it. The checks compare
files with that branch, so a merge done the other way round is refused.

```sh
git fetch --no-tags https://github.com/labwc/labwc refs/tags/X.Y.Z:refs/tags/X.Y.Z
git fetch --no-tags https://github.com/labwc/labwc master
git merge-base --is-ancestor 'X.Y.Z^{commit}' FETCH_HEAD && echo "go on"
git branch -f labwc 'X.Y.Z^{commit}'
git switch dev
git merge labwc
git push --atomic origin labwc dev
```

Stop if it doesn't say "go on". labwc sometimes makes a release beside its main
line, as 0.9.8 was. The next release from the main line wouldn't contain it, and
GitHub would then refuse to move the `labwc` branch. Skip such a release: add it to
`labwc_skipped` in `meson.build`, say why in the commit, and cherry-pick the fixes
we need. The watch opens the issue about a release again until it is merged or
skipped there, so closing the issue is not enough.

Push both branches together, as `--atomic` does. With only `dev` pushed, CI would
take labwc's new commits for ours.

`meson.build` always conflicts. Keep our name and version there and set
`labwc_base` to the release you merge, because `atoll --version` names it and CI
compares it with the `labwc` branch. Update the release in `ATOLL.md` and in
the link to labwc's style below too.

If the hook refuses a file that includes `<wlr/types/wlr_scene.h>`, change that
line to `<scenefx/types/wlr_scene.h>` and add it to the merge. Keep our
`README.md`, `CONTRIBUTING.md`, `NEWS.md` and `.github/` when they conflict, and
don't bring back what we removed (`docs/labwc-philosophy.7.scd`, `data/labwc*`,
`src/ssd/ssd-shadow.c`, the issue and pull request templates). A new workflow of
labwc's comes in without a conflict, and the hooks refuse it: remove it.
Git follows the man pages to their new names. When `tests/names.sh` finds labwc's
name in an installed file, the release brought it, and it needs ours.

## Releasing

`main` holds what has been released. To release, set the version in `meson.build`,
finish its section in `NEWS.md` (the heading is `## X.Y.Z - YYYY-MM-DD`), push
that to `dev` and wait for CI. Then run

```sh
tools/release.sh X.Y.Z
```

It tags the commit, waits for CI to pass on the tag, moves `main` there and makes
a GitHub release with the archive and its sha256. If it stops half way, run it
again and it goes on from the tag.

## Rules

- Change labwc's files as little as you can. New code goes into files of its own
  where that is possible.
- C code follows
  [labwc's style](https://github.com/labwc/labwc/blob/0.20.3/CONTRIBUTING.md#coding-style).
  `scripts/check` finds most slips.
- A change in behaviour comes with a test in `tests/` and, if users can see it,
  with a line in the man page.
- Commit messages follow
  [Conventional Commits](https://www.conventionalcommits.org/), in English and in
  the imperative, with no capital after the colon and no full stop.
- New program code is GPL-2.0-only, like labwc. New tests and tools are
  GPL-2.0-or-later and say `Copyright (C) <year> The Dodotux authors`. Every new
  file starts with its SPDX line.
- Shell scripts follow [docs/shell.md](docs/shell.md).
- Don't edit the check core here. It is changed in
  [dodotux/dodotux](https://github.com/dodotux/dodotux) and copied over, and the
  hooks refuse a copy that differs.
- The repository is public. Keep private notes, machine names and addresses out
  of it.
