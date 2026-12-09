"""Mouse and keyboard injection through Linux uinput (works on Wayland and X11)."""

import logging
import shutil
import subprocess
import threading

from evdev import UInput, ecodes as e

log = logging.getLogger("input")

KEY_ALIASES = {
    "ctrl": "leftctrl", "control": "leftctrl",
    "alt": "leftalt", "altgr": "rightalt",
    "shift": "leftshift",
    "super": "leftmeta", "meta": "leftmeta", "win": "leftmeta", "cmd": "leftmeta",
    "esc": "esc", "escape": "esc",
    "return": "enter",
    "del": "delete",
    "pgup": "pageup", "pgdn": "pagedown",
    "ins": "insert",
    "printscreen": "sysrq", "prtsc": "sysrq",
    "menu": "compose",
    "play_pause": "playpause", "next": "nextsong", "previous": "previoussong", "stop": "stopcd",
}

# US layout: characters typed without / with Shift.
PLAIN_CHARS = {
    " ": "space", "\n": "enter", "\t": "tab", "-": "minus", "=": "equal",
    "[": "leftbrace", "]": "rightbrace", "\\": "backslash", ";": "semicolon",
    "'": "apostrophe", ",": "comma", ".": "dot", "/": "slash", "`": "grave",
}
SHIFT_CHARS = {
    "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7",
    "*": "8", "(": "9", ")": "0", "_": "minus", "+": "equal", "{": "leftbrace",
    "}": "rightbrace", "|": "backslash", ":": "semicolon", '"': "apostrophe",
    "<": "comma", ">": "dot", "?": "slash", "~": "grave",
}

BUTTONS = {"left": e.BTN_LEFT, "right": e.BTN_RIGHT, "middle": e.BTN_MIDDLE}
WHEEL_NOTCH = 120  # hi-res wheel units per classic wheel "click"


def key_code(name: str) -> int | None:
    name = name.strip().lower()
    name = KEY_ALIASES.get(name, name)
    return getattr(e, "KEY_" + name.upper(), None)


class InputInjector:
    """Two virtual devices (mouse + keyboard), so libinput classifies them cleanly."""

    def __init__(self):
        self._lock = threading.Lock()
        self.mouse = UInput(
            {
                e.EV_KEY: list(BUTTONS.values()),
                e.EV_REL: [e.REL_X, e.REL_Y, e.REL_WHEEL, e.REL_HWHEEL,
                           e.REL_WHEEL_HI_RES, e.REL_HWHEEL_HI_RES],
            },
            name="Wireless Remote Mouse",
        )
        # Every regular keyboard/media key code (BTN_* codes start at 0x100).
        self.keyboard = UInput({e.EV_KEY: list(range(1, 0x100))}, name="Wireless Remote Keyboard")
        self._wheel_rest = [0, 0]  # leftover hi-res units for (vertical, horizontal)
        self._wtype = shutil.which("wtype")

    def close(self):
        self.mouse.close()
        self.keyboard.close()

    # ------------------------------------------------------------------ mouse

    def move(self, dx: int, dy: int):
        with self._lock:
            if dx:
                self.mouse.write(e.EV_REL, e.REL_X, dx)
            if dy:
                self.mouse.write(e.EV_REL, e.REL_Y, dy)
            self.mouse.syn()

    def scroll(self, dx: int, dy: int):
        """dx/dy in hi-res units (120 = one notch); positive dy = up, dx = right."""
        with self._lock:
            for axis, value, hi_res, lo_res in (
                (0, dy, e.REL_WHEEL_HI_RES, e.REL_WHEEL),
                (1, dx, e.REL_HWHEEL_HI_RES, e.REL_HWHEEL),
            ):
                if not value:
                    continue
                self.mouse.write(e.EV_REL, hi_res, value)
                # Legacy apps only see whole notches.
                self._wheel_rest[axis] += value
                notches = int(self._wheel_rest[axis] / WHEEL_NOTCH)
                if notches:
                    self.mouse.write(e.EV_REL, lo_res, notches)
                    self._wheel_rest[axis] -= notches * WHEEL_NOTCH
            self.mouse.syn()

    def button(self, button: str, action: str = "click"):
        code = BUTTONS.get(button)
        if code is None:
            raise ValueError(f"unknown mouse button {button!r}")
        with self._lock:
            if action in ("click", "down"):
                self.mouse.write(e.EV_KEY, code, 1)
                self.mouse.syn()
            if action in ("click", "up"):
                self.mouse.write(e.EV_KEY, code, 0)
                self.mouse.syn()

    # --------------------------------------------------------------- keyboard

    def tap_key(self, code: int, mod_codes: list[int] = ()):
        with self._lock:
            for m in mod_codes:
                self.keyboard.write(e.EV_KEY, m, 1)
            self.keyboard.write(e.EV_KEY, code, 1)
            self.keyboard.syn()
            self.keyboard.write(e.EV_KEY, code, 0)
            for m in reversed(mod_codes):
                self.keyboard.write(e.EV_KEY, m, 0)
            self.keyboard.syn()

    def set_key(self, code: int, pressed: bool):
        """Press or release a single key (for holding keys/modifiers)."""
        with self._lock:
            self.keyboard.write(e.EV_KEY, code, 1 if pressed else 0)
            self.keyboard.syn()

    def key(self, name: str, mods: list[str] = ()):
        code = key_code(name)
        if code is None:
            raise ValueError(f"unknown key {name!r}")
        mod_codes = []
        for m in mods:
            mc = key_code(m)
            if mc is None:
                raise ValueError(f"unknown modifier {m!r}")
            mod_codes.append(mc)
        self.tap_key(code, mod_codes)

    def type_text(self, text: str):
        for ch in text:
            if ch.isascii() and ch.isalpha():
                self.tap_key(key_code(ch), [e.KEY_LEFTSHIFT] if ch.isupper() else [])
            elif ch.isdigit() and ch.isascii():
                self.tap_key(key_code(ch))
            elif ch in PLAIN_CHARS:
                self.tap_key(key_code(PLAIN_CHARS[ch]))
            elif ch in SHIFT_CHARS:
                self.tap_key(key_code(SHIFT_CHARS[ch]), [e.KEY_LEFTSHIFT])
            elif self._wtype:
                # Non-ASCII (emoji, accents...): let the compositor type it.
                subprocess.run([self._wtype, ch], check=False)
            else:
                log.warning("cannot type %r (install 'wtype' for Unicode on Wayland)", ch)
