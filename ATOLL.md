# How Atoll differs from labwc

Atoll stands on labwc 0.20.3 (commit `e0a3970b`). `atoll --version` names the labwc
release of the build you have.

## Names

| | labwc | Atoll |
|---|---|---|
| the command | `labwc` | `atoll` |
| configuration | `~/.config/labwc`, `/etc/xdg/labwc` | `~/.config/atoll`, `/etc/xdg/atoll` |
| root element of `rc.xml` | `labwc_config`, `openbox_config` | `atoll_config`, and both of labwc's |
| variables | `LABWC_PID` and seven more | `ATOLL_PID` and the same seven |
| `XDG_CURRENT_DESKTOP`, when nothing set it | `labwc:wlroots` | `Atoll` |
| session files | `labwc.desktop`, `labwc-portals.conf`, `labwc-session.target` | `atoll.desktop`, `atoll-portals.conf`, `atoll-session.target` |
| the dialog for prompts and errors | `labnag` | `atoll-nag` |
| the terminal launcher | `lab-sensible-terminal` | `atoll-sensible-terminal` |
| man pages | `labwc(1)`, `labwc-config(5)` and so on | `atoll(1)`, `atoll-config(5)` and so on |
| icon for a window without one | labwc's logo | `application-x-executable` of the icon theme, which is Adwaita when `rc.xml` names none |

Some names stay on purpose. Themes are still read from `themes/<name>/labwc/`,
because that is where they install themselves. The elements of `rc.xml`, `menu.xml`
and `themerc` are unchanged, and so are the identifiers in the C code, which keeps
merges small. Translations come from labwc's translators.

Atoll has no logo yet, and it doesn't install labwc's.

## Additions

**Corners and shadows.** `<theme><cornerRadius>` rounds all four corners: of the
frame, of the content inside it, of windows that draw their own title bar, and of
captured windows. `<theme><dropShadows>` puts a soft shadow behind each window,
with the size, colour and offset from the theme. The defaults are labwc's (radius
8, no shadows). Maximized and fullscreen windows have neither. A few video players
stay square, thumbnails in the window switcher are square, and a rolled-up window
has a square bottom.

**Workspaces.** `<desktops perOutput="yes">` gives each monitor workspaces of its
own, and a panel sees them as separate groups. When a monitor is switched off, its
windows go to the same workspace of another one. `<desktops dynamic="yes">` lets
you add and remove workspaces with `AddDesktop` and `RemoveDesktop`, or from a
panel. Both options need a restart. `slideTime` makes the switch slide, and
`popupStyle="dots"` shows it as a pill of dots.

**Overview.** `ToggleDesktopOverview` dims the monitor under the pointer and shows
its workspaces as thumbnails. Click one to go there, use "+" and "x" to add and
remove (with `dynamic`), or use the arrows and Return.

**Window sizes.** This one is always on. A window that is larger than the monitor
it arrives on is fitted to it, and remembers the size you gave it on each of the
last four monitors.

**Where the pointer starts.** `<core><startOutput>` names the monitor the pointer
starts on, in its middle. Without it the pointer starts where labwc leaves it.

**Keyboard layouts.** The `SetKeyboardLayout` action switches the layout, and
`<layoutOnLock>` picks one for the lock screen. Panels use a private protocol,
[`dodo_keyboard_layout_v1`](https://github.com/dodotux/atoll/blob/main/protocols/dodo-keyboard-layout-v1.xml).

## Fixes

- A root pipe menu that fails, or has no items, gives the keyboard and mouse back.
- A session lock takes the keyboard from a launcher or an open menu at once. In
  labwc they keep it until the lock screen appears.
- A lock screen that goes away with its first frame doesn't crash the compositor.
- A small window that an X11 program shows by itself, such as the note of a new
  message in a call, doesn't take the keyboard from the window you work in, and the
  window switcher leaves it out. Click it to type there. These are windows of
  the types utility, toolbar, tooltip and notification.
- When a monitor goes away and takes your window to a workspace that isn't shown, the
  keyboard goes to a window you can see.
- A program that sends a window title with broken UTF-8 isn't closed for it. The title
  is mended.

## What you need

SceneFX 0.5, and a renderer with GLES2. The pixman renderer doesn't work. Software
GLES2 does, with `WLR_RENDERER_FORCE_SOFTWARE=1`.
