# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Clients for packages/labwc/keyboard.sh (patch 0008). PROTO is a directory holding the Python
# bindings of dodo-keyboard-layout-v1.xml made by pywayland.scanner (module dodo_keyboard_layout_v1).
#   keyboard.py PROTO state           one line: "us:English (US),ru:Russian current=0 previous=0
#                                     locks=0,0"; a layout with a variant is "us(intl):…"
#   keyboard.py PROTO set N           set N with the serial of the last done, then the state line;
#                                     "error N" on a protocol error
#   keyboard.py PROTO setserial S N   set N with serial S, then as set
#   keyboard.py PROTO rel HOW         set_relative (last, next, prev, or a number), then as set
#   keyboard.py PROTO orphan N        destroy the manager, then set N through the layout object, then
#                                     as set
#   keyboard.py PROTO watch FILE      one line per event into FILE until killed: "layout 0 us",
#                                     "current 1", "previous 0", "locks 0,0", "done 0" (with its
#                                     serial)
#   keyboard.py PROTO churn N         N times: connect, bind, read the state, destroy, disconnect;
#                                     then the state line of a last client
#   keyboard.py PROTO lock DIR        lock the session (ext-session-lock-v1), print "locked", then
#                                     unlock when DIR/unlock appears, or exit without unlocking
#                                     when DIR/die appears
#   keyboard.py PROTO sandboxed       "plain=yes|no sandboxed=yes|no": whether the manager is in the
#                                     registry of a plain client and of one behind a security context
import ctypes
import os
import socket
import sys
import time

import pywayland.protocol.wayland as wayland
from pywayland import ffi
from pywayland.client import Display

# The generated module imports wl_seat from a sibling module "wayland"; it must be pywayland's own,
# so that a seat bound here is the same class it expects.
sys.modules["wayland"] = wayland
with open(os.path.join(sys.argv[1], "dodo_keyboard_layout_v1.py")) as f:
    source = f.read().replace("from .wayland import", "from wayland import")
proto = type(sys)("dodo_keyboard_layout_v1")
exec(compile(source, "dodo_keyboard_layout_v1.py", "exec"), proto.__dict__)

MANAGER = "dodo_keyboard_layout_manager_v1"
libwl = ctypes.CDLL("libwayland-client.so.0")
libwl.wl_display_get_protocol_error.restype = ctypes.c_uint32
libwl.wl_display_get_protocol_error.argtypes = [
    ctypes.c_void_p, ctypes.POINTER(ctypes.c_void_p), ctypes.POINTER(ctypes.c_uint32)]


class Client:
    def __init__(self, name=None, on_event=None):
        self.display = Display(name)
        self.display.connect()
        self.globals = {}
        self.layouts = {}
        self.current = None
        self.previous = None
        self.locks = None
        self.done = 0
        self.serial = None
        self.on_event = on_event or (lambda line: None)
        registry = self.display.get_registry()
        registry.dispatcher["global"] = self._global
        self.display.roundtrip()
        self.registry = registry
        self.keyboard = None

    def _global(self, registry, name, interface, version):
        self.globals[interface] = (name, version)

    def bind(self):
        name, _ = self.globals[MANAGER]
        seat_name, _ = self.globals["wl_seat"]
        self.manager = self.registry.bind(name, proto.DodoKeyboardLayoutManagerV1, 1)
        self.seat = self.registry.bind(seat_name, wayland.WlSeat, 1)
        kb = self.manager.get_keyboard(self.seat)
        kb.dispatcher["layout"] = self._layout
        kb.dispatcher["current"] = self._current
        kb.dispatcher["previous"] = self._previous
        kb.dispatcher["locks"] = self._locks
        kb.dispatcher["done"] = self._done
        self.keyboard = kb
        self.roundtrip()
        return self

    def _layout(self, _kb, index, name, code, variant):
        if index == 0:
            self.layouts = {}
        self.layouts[index] = (f"{code}({variant})" if variant else code, name)
        self.on_event(f"layout {index} {code}")

    def _current(self, _kb, index):
        self.current = index
        self.on_event(f"current {index}")

    def _previous(self, _kb, index):
        self.previous = index
        self.on_event(f"previous {index}")

    def _locks(self, _kb, caps, num):
        self.locks = f"{caps},{num}"
        self.on_event(f"locks {self.locks}")

    def _done(self, _kb, serial):
        self.done += 1
        self.serial = serial
        self.on_event(f"done {serial}")

    def roundtrip(self):
        if self.display.roundtrip() == -1:
            ptr = int(ffi.cast("uintptr_t", self.display._ptr))
            print(f"error {libwl.wl_display_get_protocol_error(ptr, None, None)}")
            sys.exit(1)

    def state(self):
        names = ",".join(f"{code}:{name}" for _, (code, name) in sorted(self.layouts.items()))
        return f"{names} current={self.current} previous={self.previous} locks={self.locks}"

    def close(self):
        self.keyboard.destroy()
        self.manager.destroy()
        self.display.roundtrip()
        self.display.disconnect()


