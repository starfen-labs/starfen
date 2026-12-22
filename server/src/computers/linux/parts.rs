/// Asks the programs in there what can be pressed or filled in on the screen, in Python.
pub const PARTS: &str = r#""""What can be pressed or filled in on the screen, as told to screen readers. Each input line gets
a JSON line: an empty one lists the parts; an `id` and `name` get its corner, or null if gone."""

import json, sys, time, warnings
from collections import Counter
from functools import cache

import gi

gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, Gio, GLib

State, Action, Text, Value = Atspi.StateType, Atspi.Action, Atspi.Text, Atspi.Value

# How many seconds all of it may take, and how many milliseconds a program may take for an answer.
LONGEST = 2
PATIENCE = 700

# What's in the same place after so many seconds stands still. After so many tries, it doesn't matter.
STILL = 0.12
TRIES = 12

# All of the screen. `setup.sh` says how large that is.
SCREEN = (0, 0, 1280, 800)

# What programs say about a part that does something itself. Others only pass a click on.
PRESSED = {"press", "click", "jump", "open", "select", "activate", "check", "uncheck", "toggle"}

# These count even if they say nothing like that, and all of these even if they have no name.
ALWAYS = {"spin button", "slider", "page tab", "terminal"}
KNOWN = {"button", "push button", "toggle button", "check box", "radio button", "link"}
KNOWN |= {"entry", "text", "password text", "combo box"} | ALWAYS


class Part:
    """Something on the screen, with all that shows in it."""

    def __init__(self, node, states, clip, up=None):
        self.node, self.states, self.up, self.below = node, states, up, []
        self.role, self.name = node.get_role_name(), name(node.get_name())
        box = node.get_extents(Atspi.CoordType.SCREEN)
        self.corner = box.x, box.y
        self.box = cut((box.x, box.y, box.x + box.width, box.y + box.height), clip)

    def has(self, state):
        return self.states.contains(state)

    def all(self):
        yield self
        for one in self.below:
            yield from one.all()

    def above(self):
        one = self
        while one := one.up:
            yield one

    def words(self):
        """What can be read in it."""
        inside = [word for one in self.below for word in one.words()]
        return inside or [self.name] * bool(self.name)

    def is_there(self, least=3):
        left, top, right, bottom = self.box
        return right - left >= least and bottom - top >= least

    def can_be_used(self):
        if self.role == "separator" or not self.is_there():
            return False
        if self.up and self.up.has(State.EDITABLE):
            return self.role in ("button", "link")
        if self.has(State.EDITABLE) or self.has(State.SELECTABLE) or self.role in ALWAYS:
            return True
        action = self.node.get_action_iface()
        return bool(action and Action.get_n_actions(action)) and (
            Action.get_action_name(action, 0) in PRESSED
        )


def tidy(text, most=80):
    text = " ".join((text or "").replace("\ufffc", " ").split())
    return text if len(text) <= most else text[: most - 1].rstrip() + "…"


def name(text):
    """What something is called, without what Chromium adds to that: how much memory a tab needs, and
    what to do about a picture that nobody described."""
    text = (text or "").partition(" - Memory usage - ")[0]
    return tidy(text.replace("To get missing image descriptions, open the context menu.", ""))


def cut(box, by):
    """The part of one box that's in the other one too."""
    return max(box[0], by[0]), max(box[1], by[1]), min(box[2], by[2]), min(box[3], by[3])


def walk(node, states, clip, end, up=None, depth=0):
    part = Part(node, states, clip, up)
    if part.role in ("frame", "window", "dialog", "document web", "scroll pane"):
        clip = part.box
    for place in range(node.get_child_count() if depth < 150 else 0):
        if time.monotonic() > end:
            break
        try:
            child = node.get_child_at_index(place)
            states = child and child.get_state_set()
            if states and states.contains(State.SHOWING):
                part.below.append(walk(child, states, clip, end, part, depth + 1))
        except GLib.Error:
            pass  # It's gone by now.
    return part


def useful(window):
    """What can be used in a window. A box with such parts in it doesn't count itself."""
    found = [part for part in window.all() if part.can_be_used()]
    boxes = {id(up) for part in found for up in part.above()}

    def counts(part):
        if part.role in KNOWN:
            return True
        return bool(part.words()) and (part.role == "menu" or id(part) not in boxes)

    return list(filter(counts, found))


def content(part):
    """What's filled in or chosen. Of a password, only whether there is one."""
    node, is_field = part.node, part.has(State.EDITABLE)
    if part.role == "slider":
        value = node.get_value_iface()
        return f"{Value.get_current_value(value):g}" if value else None
    if part.role == "combo box" and not is_field and node.get_child_count():
        chosen = node.get_child_at_index(0).get_selection_iface()
        chosen = chosen and Atspi.Selection.get_selected_child(chosen, 0)
        if chosen:
            return tidy(chosen.get_name())
    text = node.get_text_iface()
    if not text or not is_field and part.role != "combo box":
        return None
    size = Text.get_character_count(text)
    if part.role == "password text":
        return "•••" if size else ""
    return tidy(Text.get_text(text, 0, min(size, 400)))


def middle(part):
    """Where to press it. A link can go over two lines, and then the middle of its box isn't on it."""
    left, top, right, bottom = part.box
    if part.role == "link" and bottom - top > 30:
        for word in part.all():
            text = word.role == "static" and word.node.get_text_iface()
            if text and Text.get_character_count(text) > 1:
                letter = Text.get_character_extents(text, 1, Atspi.CoordType.SCREEN)
                x, y = letter.x + letter.width // 2, letter.y + letter.height // 2
                if left < x < right and top < y < bottom:
                    return x, y
    return (left + right) // 2, (top + bottom) // 2


