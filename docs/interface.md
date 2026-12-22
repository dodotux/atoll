# The outward interface of Atoll

What other programs, packages and configuration files may rely on. A change to
anything here changes this page in the same commit. Until Atoll 1.0 any of it may
change, and [NEWS.md](../NEWS.md) will say so.

## Commands

| Command | What |
|---|---|
| `atoll` | the compositor; `atoll(1)` lists the options |
| `atoll --version` | first line `atoll <version> (labwc <release>, <commit>)`, second line the optional parts built in and the version of wlroots. The commit is missing when neither git nor an archive made by git could tell it |
| `atoll --exit`, `atoll --reconfigure` | signal the compositor `ATOLL_PID` names |
| `atoll-nag` | the dialog for prompts and configuration errors, `atoll-nag(1)` |
| `atoll-sensible-terminal` | runs `$TERMINAL`, or the first terminal it finds |

## Files it reads

`rc.xml`, `menu.xml`, `autostart`, `shutdown`, `environment`, `xinitrc` and
`themerc-override`, first in `$XDG_CONFIG_HOME/atoll` (`~/.config/atoll`), then in
`atoll` under each of `$XDG_CONFIG_DIRS` (`/etc/xdg`). With `--merge-config` all of
them are read. The root element of `rc.xml` is `atoll_config`; `labwc_config` and
`openbox_config` are accepted. After `environment`, the `*.env` files in
`environment.d` beside it are read.

Themes are read from `themes/<name>/labwc/` and `themes/<name>/openbox-3/`.

## Environment

Set for the programs Atoll starts:

| Variable | Value |
|---|---|
| `ATOLL_PID` | the process id of the compositor |
| `ATOLL_VER` | its version, as `0.1.0` |
| `XDG_CURRENT_DESKTOP` | `Atoll`, unless it was set already |

Read by Atoll: `ATOLL_UPDATE_ACTIVATION_ENV` and the `ATOLL_DEBUG_` switches, all in
`atoll(1)`, and `ATOLL_FALLBACK_OUTPUT`, the name of a virtual output that is
there while no monitor is connected.

## Session files

- `wayland-sessions/atoll.desktop` for the login screen.
- `xdg-desktop-portal/atoll-portals.conf`. xdg-desktop-portal finds it by the name
  in `XDG_CURRENT_DESKTOP`, so a desktop that sets another name brings a file of
  its own.
- `atoll-session.target`, a systemd user unit. Atoll doesn't start it; the example
  `autostart` file shows how.

## Protocols of our own

[`dodo_keyboard_layout_v1`](../protocols/dodo-keyboard-layout-v1.xml), version 1,
lets a panel show and switch the keyboard layout. It is a privileged interface:
sandboxed programs don't see it, and `<privilegedInterfaces>` can limit it further.
