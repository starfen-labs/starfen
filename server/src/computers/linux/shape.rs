/// Lets what's on the screen fit into the shape of the user's phone, in Python.
pub const SHAPE: &str = r#""""While the user has the screen in the shape of their phone, everything on it is drawn so many times
as large, and windows that don't fit fill it. Once input ends, it's all as it was."""

import ctypes, select, signal, subprocess, sys, time
from ctypes import POINTER, byref, c_char_p, c_int, c_long, c_uint, c_ulong, c_void_p


def draw(times):
    """Programs hear of that at once, and also those that begin later. A frame has to be told apart."""
    frames = "Arc" if times == 1 else "Default-xhdpi"
    for place, kind, value in ("xsettings/Gdk/WindowScalingFactor", "int", times), ("xfwm4/general/theme", "string", frames):
        channel, _, name = place.partition("/")
        order = ["xfconf-query", "-c", channel, "-p", f"/{name}", "-n", "-t", kind, "-s", str(value)]
        subprocess.run(order, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, timeout=5, check=False)


class Message(ctypes.Structure):
    _fields_ = [("type", c_int), ("serial", c_ulong), ("sent", c_int), ("screen", c_void_p), ("window", c_ulong)]
    _fields_ += [("name", c_ulong), ("format", c_int), ("data", c_long * 5), ("rest", c_long * 12)]


x = ctypes.CDLL("libX11.so.6")
x.XOpenDisplay.argtypes, x.XOpenDisplay.restype = [c_char_p], c_void_p
x.XDefaultRootWindow.argtypes, x.XDefaultRootWindow.restype = [c_void_p], c_ulong
x.XInternAtom.argtypes, x.XInternAtom.restype = [c_void_p, c_char_p, c_int], c_ulong
x.XGetWindowProperty.argtypes = [c_void_p, c_ulong, c_ulong, c_long, c_long, c_int, c_ulong] + [c_void_p] * 5
x.XGetGeometry.argtypes = [c_void_p, c_ulong] + [c_void_p] * 7
x.XSendEvent.argtypes = [c_void_p, c_ulong, c_int, c_long, c_void_p]
x.XSync.argtypes = [c_void_p, c_int]
# A window can close in the meantime. Without this, that would be the end.
ignore = ctypes.CFUNCTYPE(c_int, c_void_p, c_void_p)(lambda *_: 0)
x.XSetErrorHandler(ignore)
screen = x.XOpenDisplay(None)
root = x.XDefaultRootWindow(screen)
names = b"_NET_CLIENT_LIST", b"_NET_WORKAREA", b"_NET_FRAME_EXTENTS", b"_NET_WM_STATE"
names += b"_NET_WM_STATE_MAXIMIZED_VERT", b"_NET_WM_STATE_MAXIMIZED_HORZ", b"_NET_WM_STATE_FULLSCREEN"
LIST, ROOM, EDGES, STATE, HIGH, WIDE, WHOLE = [x.XInternAtom(screen, name, 0) for name in names]


def ask(window, name):
    kind, size, count, rest, values = c_ulong(), c_int(), c_ulong(), c_ulong(), POINTER(c_ulong)()
    more = [byref(one) for one in (kind, size, count, rest, values)]
    x.XGetWindowProperty(screen, window, name, 0, 4096, 0, 0, *more)
    return values[: count.value] if values and size.value == 32 else []


def size(window):
    """How large it is with its frame."""
    top, left, right, width, height, edge, depth = c_ulong(), c_int(), c_int(), c_uint(), c_uint(), c_uint(), c_uint()
    x.XGetGeometry(screen, window, *[byref(one) for one in (top, left, right, width, height, edge, depth)])
    edges = (ask(window, EDGES) + [0] * 4)[:4]
    return width.value + edges[0] + edges[1], height.value + edges[2] + edges[3]


def fill(window, does):
    message = Message(type=33, window=window, name=STATE, format=32, data=(int(does), HIGH, WIDE, 2, 0))
    x.XSendEvent(screen, root, 0, 1 << 19 | 1 << 20, byref(message))


filled = set()


def look():
    """Fill the screen with each window that doesn't fit."""
    room = ask(root, ROOM)[2:4]
    for window in ask(root, LIST) if room else []:
        if window in filled or {HIGH, WIDE, WHOLE} & set(ask(window, STATE)):
            continue
        if any(there > most for there, most in zip(size(window), room)):
            fill(window, True)
            filled.add(window)
    x.XSync(screen, 0)


for end in signal.SIGTERM, signal.SIGHUP:
    signal.signal(end, lambda *_: sys.exit())
try:
    draw(int(sys.stdin.buffer.readline()))
    print("ready", flush=True)
    while not select.select([sys.stdin], [], [], 0.2)[0]:
        look()
finally:
    for window in filled & set(ask(root, LIST)):
        fill(window, False)
    x.XSync(screen, 0)
    draw(1)
"#;
