# What Atoll is for

Atoll is for people who are at home on a classic desktop: windows that float and
overlap, a title bar with buttons, a menu under the right mouse button. We like
working that way, but classic desktops always missed a few things: workspaces for
each monitor, an overview of them, some motion to show where a window went. Atoll
adds those and runs on Wayland.

We aren't rebuilding an old desktop pixel by pixel. We aren't copying Windows or
macOS either, though we'll take a good idea from anywhere.

## How we choose

**Work comes before effects.** A window should keep the focus while you type in
it. Monitors should come and go without losing anything, and a locked screen has
to stay locked. When a fix and an effect want the same week, the fix gets it.

**The mouse can do everything.** Keyboard shortcuts are there for people who like
them, but nothing should depend on knowing one, or on a hidden gesture.

**Motion explains.** An animation is there to show where something went. If it
only shows off the graphics card, we don't want it.

**Light is something we measure.** Every release passes its tests under the
address and leak sanitizers. Before a big change we also watch the memory over
hours of use.

**One screen is enough.** Most people have one, often a laptop. Two monitors
should work well, but no feature may need them.

**Your files keep working.** Atoll reads the configuration and themes of labwc and
Openbox, and we don't invent another format for the same thing.

**It keeps to itself.** Atoll sends nothing about you or your machine anywhere.

## What belongs here

Floating windows, snapping to edges and regions, workspaces, the overview, window
menus, locking, and the protocols other programs need to do their part.

Automatic tiling may come one day as a switch for a single workspace. Floating
stays the way Atoll works.

## What doesn't

- Panels, docks, notifications and launchers. They are programs of their own, and
  you can pick them yourself.
- Windows on an endless scrolling strip.
- Shader decorations.
- Gaming features for their own sake. Atoll should stay out of a game's way, and
  that's all.

## What we can't promise yet

We haven't tested NVIDIA cards or laptops. Atoll needs GLES2, and there is no
fallback without it.

## Asking for a feature

Open an issue. These are the questions we'll ask about it, and an answer or two in
the issue helps:

1. Does it have to be in the compositor, or could a separate program do it?
2. Does it finish something Atoll already does, or start something new?
3. Does it fit what wlroots and SceneFX give us?
4. Who will look after it a year from now?