def near(those, common):
    """Tell parts with the same name apart by the box that each one is in: by what that's called, or
    else by what it says. What's `common` is in several of them, so it doesn't help."""
    within = Counter(id(up) for part in those for up in part.above())
    for part in those:
        home, label = part, ""
        while not label and home.up and within[id(home.up)] == 1:
            home = home.up
            inside = [word for one in home.below for word in one.words()]
            label = home.name if home.name != tidy(" ".join(inside)) else ""
        words = [one.name for one in home.all() if not one.below and id(one) not in common]
        words = " ".join(word for word, last in zip(words, [None, *words]) if word != last)
        yield id(part), tidy(label or words, 50)


def describe(part, around):
    is_field, value = part.has(State.EDITABLE), content(part)
    called = part.name if is_field else part.name or tidy(" ".join(part.words()))
    is_on = part.has(State.CHECKED) or part.has(State.PRESSED)
    flags = {
        "on": is_on,
        "off": part.has(State.CHECKABLE) and not is_on,
        "selected": part.has(State.SELECTED),
        "open": part.has(State.EXPANDED),
        "focused": part.has(State.FOCUSED),
        "disabled": not part.has(State.SENSITIVE),
    }
    return {
        "id": f"{part.node.app.bus_name} {part.node.path}",
        "corner": part.corner,
        "at": middle(part),
        "role": part.role,
        "name": called,
        "near": around if around != called else "",  # Only if there are others with that name.
        "value": value if is_field or value != called else None,
        "flags": [flag for flag, is_so in flags.items() if is_so],
    }


def look():
    end = time.monotonic() + LONGEST
    desktop = Atspi.get_desktop(0)
    front, bar = [], []
    for place in range(desktop.get_child_count()):
        try:
            program = desktop.get_child_at_index(place)
            is_bar = program.get_name() == "xfce4-panel"
            for number in range(program.get_child_count()):
                window = program.get_child_at_index(number)
                states = window.get_state_set()
                if states.contains(State.ACTIVE) or is_bar and states.contains(State.SHOWING):
                    window = walk(window, states, SCREEN, end)
                    if window.is_there():
                        (bar if is_bar else front).append(window)
        except (GLib.Error, AttributeError):
            pass  # It's busy, or gone by now.

    parts, url = [part for window in front for part in useful(window)], None
    title = " ".join(window.name for window in front).strip() if parts else None
    pages = [part for window in front for part in window.all() if part.role == "document web"]
    if pages:
        page = max(pages, key=lambda one: (one.box[2] - one.box[0]) * (one.box[3] - one.box[1]))
        about = Atspi.Document.get_document_attributes(page.node.get_document_iface())
        title, url = page.name or title, tidy(about.get("URI"), 300)
        inside = {id(part) for part in page.all()}

        def order(part):
            """First what the browser asks, then the page, and then all that's around it."""
            if id(part) in inside:
                return 1
            return 2 - 2 * any(up.role in ("alert", "dialog") for up in part.above())

        parts.sort(key=order)
    parts += [part for window in bar for part in useful(window)]

    same, around = {}, {}
    for part in parts:
        same.setdefault((part.role, part.name), []).append(part)
    same = [those for those in same.values() if len(those) > 1]
    common = {id(one) for those in same for part in those for one in part.all()}
    for those in same:
        around.update(near(those, common))
    parts = [describe(part, around.get(id(part))) for part in parts]
    return {"title": title, "url": url, "parts": parts}


def find(part):
    """Ask the program itself, because only that knows its parts as they are now."""
    program, path, called = part.split(" ", 2)
    atspi = "org.a11y.atspi."

    def ask(interface, method, what=None):
        return bus().call_sync(program, path, interface, method, what, None, 0, PATIENCE).unpack()[0]

    try:
        if not ask(atspi + "Accessible", "GetState")[0] >> State.SHOWING & 1:
            return None
        which = GLib.Variant("(ss)", (atspi + "Accessible", "Name"))
        if name(ask("org.freedesktop.DBus.Properties", "Get", which)) not in ("", called):
            return None
        corner = last = None
        for _ in range(TRIES):
            corner = ask(atspi + "Component", "GetExtents", GLib.Variant("(u)", (0,)))[:2]
            if corner == last:
                break
            last = corner
            time.sleep(STILL)
        return corner
    except GLib.Error:
        return None


@cache
def bus():
    """The line to all programs. `Atspi` has one too, but keeps it to itself."""
    session, name = Gio.bus_get_sync(Gio.BusType.SESSION), "org.a11y.Bus"
    address = session.call_sync(name, "/org/a11y/bus", name, "GetAddress", None, None, 0, PATIENCE)
    kind = Gio.DBusConnectionFlags
    kind = kind.AUTHENTICATION_CLIENT | kind.MESSAGE_BUS_CONNECTION
    return Gio.DBusConnection.new_for_address_sync(address.unpack()[0], kind)


warnings.simplefilter("ignore")
Atspi.init()
Atspi.set_timeout(PATIENCE, PATIENCE)
for question in sys.stdin.buffer:
    question, answer = question.decode().rstrip("\n"), None
    for _ in range(3):
        try:
            answer = find(question) if question else look()
            break
        except (GLib.Error, AttributeError):
            pass  # Something went away in the middle of that.
    print(json.dumps(answer, ensure_ascii=False), flush=True)
"#;
