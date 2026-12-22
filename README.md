# Atoll

Atoll is the Wayland compositor of [Dodotux](https://dodotux.org), a classic
Linux desktop. We forked it from [labwc](https://github.com/labwc/labwc) 0.20.3
and added the window effects and workspace features our desktop needs.

**There are no releases yet**, and the program still goes by its old name. The
command, the config directory and the man pages all say `labwc`. We are renaming
them to `atoll` now. Until that is finished, don't install it on a system that
already has labwc, because the two would overwrite each other's files.

## What we changed

- Windows have all four corners rounded. Shadows, if you turn them on, are soft.
  Both are drawn with [SceneFX](https://github.com/wlrfx/scenefx).
- Each monitor can have its own workspaces, and you can add or remove them while
  the compositor runs.
- Workspaces can slide when you switch, with a row of dots to show which one you
  are on.
- The `ToggleDesktopOverview` action opens a strip of workspace thumbnails.
  Click one to go there.
- A window too big for the monitor you move it to shrinks to fit. Take it back
  and it has its old size again.
- A panel can show and switch the keyboard layout through a private protocol.
- A root pipe menu that fails to load no longer swallows your next key or click.

Separate workspaces, the slide, the dots and shadows stay off until you enable
them in `rc.xml`. Our additions are covered in the man pages for
[configuration](docs/labwc-config.5.scd), [actions](docs/labwc-actions.5.scd)
and [themes](docs/labwc-theme.5.scd). Everything else works as it does in labwc,
so [its documentation](https://labwc.github.io/) still applies.

## Building

    meson setup build
    meson compile -C build

You need everything labwc 0.20.3 needs, plus SceneFX 0.5. Only the GLES2
renderer works, so labwc's pixman renderer is not an option here.
`tools/ci-build.sh` runs the same build and tests as our CI, in a Debian
container.

## Problems

Please report them [here](https://github.com/dodotux/atoll/issues). The labwc
developers didn't write these changes and shouldn't have to deal with them.

## Licence

Atoll is [GPL-2.0-only](LICENSE), like labwc. The keyboard layout protocol, the
tests and the tools we added are GPL-2.0-or-later. Most of the code here was
written by labwc's developers, and the git history keeps their names.