HOW = {"last": 0, "next": 1, "prev": 2}


def main():
    cmd = sys.argv[2]
    if cmd == "state":
        print(Client().bind().state())
    elif cmd in ("set", "setserial", "rel", "orphan"):
        c = Client().bind()
        if cmd == "orphan":
            c.manager.destroy()
            c.roundtrip()
            c.keyboard.set(c.serial, int(sys.argv[3]))
        elif cmd == "set":
            c.keyboard.set(c.serial, int(sys.argv[3]))
        elif cmd == "setserial":
            c.keyboard.set(int(sys.argv[3]), int(sys.argv[4]))
        else:
            how = sys.argv[3]
            c.keyboard.set_relative(HOW[how] if how in HOW else int(how))
        c.roundtrip()
        c.roundtrip()
        print(c.state())
    elif cmd == "watch":
        out = open(sys.argv[3], "a", buffering=1)
        c = Client(on_event=lambda line: out.write(line + "\n")).bind()
        while c.display.dispatch(block=True) != -1:
            pass
    elif cmd == "churn":
        for _ in range(int(sys.argv[3])):
            c = Client().bind()
            if c.done != 1:
                raise SystemExit(f"no state on bind: done={c.done}")
            c.close()
        print(Client().bind().state())
    elif cmd == "lock":
        lock_session(sys.argv[3])
    elif cmd == "sandboxed":
        sandboxed()
    else:
        raise SystemExit(f"unknown command {cmd}")


def lock_session(control):
    from pywayland.protocol.ext_session_lock_v1 import ExtSessionLockManagerV1

    c = Client()
    name, _ = c.globals["ext_session_lock_manager_v1"]
    manager = c.registry.bind(name, ExtSessionLockManagerV1, 1)
    lock = manager.lock()
    state = {}
    lock.dispatcher["locked"] = lambda _l: state.update(locked=True)
    lock.dispatcher["finished"] = lambda _l: state.update(finished=True)
    c.display.roundtrip()
    print("locked" if state.get("locked") else f"not locked {state}", flush=True)
    while True:
        if os.path.exists(os.path.join(control, "unlock")):
            lock.unlock_and_destroy()
            c.display.roundtrip()
            print("unlocked", flush=True)
            return
        if os.path.exists(os.path.join(control, "die")):
            os._exit(0)
        time.sleep(0.05)


def sandboxed():
    from pywayland.protocol.security_context_v1 import WpSecurityContextManagerV1

    plain = Client()
    name, _ = plain.globals["wp_security_context_manager_v1"]
    manager = plain.registry.bind(name, WpSecurityContextManagerV1, 1)
    path = os.path.join(os.environ["XDG_RUNTIME_DIR"], "sandbox-0")
    listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    listener.bind(path)
    listener.listen()
    close_r, close_w = os.pipe()
    context = manager.create_listener(listener.fileno(), close_r)
    context.set_sandbox_engine("org.dodotux.test")
    context.set_app_id("sandboxed")
    context.commit()
    plain.display.roundtrip()
    inside = Client(path)
    print(f"plain={'yes' if MANAGER in plain.globals else 'no'} "
          f"sandboxed={'yes' if MANAGER in inside.globals else 'no'}")
    os.close(close_w)


if __name__ == "__main__":
    main()
    # pywayland can crash while the interpreter tears its objects down; the answer is printed by now
    sys.stdout.flush()
    os._exit(0)
