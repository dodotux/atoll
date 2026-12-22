# News

## 0.1.0 (not released yet)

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
