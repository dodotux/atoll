# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# menu-window.py APP_ID : a window that opens a menu of its own, a popup that grabs the input as the context menus
# of programs do, at the first key it gets, and then writes "open" to $RUN/APP_ID.menu, and "closed" when
# the compositor closes it. Every key pressed adds a byte to $RUN/APP_ID.keys. Used by tests/focus.sh.
import os
import sys

from pywayland.client import Display
from pywayland.protocol.single_pixel_buffer_v1 import WpSinglePixelBufferManagerV1
from pywayland.protocol.viewporter import WpViewporter
from pywayland.protocol.wayland import WlCompositor, WlSeat
from pywayland.protocol.xdg_shell import XdgWmBase

base = os.path.join(os.environ["RUN"], sys.argv[1])
globals_ = {}
popups = []


def on_global(registry, name, interface, version):
    for cls in (WlCompositor, WlSeat, XdgWmBase, WpViewporter, WpSinglePixelBufferManagerV1):
        if interface == cls.name:
            globals_[cls] = registry.bind(name, cls, min(version, cls.version))


def say(what):
    with open(base + ".menu", "w") as f:
        f.write(what + "\n")


display = Display()
display.connect()
registry = display.get_registry()
registry.dispatcher["global"] = on_global
display.roundtrip()
wm = globals_[XdgWmBase]
wm.dispatcher["ping"] = lambda wm_, serial: wm_.pong(serial)
buffer = globals_[WpSinglePixelBufferManagerV1].create_u32_rgba_buffer(0, 0, 0, 0xFFFFFFFF)


def surface_of(width, height):
    surface = globals_[WlCompositor].create_surface()
    viewport = globals_[WpViewporter].get_viewport(surface)
    xdg_surface = wm.get_xdg_surface(surface)

    def on_configure(xs, serial):
        xs.ack_configure(serial)
        viewport.set_destination(width, height)
        surface.attach(buffer, 0, 0)
        surface.damage_buffer(0, 0, 1, 1)
        surface.commit()

    xdg_surface.dispatcher["configure"] = on_configure
    return surface, viewport, xdg_surface


window = surface_of(300, 200)
toplevel = window[2].get_toplevel()
toplevel.set_app_id(sys.argv[1])
toplevel.set_title(sys.argv[1])
window[0].commit()


def on_key(_keyboard, serial, _time, _key, state):
    if not state:
        return
    with open(base + ".keys", "a") as f:
        f.write("x")
    if popups:
        return
    positioner = wm.create_positioner()
    positioner.set_size(100, 80)
    positioner.set_anchor_rect(20, 20, 1, 1)
    menu = surface_of(100, 80)
    popup = menu[2].get_popup(window[2], positioner)
    popup.dispatcher["popup_done"] = lambda _popup: say("closed")
    popup.grab(globals_[WlSeat], serial)
    menu[0].commit()
    popups.append((menu, popup))
    say("open")


keyboards = []


def on_capabilities(seat, capabilities):
    if capabilities & 2 and not keyboards:
        keyboards.append(seat.get_keyboard())
        keyboards[0].dispatcher["key"] = on_key


globals_[WlSeat].dispatcher["capabilities"] = on_capabilities
open(base + ".keys", "w").close()
try:
    while display.dispatch(block=True) != -1:
        pass
except RuntimeError:  # the compositor went away
    pass
os._exit(0)
