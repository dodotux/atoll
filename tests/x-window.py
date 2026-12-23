# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# x-window.py NAME:TYPE[,TYPE...]:X,Y,WIDTH,HEIGHT[:PARENT] ... : an X11 program with these windows, made as
# Qt makes them: none is shown yet, every one takes input and names WM_TAKE_FOCUS, NAME is its WM_CLASS
# and title. TYPE is the end of a _NET_WM_WINDOW_TYPE_ atom (UTILITY), a whole name (_KDE_...)
# or MODAL, which sets the state _NET_WM_STATE_MODAL;
# PARENT is an earlier NAME, or the id of a window of another program, for WM_TRANSIENT_FOR.
# It writes one byte to $RUN/NAME.keys for every key pressed in a window and reads commands, one per line,
# from the fifo $RUN/x.ctl:
#   show NAME       map the window
#   showask NAME    map it and ask for its activation as soon as the X server has mapped it, as Qt does for
#                   show() followed by activateWindow()
#   flashask NAME   the same, and unmap it right after, before it can be drawn
#   hide NAME       unmap it, as XWithdrawWindow does
#   type NAME TYPE[,TYPE...]
#                   change the types, for the next show
#   ask NAME        ask the window manager to activate it (_NET_ACTIVE_WINDOW)
# $RUN/x.done gets a line after every command the X server has carried out, and "asked NAME" once a window shown
# with showask or flashask has asked. It needs libX11 alone, which comes with cairo. Used by tests/popups.sh.
import ctypes
import os
import select
import sys

KEY_PRESS, MAP_NOTIFY, CLIENT_MESSAGE = 2, 19, 33
KEY_PRESS_MASK, STRUCTURE_MASK = 1 << 0, 1 << 17
SUBSTRUCTURE_MASKS = (1 << 19) | (1 << 20)
XA_ATOM = 4

x11 = ctypes.CDLL("libX11.so.6")
Window = Atom = ctypes.c_ulong
Display = ctypes.c_void_p


class XWMHints(ctypes.Structure):
    _fields_ = [("flags", ctypes.c_long), ("input", ctypes.c_int), ("initial_state", ctypes.c_int),
                ("icon_pixmap", ctypes.c_ulong), ("icon_window", Window), ("icon_x", ctypes.c_int),
                ("icon_y", ctypes.c_int), ("icon_mask", ctypes.c_ulong), ("window_group", ctypes.c_ulong)]


class XClassHint(ctypes.Structure):
    _fields_ = [("res_name", ctypes.c_char_p), ("res_class", ctypes.c_char_p)]


class XSizeHints(ctypes.Structure):
    _fields_ = [("flags", ctypes.c_long)] + [(f"n{i}", ctypes.c_int) for i in range(17)]


class XAnyEvent(ctypes.Structure):
    _fields_ = [("type", ctypes.c_int), ("serial", ctypes.c_ulong), ("send_event", ctypes.c_int),
                ("display", Display), ("window", Window)]


class XClientMessageEvent(ctypes.Structure):
    _fields_ = XAnyEvent._fields_ + [("message_type", Atom), ("format", ctypes.c_int),
                                     ("data", ctypes.c_long * 5)]


class XEvent(ctypes.Union):
    _fields_ = [("any", XAnyEvent), ("client", XClientMessageEvent), ("pad", ctypes.c_long * 24)]


def declare(name, result, *arguments):
    function = getattr(x11, name)
    function.restype, function.argtypes = result, arguments
    return function


number, unsigned, pointer = ctypes.c_int, ctypes.c_uint, ctypes.c_void_p
declare("XOpenDisplay", Display, ctypes.c_char_p)
declare("XDefaultRootWindow", Window, Display)
declare("XCreateSimpleWindow", Window, Display, Window, number, number, unsigned, unsigned, unsigned,
        ctypes.c_ulong, ctypes.c_ulong)
declare("XInternAtom", Atom, Display, ctypes.c_char_p, number)
declare("XChangeProperty", number, Display, Window, Atom, Atom, number, number, pointer, number)
declare("XSetWMProtocols", number, Display, Window, pointer, number)
declare("XSetWMHints", number, Display, Window, pointer)
declare("XSetWMNormalHints", None, Display, Window, pointer)
declare("XSetClassHint", number, Display, Window, pointer)
declare("XStoreName", number, Display, Window, ctypes.c_char_p)
declare("XSetTransientForHint", number, Display, Window, Window)
declare("XSelectInput", number, Display, Window, ctypes.c_long)
declare("XMapWindow", number, Display, Window)
declare("XWithdrawWindow", number, Display, Window, number)
declare("XSendEvent", number, Display, Window, number, ctypes.c_long, pointer)
declare("XSync", number, Display, number)
declare("XPending", number, Display)
declare("XNextEvent", number, Display, pointer)
declare("XConnectionNumber", number, Display)

