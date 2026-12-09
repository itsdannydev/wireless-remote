"""Volume, brightness, media and script actions on the PC."""

import json
import logging
import os
import re
import shutil
import subprocess
import threading
import tomllib
from dataclasses import dataclass, field, fields
from pathlib import Path

log = logging.getLogger("system")


@dataclass
class Script:
    id: str
    name: str
    command: str
    description: str = ""
    confirm: bool = False  # phone asks "are you sure?" before running
    detach: bool = False  # start and forget (for GUI apps); no output is returned
    timeout: float = 30.0
    group: str = ""  # section heading in the app (e.g. "Power"); empty = "Scripts"
    custom: bool = False  # created from the phone (editable there)

    def public(self) -> dict:
        data = {"id": self.id, "name": self.name, "description": self.description,
                "confirm": self.confirm, "group": self.group, "custom": self.custom}
        if self.custom:  # the phone wrote it, so it may see and edit it
            data.update(command=self.command, detach=self.detach)
        return data

    @classmethod
    def from_dict(cls, data: dict, **overrides) -> "Script":
        known = {f.name for f in fields(cls)}
        return cls(**{k: v for k, v in data.items() if k in known} | overrides)


@dataclass
class Config:
    path: Path
    name: str = field(default_factory=lambda: os.uname().nodename)
    pin: str = ""
    volume_step: int = 5
    brightness_step: int = 5
    channel: int = 22  # RFCOMM channel; the phone finds it via SDP
    backlight: str = ""  # /sys/class/backlight device; empty = auto
    allow_custom_scripts: bool = True
    scripts: list[Script] = field(default_factory=list)

    @classmethod
    def load(cls, path: Path) -> "Config":
        with open(path, "rb") as f:
            raw = tomllib.load(f)
        cfg = cls(path=path)
        cfg.name = raw.get("name") or cfg.name
        cfg.pin = str(raw.get("pin", ""))
        cfg.volume_step = int(raw.get("volume_step", 5))
        cfg.brightness_step = int(raw.get("brightness_step", 5))
        cfg.channel = int(raw.get("channel", 22))
        if not 1 <= cfg.channel <= 30:
            raise ValueError(f"channel must be 1-30, got {cfg.channel}")
        cfg.backlight = str(raw.get("backlight", ""))
        cfg.allow_custom_scripts = bool(raw.get("allow_custom_scripts", True))
        seen = set()
        for s in raw.get("scripts", []):
            script = Script.from_dict(s, custom=False)
            if script.id in seen:
                raise ValueError(f"duplicate script id {script.id!r} in {path}")
            seen.add(script.id)
            cfg.scripts.append(script)
        return cfg



class CustomScriptStore:
    """Scripts added from the phone, kept in a JSON file next to the user config."""

    def __init__(self, path: Path):
        self.path = path
        self._lock = threading.Lock()

    def load(self) -> list[Script]:
        try:
            with open(self.path) as f:
                return [Script.from_dict(d, custom=True) for d in json.load(f)]
        except FileNotFoundError:
            return []
        except (OSError, ValueError, TypeError) as exc:
            log.error("cannot read %s: %s", self.path, exc)
            return []

    def _write(self, scripts: list[Script]):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        data = [{"id": s.id, "name": s.name, "command": s.command, "description": s.description,
                 "confirm": s.confirm, "detach": s.detach, "timeout": s.timeout} for s in scripts]
        tmp.write_text(json.dumps(data, indent=2))
        tmp.replace(self.path)

    def upsert(self, script: Script):
        with self._lock:
            scripts = [s for s in self.load() if s.id != script.id]
            scripts.append(script)
            self._write(scripts)

    def delete(self, script_id: str) -> bool:
        with self._lock:
            scripts = self.load()
            kept = [s for s in scripts if s.id != script_id]
            self._write(kept)
            return len(kept) != len(scripts)


def _run(*cmd: str) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, timeout=5, check=False)


class Audio:
    """PipeWire (wpctl) first, then PulseAudio (pactl), then media keys."""

    def __init__(self, injector):
        self.injector = injector
        self.backend = "wpctl" if shutil.which("wpctl") else "pactl" if shutil.which("pactl") else "keys"
        self.playerctl = shutil.which("playerctl")
        log.info("volume backend: %s, media: %s", self.backend,
                 "playerctl" if self.playerctl else "media keys")

    def volume(self, action: str, step: int):
        if self.backend == "wpctl":
            sink = "@DEFAULT_AUDIO_SINK@"
            if action == "mute":
                _run("wpctl", "set-mute", sink, "toggle")
            else:
                sign = "+" if action == "up" else "-"
                _run("wpctl", "set-volume", "-l", "1.0", sink, f"{step}%{sign}")
        elif self.backend == "pactl":
            sink = "@DEFAULT_SINK@"
            if action == "mute":
                _run("pactl", "set-sink-mute", sink, "toggle")
            else:
                sign = "+" if action == "up" else "-"
                _run("pactl", "set-sink-volume", sink, f"{sign}{step}%")
        else:
            self.injector.key({"up": "volumeup", "down": "volumedown", "mute": "mute"}[action])

    def state(self) -> dict | None:
        """Returns {"level": 0-100, "muted": bool} or None if unknown."""
        try:
            if self.backend == "wpctl":
                out = _run("wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@").stdout
                m = re.search(r"Volume:\s*([\d.]+)", out)
                if m:
                    return {"level": round(float(m.group(1)) * 100), "muted": "MUTED" in out}
            elif self.backend == "pactl":
                vol = _run("pactl", "get-sink-volume", "@DEFAULT_SINK@").stdout
                mute = _run("pactl", "get-sink-mute", "@DEFAULT_SINK@").stdout
                m = re.search(r"(\d+)%", vol)
                if m:
                    return {"level": int(m.group(1)), "muted": "yes" in mute}
        except (OSError, subprocess.SubprocessError) as exc:
            log.debug("volume query failed: %s", exc)
        return None

    def media(self, action: str):
        commands = {"play_pause": "play-pause", "next": "next", "previous": "previous", "stop": "stop"}
        if action not in commands:
            raise ValueError(f"unknown media action {action!r}")
        if self.playerctl:
            _run(self.playerctl, commands[action])
        else:
            self.injector.key(action)


