# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# lock-surface.py HOW DIR : lock the session (ext-session-lock-v1) and show a lock surface on every output,
# as a lock screen does. What follows the first frame goes to the compositor together with it, so both are
# handled before the compositor gets to give the surface the focus:
#   show      nothing: the lock screen stays until DIR/unlock appears; DIR/keys holds the number of keys
#             pressed while it had the keyboard
#   vanish    the surfaces are destroyed; the session stays locked until DIR/unlock appears
#   unlock    the session is unlocked
#   kill      a request the protocol forbids: the compositor drops the client, the session stays locked
# Prints "shown" once the compositor has handled that ("dropped" for kill). Used by keyboard.sh and asan-run.sh.
import os
import sys
import time

from pywayland.client import Display
from pywayland.protocol.ext_session_lock_v1 import ExtSessionLockManagerV1
from pywayland.protocol.single_pixel_buffer_v1 import WpSinglePixelBufferManagerV1
from pywayland.protocol.viewporter import WpViewporter
from pywayland.protocol.wayland import WlCompositor, WlOutput, WlSeat

how, control = sys.argv[1], sys.argv[2]
if how not in ("show", "vanish", "unlock", "kill"):
    raise SystemExit(f"unknown way {how}")
globals_ = {}
outputs = []


def on_global(registry, name, interface, version):
    if interface == WlOutput.name:
        outputs.append(registry.bind(name, WlOutput, 1))
    for cls in (WlCompositor, WlSeat, WpViewporter, WpSinglePixelBufferManagerV1, ExtSessionLockManagerV1):
        if interface == cls.name:
            globals_[cls] = registry.bind(name, cls, 1)


display = Display()
display.connect()
registry = display.get_registry()
registry.dispatcher["global"] = on_global
display.roundtrip()
for needed in (WlCompositor, WlSeat, WpViewporter, WpSinglePixelBufferManagerV1, ExtSessionLockManagerV1):
    if needed not in globals_:
        raise SystemExit(f"{needed.name} is not advertised")

pressed = [0]
keyboards = []  # the one in use: a headless seat has a keyboard only while wtype runs


def write_keys():
    path = os.path.join(control, "keys")
    with open(path + ".tmp", "w") as f:
        f.write(f"{pressed[0]}\n")
    os.replace(path + ".tmp", path)


def on_key(_keyboard, _serial, _time, _key, state):
    if state:
        pressed[0] += 1
        write_keys()


def on_capabilities(seat, capabilities):
    keyboards.clear()
    if capabilities & 2:  # keyboard
        keyboard = seat.get_keyboard()
        keyboard.dispatcher["keymap"] = lambda _keyboard, _format, fd, _size: os.close(fd)
        keyboard.dispatcher["key"] = on_key
        keyboards.append(keyboard)


write_keys()
globals_[WlSeat].dispatcher["capabilities"] = on_capabilities
buffer = globals_[WpSinglePixelBufferManagerV1].create_u32_rgba_buffer(0, 0xFFFFFFFF, 0, 0xFFFFFFFF)
state = {}
lock = globals_[ExtSessionLockManagerV1].lock()
lock.dispatcher["locked"] = lambda _lock: state.update(locked=True)
lock.dispatcher["finished"] = lambda _lock: state.update(finished=True)
screens = []
for output in outputs:
    surface = globals_[WlCompositor].create_surface()
    screen = {"surface": surface, "viewport": globals_[WpViewporter].get_viewport(surface),
              "lock_surface": lock.get_lock_surface(surface, output), "configure": None}
    screen["lock_surface"].dispatcher["configure"] = (
        lambda _surface, serial, width, height, screen=screen: screen.update(configure=(serial, width, height)))
    screens.append(screen)
display.roundtrip()
if not state.get("locked") or not screens or any(s["configure"] is None for s in screens):
    raise SystemExit(f"not locked or not configured: {state}")

for screen in screens:
    serial, width, height = screen["configure"]
    screen["lock_surface"].ack_configure(serial)
    screen["viewport"].set_destination(width, height)
    screen["surface"].attach(buffer, 0, 0)
    screen["surface"].damage(0, 0, width, height)
    screen["surface"].commit()
if how == "vanish":
    for screen in screens:
        screen["lock_surface"].destroy()
        screen["viewport"].destroy()
        screen["surface"].destroy()
elif how == "unlock":
    lock.unlock_and_destroy()
elif how == "kill":
    # a second lock surface on an output that has one; libwayland would tell of the error on stderr
    os.dup2(os.open(os.devnull, os.O_WRONLY), 2)
    again = lock.get_lock_surface(globals_[WlCompositor].create_surface(), outputs[0])
try:
    ended = display.roundtrip() == -1
except RuntimeError:
    ended = True
print("dropped" if ended else "shown", flush=True)
if ended or how == "unlock":
    os._exit(0)  # nothing to tell a compositor that is gone or has unlocked
while not os.path.exists(os.path.join(control, "unlock")):
    display.roundtrip()
    time.sleep(0.05)
lock.unlock_and_destroy()
display.roundtrip()
