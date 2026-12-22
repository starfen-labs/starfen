/// Lets the agent's commands in there wait while it's the user's turn, in Python.
pub const HOLD: &str = r#""""While it's the user's turn, the agent's commands wait here until input ends, so none sees what
the user types; windows and ports go on. It prints the waiting PIDs, again after each input line."""

import ctypes, os, pwd, signal, sys, time
from ctypes import POINTER, byref, c_char_p, c_int, c_long, c_ulong, c_void_p

agent = pwd.getpwnam("agent").pw_uid


def read(path):
    try:
        with open(f"/proc/{path}", "rb") as file:
            return file.read()
    except OSError:
        return b""  # It's over by now.


def windows():
    """The processes that have a window."""
    try:
        x = ctypes.CDLL("libX11.so.6")
    except OSError:
        return set()
    x.XOpenDisplay.argtypes, x.XOpenDisplay.restype = [c_char_p], c_void_p
    x.XDefaultRootWindow.argtypes, x.XDefaultRootWindow.restype = [c_void_p], c_ulong
    x.XInternAtom.argtypes, x.XInternAtom.restype = [c_void_p, c_char_p, c_int], c_ulong
    x.XGetWindowProperty.argtypes = [c_void_p, c_ulong, c_ulong, c_long, c_long, c_int, c_ulong]
    x.XGetWindowProperty.argtypes += [c_void_p] * 5
    x.XCloseDisplay.argtypes = [c_void_p]
    # A window can close in the meantime. Without this, that would be the end.
    ignore = ctypes.CFUNCTYPE(c_int, c_void_p, c_void_p)(lambda *_: 0)
    x.XSetErrorHandler(ignore)
    screen = x.XOpenDisplay(b":1")
    if not screen:
        return set()

    def ask(window, name):
        name = x.XInternAtom(screen, name, 0)
        kind, size, count, rest, values = c_ulong(), c_int(), c_ulong(), c_ulong(), POINTER(c_ulong)()
        more = [byref(one) for one in (kind, size, count, rest, values)]
        x.XGetWindowProperty(screen, window, name, 0, 4096, 0, 0, *more)
        return values[: count.value] if values and size.value == 32 else []

    root = x.XDefaultRootWindow(screen)
    found = {one for window in ask(root, b"_NET_CLIENT_LIST") for one in ask(window, b"_NET_WM_PID")}
    x.XCloseDisplay(screen)
    return found


def servers(processes):
    """Those that answer on a port."""
    lines = (read("net/tcp") + read("net/tcp6")).decode().splitlines()
    ports = {f"socket:[{line.split()[9]}]" for line in lines if line.split()[3] == "0A"}

    def is_one(process):
        try:
            files = [f"/proc/{process}/fd/{file}" for file in os.listdir(f"/proc/{process}/fd")]
            return any(os.path.islink(file) and os.readlink(file) in ports for file in files)
        except OSError:
            return False

    return {process for process in processes if is_one(process)}


held, free = set(), set()


def look():
    """Stop what's new, and tell which commands wait."""
    for _ in range(100):
        parents, theirs, commands = {}, set(), set()
        for process in map(int, filter(str.isdigit, os.listdir("/proc"))):
            status = dict(line.split(b":\t", 1) for line in read(f"{process}/status").splitlines() if b":\t" in line)
            parents[process] = int(status.get(b"PPid", 0))
            group = read(f"{process}/cgroup")
            is_agent = status.get(b"Uid", b"").startswith(b"%d\t" % agent)
            if not is_agent or b"/user-%d.slice" % agent in group or b"/system.slice" in group:
                continue  # It's on the desktop, or nothing of the agent.
            if b"STARFEN_OWN=1" not in read(f"{process}/environ").split(b"\0"):
                theirs.add(process)
            elif status[b"Name"] == b"timeout":
                commands.add(process)

        def is_from(process, those):
            while process and process not in those:
                process = parents.get(process)
            return bool(process)

        free.update(windows() | servers(theirs))
        new = {one for one in theirs - held if not is_from(one, free)}
        for one in new:
            try:
                os.kill(one, signal.SIGSTOP)
            except ProcessLookupError:
                pass
        held.update(new)
        parts = {command: {one for one in theirs if is_from(one, {command})} for command in commands}
        if not new and all(parts.values()):
            break
        if not new:
            time.sleep(0.01)  # One of them is just about to begin.
    return [command for command, of_it in parts.items() if of_it and of_it <= held]


for end in signal.SIGTERM, signal.SIGHUP:
    signal.signal(end, lambda *_: sys.exit())
try:
    print(*look(), flush=True)
    for _ in sys.stdin.buffer:
        print(*look(), flush=True)
finally:
    for one in held:
        try:
            os.kill(one, signal.SIGCONT)
        except ProcessLookupError:
            pass
"#;
