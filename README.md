# Atoll

**Classic windows. Modern Wayland.**

Atoll is a Wayland compositor for people who like their windows to float. You drag
them around with the mouse, stack them, snap them to an edge or a corner, and
find the buttons in the title bar where you left them. It is the compositor of
[Dodotux](https://dodotux.org), a classic Linux desktop, and it also runs without
the rest of Dodotux.

[SCOPE.md](SCOPE.md) says what we want Atoll to be and what we leave out.

## What it does

- Each monitor can have its own workspaces. Switch them on one and the other stays
  where it was. You can add and remove workspaces while Atoll runs.
- An overview shows the workspaces of a monitor as thumbnails, and a click takes
  you to one.
- Workspaces can slide when you switch, so you see which way you went.
- Windows remember their size on each monitor. Move a large one to a small screen
  and it shrinks to fit, then take it back and it has its old size again.
- Windows snap to edges, corners and regions you define.
- A panel can show the keyboard layout and switch it, and the lock screen can have
  a layout of its own.
- Colours, title bars and buttons come from a theme.

Separate workspaces, adding and removing them, and the slide are off until you
enable them in `rc.xml`. The overview opens from a key, a mouse button or a
menu entry you choose there or in `menu.xml`.

## Install it

On Debian forky, amd64 or arm64, you can install Atoll as the package `dodo-atoll`
from the Dodotux archive. It gets new versions with `apt upgrade` and installs beside
labwc. [Here is how](https://github.com/dodotux/dodotux/blob/main/docs/install.md#atoll-on-its-own).

Anywhere else, build it from source.

## Build it

    meson setup build
    meson compile -C build
    sudo meson install -C build

You need wlroots 0.20, [SceneFX](https://github.com/wlrfx/scenefx) 0.5, the Wayland
libraries and wayland-protocols, libinput, libdrm, pixman, libxkbcommon, libxml2,
GLib, Cairo, Pango, libpng, librsvg and libsfdo. Xwayland and the xcb libraries are
for X11 programs, scdoc for the man pages. Atoll draws with GLES2.
`tools/ci-build.sh` lists the packages by name and does the build and the tests of
our CI in a container.

[Releases](https://github.com/dodotux/atoll/releases) come with an archive to
package from.

## Try it in a window

You can look around without leaving your current Wayland session:

    ./build/atoll -C "$(mktemp -d)" -s foot

This opens Atoll as a window with a terminal in it (put your own terminal in place
of `foot`). It reads an empty config directory and installs nothing. Right-click
the background for the menu, and choose Exit there when you are done. A window
like this tells you nothing about your graphics card or monitors, because the
session outside still handles those.

## Configure it

Atoll reads `~/.config/atoll`. The format is the one Openbox and labwc use, so files
from either will do as a start. After installing, `man atoll-config`,
`man atoll-actions` and `man atoll-theme` describe every option.

## Problems

Please report them [here](https://github.com/dodotux/atoll/issues).

## Where it comes from

Atoll grew out of [labwc](https://github.com/labwc/labwc) and keeps merging its
releases. Most of the code was written by labwc's developers, and the git history
keeps their names. Our changes are ours, so please don't take problems with Atoll
to them. [ATOLL.md](ATOLL.md) has the details.

## Licence

Atoll is [GPL-2.0-only](LICENSE), like labwc. The keyboard layout protocol, the
tests and the tools we added are GPL-2.0-or-later.