class Brightness:
    """Screen brightness: laptop backlight via systemd-logind (no root needed),
    else external monitors via ddcutil (DDC/CI), else unavailable."""

    SYSFS = Path("/sys/class/backlight")

    def __init__(self, preferred: str = ""):
        self.device = self._pick(preferred)
        self.ddcutil = None if self.device else shutil.which("ddcutil")
        log.info("brightness: %s", f"backlight {self.device}" if self.device
                 else "ddcutil" if self.ddcutil else "unavailable")

    def _pick(self, preferred: str) -> str | None:
        devices = sorted(p.name for p in self.SYSFS.iterdir()) if self.SYSFS.exists() else []
        if preferred:
            if preferred in devices:
                return preferred
            log.warning("backlight %r not found (have: %s)", preferred, devices)
        # Same preference order as most desktop tools.
        rank = {"firmware": 0, "platform": 1, "raw": 2}

        def kind(d):
            try:
                return rank.get((self.SYSFS / d / "type").read_text().strip(), 3)
            except OSError:
                return 3
        return min(devices, key=lambda d: (kind(d), d), default=None)

    @property
    def available(self) -> bool:
        return bool(self.device or self.ddcutil)

    def _read(self) -> tuple[int, int] | None:
        """(current, max) in device units."""
        if self.device:
            base = self.SYSFS / self.device
            return int((base / "brightness").read_text()), int((base / "max_brightness").read_text())
        if self.ddcutil:
            out = subprocess.run([self.ddcutil, "getvcp", "10", "--brief"], capture_output=True,
                                 text=True, timeout=10, check=False).stdout
            m = re.search(r"VCP 10 C (\d+) (\d+)", out)
            if m:
                return int(m.group(1)), int(m.group(2))
        return None

    def state(self) -> dict | None:
        try:
            cur_max = self._read()
        except (OSError, ValueError, subprocess.SubprocessError) as exc:
            log.debug("brightness read failed: %s", exc)
            return None
        if not cur_max or not cur_max[1]:
            return None
        return {"level": round(cur_max[0] * 100 / cur_max[1])}

    def set_percent(self, percent: int):
        # Never go fully dark (0 turns some panels off entirely).
        percent = max(1, min(100, int(percent)))
        cur_max = self._read()
        if not cur_max:
            raise RuntimeError("brightness control unavailable")
        value = max(1, round(percent * cur_max[1] / 100))
        if self.device:
            res = subprocess.run(["busctl", "call", "org.freedesktop.login1",
                                  "/org/freedesktop/login1/session/auto",
                                  "org.freedesktop.login1.Session", "SetBrightness",
                                  "ssu", "backlight", self.device, str(value)],
                                 capture_output=True, text=True, timeout=5, check=False)
            if res.returncode != 0:
                raise RuntimeError(f"logind refused brightness change: {res.stderr.strip()}")
        else:
            subprocess.run([self.ddcutil, "setvcp", "10", str(value)], capture_output=True,
                           timeout=15, check=False)

    def change(self, action: str, step: int, level: int | None = None):
        if action == "set":
            if level is None:
                raise ValueError("brightness set needs a level")
            self.set_percent(level)
            return
        state = self.state()
        if state is None:
            raise RuntimeError("brightness control unavailable")
        delta = step if action == "up" else -step
        self.set_percent(state["level"] + delta)


def run_script(script: Script) -> dict:
    """Runs a configured script; returns a script_result message."""
    log.info("running script %s: %s", script.id, script.command)
    home = os.path.expanduser("~")
    if script.detach:
        subprocess.Popen(script.command, shell=True, cwd=home, start_new_session=True,
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL)
        return {"type": "script_result", "id": script.id, "ok": True, "code": None, "output": ""}
    try:
        proc = subprocess.run(script.command, shell=True, cwd=home, capture_output=True,
                              text=True, timeout=script.timeout, check=False)
        output = (proc.stdout + proc.stderr)[-4000:]
        return {"type": "script_result", "id": script.id, "ok": proc.returncode == 0,
                "code": proc.returncode, "output": output}
    except subprocess.TimeoutExpired:
        return {"type": "script_result", "id": script.id, "ok": False, "code": None,
                "output": f"timed out after {script.timeout:g}s"}
