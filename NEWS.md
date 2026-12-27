# News

## 0.3.0 - unreleased

- `<core><startOutput>` in `rc.xml` names the monitor the pointer starts on.
- When you remove a workspace, the window you work in keeps the keyboard and stays on
  top. A fullscreen window stays above the panel.
- When a monitor goes away and your window lands on a workspace that isn't shown, the
  keyboard goes to a window you can see.
- Atoll no longer crashes when a monitor goes away, or a panel removes a workspace,
  while the window switcher is open.
- A program that sends a window title with broken UTF-8, for example one cut in the
  middle of a letter, is no longer closed for it. The title is mended.
- `atoll-nag --version` exits with 0, and the sample of `xinitrc` is installed.
- A build without librsvg stops and says so, unless you turn SVG off with
  `-Dsvg=disabled`.

Atoll 0.3.0 stands on labwc 0.20.3, as 0.2.0 did.

## 0.2.0 - 2026-12-24

- A popup that an X11 program shows by itself, such as the note of a new message in
  a Zoom call, no longer takes the keyboard from the window you work in. It doesn't
  bring its program to the front or take you to another workspace either.
- The window switcher leaves these popups out. If you want one there, set
  `skipWindowSwitcher="no"` for it in a window rule.

Atoll 0.2.0 stands on labwc 0.20.3, as 0.1.0 did.

## 0.1.0 - 2026-12-22

The first release of Atoll.

- Each monitor can have its own workspaces, and you can add and remove workspaces
  while Atoll runs.
- `ToggleDesktopOverview` opens an overview of the workspaces.
- Workspaces can slide, and a row of dots can show which one you are on.
- A window that is too big for a monitor is fitted to it, and gets its size back.
- `SetKeyboardLayout`, `<layoutOnLock>` and a protocol for panels handle keyboard
  layouts.
- A lock takes the keyboard from launchers and open menus at once, and a lock
  screen that disappears with its first frame doesn't crash the compositor.
- A root pipe menu that fails gives the keyboard and mouse back.
- Windows have rounded corners and soft shadows, drawn with SceneFX.

Atoll 0.1.0 stands on labwc 0.20.3. [ATOLL.md](ATOLL.md) says what that means for
you if you come from labwc.
