# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# bad-title.py APP_ID HEX... : a window that takes the titles given as bytes in hexadecimal, one after
# another, whatever they are: a program that cuts a long title by bytes sends half a letter. Once it is on the
# screen it writes "shown" to $RUN/APP_ID.title, then waits. When the compositor ends the connection it writes
# "dropped" there instead. Used by tests/focus.sh.
import os
import sys

from pywayland.client import Display
from pywayland.protocol.single_pixel_buffer_v1 import WpSinglePixelBufferManagerV1
from pywayland.protocol.viewporter import WpViewporter
from pywayland.protocol.wayland import WlCompositor
from pywayland.protocol.xdg_shell import XdgWmBase


class Raw(str):
    """A string that pywayland, which asks for its encoding, sends as these bytes."""

    def encode(self, *_args):
        return bytes.fromhex(str(self))


def say(what):
    path = os.path.join(os.environ["RUN"], sys.argv[1] + ".title")
    with open(path + ".tmp", "w") as f:
        f.write(what + "\n")
    os.replace(path + ".tmp", path)


globals_ = {}


def on_global(registry, name, interface, version):
    for cls in (WlCompositor, XdgWmBase, WpViewporter, WpSinglePixelBufferManagerV1):
        if interface == cls.name:
            globals_[cls] = registry.bind(name, cls, min(version, cls.version))


display = Display()
display.connect()
registry = display.get_registry()
registry.dispatcher["global"] = on_global
display.roundtrip()
wm = globals_[XdgWmBase]
wm.dispatcher["ping"] = lambda wm_, serial: wm_.pong(serial)
surface = globals_[WlCompositor].create_surface()
viewport = globals_[WpViewporter].get_viewport(surface)
buffer = globals_[WpSinglePixelBufferManagerV1].create_u32_rgba_buffer(0, 0, 0, 0xFFFFFFFF)
xdg_surface = wm.get_xdg_surface(surface)
toplevel = xdg_surface.get_toplevel()
toplevel.set_app_id(sys.argv[1])


def on_configure(xs, serial):
    xs.ack_configure(serial)
    viewport.set_destination(300, 200)
    surface.attach(buffer, 0, 0)
    surface.damage_buffer(0, 0, 1, 1)
    surface.commit()


xdg_surface.dispatcher["configure"] = on_configure
os.dup2(os.open(os.devnull, os.O_WRONLY), 2)  # libwayland tells of a protocol error there
try:
    for title in sys.argv[2:]:
        toplevel.set_title(Raw(title))
    surface.commit()
    for _ in range(3):
        if display.roundtrip() == -1:
            raise RuntimeError
    say("shown")
    while display.dispatch(block=True) != -1:
        pass
except RuntimeError:
    pass
say("dropped")
os._exit(0)  # nothing to tell a compositor that is gone