run = os.environ["RUN"]
display = x11.XOpenDisplay(None)
if not display:
    raise SystemExit("no X server")
root = x11.XDefaultRootWindow(display)
windows = {}
modal = set()


def atom(name):
    return x11.XInternAtom(display, name.encode(), 0)


def set_atoms(window, property_, names):
    atoms = (Atom * len(names))(*map(atom, names))
    x11.XChangeProperty(display, window, atom(property_), XA_ATOM, 32, 0, atoms, len(names))


def set_types(window, types):
    types = types.split(",")
    names = [t if t.startswith("_") else "_NET_WM_WINDOW_TYPE_" + t for t in types if t != "MODAL"]
    set_atoms(window, "_NET_WM_WINDOW_TYPE", names)
    (modal.add if "MODAL" in types else modal.discard)(window)


def append(path, text):
    with open(os.path.join(run, path), "a") as f:
        f.write(text)


for spec in sys.argv[1:]:
    name, types, place, *parent = spec.split(":")
    x, y, width, height = map(int, place.split(","))
    window = x11.XCreateSimpleWindow(display, root, x, y, width, height, 0, 0, 0x3060C0)
    windows[name] = window
    set_types(window, types)
    protocols = (Atom * 2)(atom("WM_DELETE_WINDOW"), atom("WM_TAKE_FOCUS"))
    x11.XSetWMProtocols(display, window, protocols, 2)
    x11.XSetWMHints(display, window, ctypes.byref(XWMHints(flags=1, input=1)))
    # the place is the user's and the program's (USPosition | PPosition), so it is kept
    x11.XSetWMNormalHints(display, window, ctypes.byref(XSizeHints(1 | 4)))
    x11.XSetClassHint(display, window, ctypes.byref(XClassHint(name.encode(), name.encode())))
    x11.XStoreName(display, window, name.encode())
    if parent:
        x11.XSetTransientForHint(display, window, windows.get(parent[0]) or int(parent[0]))
    x11.XSelectInput(display, window, KEY_PRESS_MASK | STRUCTURE_MASK)
    append(name + ".keys", "")
    append(name + ".id", str(window))


asking = {}  # what to do with a window once it is mapped: showask or flashask


def ask(window):
    event = XEvent()
    event.client = XClientMessageEvent(type=CLIENT_MESSAGE, window=window, format=32,
                                       message_type=atom("_NET_ACTIVE_WINDOW"))
    event.client.data[0] = 1  # asked by a program
    x11.XSendEvent(display, root, 0, SUBSTRUCTURE_MASKS, ctypes.byref(event))
    x11.XSync(display, 0)


def command(verb, name, *types):
    window = windows[name]
    if verb in ("show", "showask", "flashask"):
        if verb != "show":
            asking[window] = verb
        # A window manager clears the state of a window that is not shown, so it is set for every show
        if window in modal:
            set_atoms(window, "_NET_WM_STATE", ["_NET_WM_STATE_MODAL"])
        x11.XMapWindow(display, window)
    elif verb == "hide":
        x11.XWithdrawWindow(display, window, 0)
    elif verb == "type":
        set_types(window, types[0])
    elif verb == "ask":
        ask(window)
    else:
        raise SystemExit(f"no such command: {verb}")


# Open for writing too, so the fifo has no end while the shell writes line by line
control = os.open(os.path.join(run, "x.ctl"), os.O_RDWR)
x11.XSync(display, 0)
append("x.done", "ready\n")
names = {window: name for name, window in windows.items()}
event, left = XEvent(), b""
while True:
    while x11.XPending(display):
        x11.XNextEvent(display, ctypes.byref(event))
        if event.any.type == KEY_PRESS:
            append(names[event.any.window] + ".keys", "k")
        elif event.any.type == MAP_NOTIFY and event.any.window in asking:
            ask(event.any.window)
            if asking.pop(event.any.window) == "flashask":
                x11.XWithdrawWindow(display, event.any.window, 0)
                x11.XSync(display, 0)
            append("x.done", f"asked {names[event.any.window]}\n")
    if control in select.select([x11.XConnectionNumber(display), control], [], [])[0]:
        *lines, left = (left + os.read(control, 4096)).split(b"\n")
        for line in lines:
            command(*line.decode().split())
            x11.XSync(display, 0)
            append("x.done", line.decode() + "\n")
