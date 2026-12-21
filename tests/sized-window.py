# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# sized-window.py APP_ID WIDTH HEIGHT [MIN_WIDTH MIN_HEIGHT] : a window of one colour that asks
# for server-side decorations, takes the size the compositor configures (never below its
# minimum, as a real client does) and writes "WIDTH HEIGHT" to $RUN/APP_ID.size after every
# change, and the least width and height the compositor ever asked for to $RUN/APP_ID.asked. Used by
# packages/labwc/outputs.sh.
import os
import sys

from pywayland.client import Display
from pywayland.protocol.single_pixel_buffer_v1 import WpSinglePixelBufferManagerV1
from pywayland.protocol.viewporter import WpViewporter
from pywayland.protocol.wayland import WlCompositor
from pywayland.protocol.xdg_decoration_unstable_v1 import ZxdgDecorationManagerV1
from pywayland.protocol.xdg_shell import XdgWmBase

app_id, width, height = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
min_w, min_h = (int(sys.argv[4]), int(sys.argv[5])) if len(sys.argv) > 5 else (0, 0)
out = os.path.join(os.environ["RUN"], app_id + ".size")
globals_ = {}


def on_global(registry, name, interface, version):
    for cls in (WlCompositor, XdgWmBase, WpViewporter, WpSinglePixelBufferManagerV1,
                ZxdgDecorationManagerV1):
        if interface == cls.name:
            globals_[cls] = registry.bind(name, cls, min(version, cls.version))


display = Display()
display.connect()
registry = display.get_registry()
registry.dispatcher["global"] = on_global
display.roundtrip()
for cls in (WlCompositor, XdgWmBase, WpViewporter, WpSinglePixelBufferManagerV1):
    if cls not in globals_:
        raise SystemExit(f"{cls.name} is not advertised")

wm = globals_[XdgWmBase]
wm.dispatcher["ping"] = lambda wm_, serial: wm_.pong(serial)
surface = globals_[WlCompositor].create_surface()
viewport = globals_[WpViewporter].get_viewport(surface)
# A colour of its own from the app id, so windows can be told apart on a screenshot
shade = (sum(map(ord, app_id)) * 2654435761) & 0xFFFFFF
red, green, blue = (((shade >> s) & 0xFF) * 0x1010101 for s in (16, 8, 0))
buffer = globals_[WpSinglePixelBufferManagerV1].create_u32_rgba_buffer(red, green, blue,
                                                                       0xFFFFFFFF)
xdg_surface = wm.get_xdg_surface(surface)
toplevel = xdg_surface.get_toplevel()
toplevel.set_app_id(app_id)
toplevel.set_title(app_id)
if min_w:
    toplevel.set_min_size(min_w, min_h)
if ZxdgDecorationManagerV1 in globals_:
    globals_[ZxdgDecorationManagerV1].get_toplevel_decoration(toplevel).set_mode(2)  # server
pending = [0, 0]
size = [0, 0]


def write(path, w, h):
    with open(path + ".tmp", "w") as f:
        f.write(f"{w} {h}\n")
    os.replace(path + ".tmp", path)


asked = [0, 0]


def on_toplevel_configure(_toplevel, w, h, _states):
    pending[0], pending[1] = w, h
    # The least the compositor ever asked for, before the client holds to its minimum
    # (APP_ID.asked): one request below the minimum is enough to show
    if w and h:
        asked[0] = min(asked[0], w) if asked[0] else w
        asked[1] = min(asked[1], h) if asked[1] else h
        write(os.path.join(os.environ["RUN"], app_id + ".asked"), asked[0], asked[1])


def on_surface_configure(xs, serial):
    w = max(pending[0] or size[0] or width, min_w)
    h = max(pending[1] or size[1] or height, min_h)
    xs.ack_configure(serial)
    if [w, h] != size:
        size[0], size[1] = w, h
        viewport.set_destination(w, h)
        xs.set_window_geometry(0, 0, w, h)
        write(out, w, h)
    surface.attach(buffer, 0, 0)
    surface.damage_buffer(0, 0, 1, 1)
    surface.commit()


toplevel.dispatcher["configure"] = on_toplevel_configure
toplevel.dispatcher["close"] = lambda _toplevel: sys.exit(0)
xdg_surface.dispatcher["configure"] = on_surface_configure
surface.commit()
try:
    while display.dispatch(block=True) != -1:
        pass
except RuntimeError:  # the compositor went away
    pass
