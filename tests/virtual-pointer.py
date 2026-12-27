# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# virtual-pointer.py [X Y] : a mouse that stays plugged in, as wlrctl's does not. It moves the pointer to X, Y of the
# layout, or leaves it where it is, writes "there" to $RUN/pointer, waits for the file $RUN/click, clicks once without a move and
# writes "clicked". It goes away with the compositor. Used by tests/focus.sh.
import os
import sys
import time

from pywayland.client import Display
from pywayland.protocol.wayland import WlSeat
from pywayland.protocol_core import Argument, ArgumentType, Interface, Proxy


class ZwlrVirtualPointerV1(Interface):
    name = "zwlr_virtual_pointer_v1"
    version = 1


class ZwlrVirtualPointerV1Proxy(Proxy[ZwlrVirtualPointerV1]):
    """The first requests of the protocol, up to the last one used here: a request goes by its number."""

    interface = ZwlrVirtualPointerV1

    @ZwlrVirtualPointerV1.request(
        Argument(ArgumentType.Uint), Argument(ArgumentType.Fixed), Argument(ArgumentType.Fixed))
    def motion(self, when, dx, dy):
        self._marshal(0, when, dx, dy)

    @ZwlrVirtualPointerV1.request(*[Argument(ArgumentType.Uint)] * 5)
    def motion_absolute(self, when, x, y, x_extent, y_extent):
        self._marshal(1, when, x, y, x_extent, y_extent)

    @ZwlrVirtualPointerV1.request(*[Argument(ArgumentType.Uint)] * 3)
    def button(self, when, button, state):
        self._marshal(2, when, button, state)

    @ZwlrVirtualPointerV1.request(
        Argument(ArgumentType.Uint), Argument(ArgumentType.Uint), Argument(ArgumentType.Fixed))
    def axis(self, when, axis, value):
        self._marshal(3, when, axis, value)

    @ZwlrVirtualPointerV1.request()
    def frame(self):
        self._marshal(4)


ZwlrVirtualPointerV1._gen_c()
ZwlrVirtualPointerV1.proxy_class = ZwlrVirtualPointerV1Proxy


class ZwlrVirtualPointerManagerV1(Interface):
    name = "zwlr_virtual_pointer_manager_v1"
    version = 1


class ZwlrVirtualPointerManagerV1Proxy(Proxy[ZwlrVirtualPointerManagerV1]):
    interface = ZwlrVirtualPointerManagerV1

    @ZwlrVirtualPointerManagerV1.request(
        Argument(ArgumentType.Object, interface=WlSeat, nullable=True),
        Argument(ArgumentType.NewId, interface=ZwlrVirtualPointerV1))
    def create_virtual_pointer(self, seat):
        return self._marshal_constructor(0, ZwlrVirtualPointerV1, seat)


ZwlrVirtualPointerManagerV1._gen_c()
ZwlrVirtualPointerManagerV1.proxy_class = ZwlrVirtualPointerManagerV1Proxy


def say(what):
    path = os.path.join(os.environ["RUN"], "pointer")
    with open(path + ".tmp", "w") as f:
        f.write(what + "\n")
    os.replace(path + ".tmp", path)


managers = []


def on_global(registry, name, interface, _version):
    if interface == ZwlrVirtualPointerManagerV1.name:
        managers.append(registry.bind(name, ZwlrVirtualPointerManagerV1, 1))


display = Display()
display.connect()
registry = display.get_registry()
registry.dispatcher["global"] = on_global
display.roundtrip()
pointer = managers[0].create_virtual_pointer(None)
for dx, dy in ((-9000, -9000), (int(sys.argv[1]), int(sys.argv[2]))) if len(sys.argv) > 2 else ():
    pointer.motion(0, dx, dy)
    pointer.frame()
display.roundtrip()
say("there")
try:
    while not os.path.exists(os.path.join(os.environ["RUN"], "click")):
        display.roundtrip()
        time.sleep(0.05)
    for state in (1, 0):
        pointer.button(0, 0x110, state)  # BTN_LEFT
        pointer.frame()
        display.roundtrip()
    say("clicked")
    while display.dispatch(block=True) != -1:
        pass
except RuntimeError:  # the compositor went away
    pass
os._exit(0)
