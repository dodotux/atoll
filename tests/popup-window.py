# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# popup-window.py APP_ID : a window of one colour that opens a popup with a grab as soon as it has the
# keyboard, as a program does for its context menu. It keeps two files up to date: $RUN/APP_ID.keys, the
# number of keys pressed while it had the keyboard, and $RUN/APP_ID.popup, "open" once the popup is shown
# and "closed" once the compositor has dismissed it. Used by tests/keyboard.sh.
import os
import sys

from pywayland.client import Display
from pywayland.protocol.single_pixel_buffer_v1 import WpSinglePixelBufferManagerV1
from pywayland.protocol.viewporter import WpViewporter
from pywayland.protocol.wayland import WlCompositor, WlSeat
from pywayland.protocol.xdg_shell import XdgWmBase

app_id = sys.argv[1]
globals_ = {}


def write(name, text):
    path = os.path.join(os.environ["RUN"], f"{app_id}.{name}")
    with open(path + ".tmp", "w") as f:
        f.write(f"{text}\n")
    os.replace(path + ".tmp", path)


def on_global(registry, name, interface, version):
    for cls in (WlCompositor, WlSeat, XdgWmBase, WpViewporter, WpSinglePixelBufferManagerV1):
        if interface == cls.name:
            globals_[cls] = registry.bind(name, cls, 1)


display = Display()
display.connect()
registry = display.get_registry()
registry.dispatcher["global"] = on_global
display.roundtrip()  # the events of the objects bound here come later, when they have dispatchers
for needed in (WlCompositor, WlSeat, XdgWmBase, WpViewporter, WpSinglePixelBufferManagerV1):
    if needed not in globals_:
        raise SystemExit(f"{needed.name} is not advertised")

wm = globals_[XdgWmBase]
wm.dispatcher["ping"] = lambda wm_, serial: wm_.pong(serial)
buffer = globals_[WpSinglePixelBufferManagerV1].create_u32_rgba_buffer(0, 0, 0xFFFFFFFF, 0xFFFFFFFF)


def make_surface(width, height, shown=lambda: None):
    surface = globals_[WlCompositor].create_surface()
    viewport = globals_[WpViewporter].get_viewport(surface)
    xdg_surface = wm.get_xdg_surface(surface)

    def on_configure(xs, serial):
        xs.ack_configure(serial)
        viewport.set_destination(width, height)
        surface.attach(buffer, 0, 0)
        surface.damage(0, 0, width, height)
        surface.commit()
        shown()

    xdg_surface.dispatcher["configure"] = on_configure
    return surface, viewport, xdg_surface


keep = []  # what pywayland would destroy when nothing refers to it


def open_popup():
    positioner = wm.create_positioner()
    positioner.set_size(80, 60)
    positioner.set_anchor_rect(20, 20, 1, 1)
    surface, viewport, xdg_surface = make_surface(80, 60, lambda: write("popup", "open"))
    popup = xdg_surface.get_popup(window[2], positioner)

    def on_done(_popup):
        write("popup", "closed")
        popup.destroy()
        xdg_surface.destroy()
        viewport.destroy()
        surface.destroy()

    popup.dispatcher["popup_done"] = on_done
    popup.grab(seat, 0)
    surface.commit()
    keep.extend((positioner, surface, viewport, xdg_surface, popup))


def on_enter(_keyboard, _serial, _surface, _keys):
    if not keep:
        open_popup()


pressed = [0]


def on_key(_keyboard, _serial, _time, _key, state):
    if state:
        pressed[0] += 1
        write("keys", pressed[0])


keyboards = []  # the one in use: a headless seat has a keyboard only while wtype runs


def on_capabilities(seat_, capabilities):
    keyboards.clear()
    if capabilities & 2:  # keyboard
        keyboard = seat_.get_keyboard()
        keyboard.dispatcher["keymap"] = lambda _keyboard, _format, fd, _size: os.close(fd)
        keyboard.dispatcher["enter"] = on_enter
        keyboard.dispatcher["key"] = on_key
        keyboards.append(keyboard)


write("keys", 0)
seat = globals_[WlSeat]
window = make_surface(320, 240)
seat.dispatcher["capabilities"] = on_capabilities
toplevel = window[2].get_toplevel()
toplevel.set_app_id(app_id)
toplevel.set_title(app_id)
toplevel.dispatcher["close"] = lambda _toplevel: sys.exit(0)
window[0].commit()
try:
    while display.dispatch(block=True) != -1:
        pass
except RuntimeError:  # the compositor went away
    pass
