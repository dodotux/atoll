#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Builds and tests the compositor the way a distribution would, in a clean debian:forky container pinned by
# digest (CI's build.yml runs it on amd64 and arm64; it runs the same on a developer's machine):
#   1. a build with AddressSanitizer and UndefinedBehaviorSanitizer and labwc's unit tests (t/), then
#      meson test on it, and three short headless runs of that build: it starts on software GLES2, opens
#      a window and exits, the second time with the desktop overview open, the third after lock surfaces
#      that are gone with their first frame; any report of the sanitizers fails it (leaks too, but
#      those that tests/lsan.supp names, in libraries that are not ours);
#   2. a plain build, meson install as root into the system, then tests/test.sh on the installed
#      program: the rendering, workspaces, outputs, the keyboard layout protocol, pipe menus,
#      popups of X11 programs, where the keyboard and the pointer are, and the names it goes by.
# Rendering needs /dev/udmabuf (software GLES2 through udmabuf buffers): the container gets it when the
# machine has it. Without it tests/test.sh skips the rendering, which in CI (CI=true) fails the run.
# Only the files git knows at HEAD are built; nothing is downloaded but Debian's packages.
#
# Usage: tools/ci-build.sh
# Exit: 0 built and every test passed, otherwise not.
# Needs docker and git.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
die() { echo "ci-build: $*" >&2; exit 2; }
command -v docker >/dev/null || die "docker is missing: built nothing"
command -v git >/dev/null || die "git is missing: built nothing"
image=${ATOLL_BUILD_IMAGE:-debian:forky@sha256:f3671d5a279b1ae356c7318ce6cdb84c600c2063d708ee97d3cce607bebfb85a}

work=$(mktemp -d "${TMPDIR:-/tmp}/ci-build.XXXXXX") || die "cannot make a work directory"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
# Only the files git knows: nothing untracked or ignored reaches the build.
git archive --format=tar HEAD | tar -xf - -C "$work" || die "cannot take the files of HEAD"
commit=$(git rev-parse HEAD) || die "cannot name the commit of HEAD"
[ -z "$(git status --porcelain --untracked-files=no)" ] ||
	echo "ci-build: the working tree has changes HEAD does not; HEAD is built" >&2
device=
if [ -e /dev/udmabuf ]; then device="--device /dev/udmabuf"; fi
# shellcheck disable=SC2086 # device is one option or none
docker run --rm $device -v "$work:/src:ro" -e CI="${CI:-}" -e ATOLL_COMMIT="$commit" "$image" sh -euc '
	export DEBIAN_FRONTEND=noninteractive
	apt-get update -qq
	echo "--- installing what the build and the tests need"
	# The build: Debian labwc'"'"'s Build-Depends, SceneFX, cmocka for the unit tests.
	apt-get install -y -qq --no-install-recommends build-essential meson ninja-build pkgconf cmake gettext \
		scdoc libcairo2-dev libdrm-dev libglib2.0-dev libinput-dev liblzma-dev libpango1.0-dev libpng-dev \
		librsvg2-dev libsfdo-dev libwlroots-0.20-dev libxkbcommon-dev libxml2-dev wayland-protocols xwayland \
		libscenefx-0.5-dev libcmocka-dev \
		binutils file libgl1-mesa-dri libegl-mesa0 grim foot swaybg python3-pywayland fonts-dejavu-core wtype \
		wlr-randr wlrctl fuzzel libwayland-dev xz-utils git systemd-dev adwaita-icon-theme locales >/dev/null
	echo "--- the build with the sanitizers"
	meson setup /tmp/asan /src --werror -Db_sanitize=address,undefined -Db_lundef=false -Dtest=enabled >/dev/null
	meson compile -C /tmp/asan
	meson test -C /tmp/asan --print-errorlogs
	sh /src/tests/asan-run.sh /tmp/asan
	echo "--- the plain build, installed"
	meson setup /tmp/build /src --werror -Dbuildtype=debugoptimized >/dev/null
	meson compile -C /tmp/build
	meson install -C /tmp/build >/dev/null
	meson install -C /tmp/build --destdir /tmp/root >/dev/null
	echo "--- the tests on the installed compositor"
	ATOLL_ROOT=/tmp/root sh /src/tests/test.sh
'
echo "ci-build: built and tested"
