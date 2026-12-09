#!/usr/bin/env python3
"""Wireless Remote PC agent.

Registers a Bluetooth RFCOMM service with BlueZ and executes commands sent by
the phone app (pointer, keyboard, volume, media, whitelisted scripts).

Protocol: one JSON object per line in each direction; see ../../README.md.
"""

import argparse
import hmac
import json
import logging
import os
import secrets
import socket
import sys
import threading
from pathlib import Path

from input_backend import key_code
from system import Audio, Brightness, Config, CustomScriptStore, Script, run_script

log = logging.getLogger("agent")

# Must match remoteServiceUuid in app/lib/services/bt_channel.dart.
SERVICE_UUID = "7a3e1c52-6f0b-4b8e-9d21-5c4f0e8a9b13"
PROFILE_PATH = "/com/wirelessremote/agent"
PROTOCOL_VERSION = 1
MAX_LINE = 64 * 1024

HERE = Path(__file__).resolve().parent
USER_DIR = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "wireless-remote"
USER_CONFIG = USER_DIR / "config.toml"
CUSTOM_SCRIPTS = USER_DIR / "custom_scripts.json"


class Agent:
    def __init__(self, config_path: Path, injector):
        self.config_path = config_path
        self.config = Config.load(config_path)
        self.injector = injector
        self.audio = Audio(injector)
        self.brightness = Brightness(self.config.backlight)
        self.custom_scripts = CustomScriptStore(CUSTOM_SCRIPTS)
        self.sessions: dict[str, set["Session"]] = {}
        self._lock = threading.Lock()

    def reload_config(self):
        try:
            self.config = Config.load(self.config_path)
        except Exception as exc:  # keep the old config if the new one is broken
            log.error("config reload failed, keeping previous: %s", exc)

    def all_scripts(self) -> list[Script]:
        custom = self.custom_scripts.load() if self.config.allow_custom_scripts else []
        return self.config.scripts + custom

    def find_script(self, script_id: str) -> Script | None:
        return next((s for s in self.all_scripts() if s.id == script_id), None)

    def scripts_message(self) -> dict:
        return {"type": "scripts", "items": [s.public() for s in self.all_scripts()],
                "allow_custom": self.config.allow_custom_scripts}

    def save_custom_script(self, data: dict) -> Script:
        if not self.config.allow_custom_scripts:
            raise PermissionError("custom scripts are disabled in the PC config (allow_custom_scripts)")
        name = str(data.get("name", "")).strip()
        command = str(data.get("command", "")).strip()
        if not name or not command:
            raise ValueError("a script needs a name and a command")
        script_id = str(data.get("id") or "custom-" + secrets.token_hex(4))
        if any(s.id == script_id for s in self.config.scripts):
            raise PermissionError("scripts from config.toml can only be edited on the PC")
        script = Script(id=script_id, name=name, command=command,
                        description=str(data.get("description", "")).strip(),
                        confirm=bool(data.get("confirm", False)),
                        detach=bool(data.get("detach", False)), custom=True)
        self.custom_scripts.upsert(script)
        log.info("custom script saved: %s -> %s", script.name, script.command)
        return script

    def serve(self, sock: socket.socket, peer: str):
        session = Session(self, sock, peer)
        with self._lock:
            self.sessions.setdefault(peer, set()).add(session)
        try:
            session.run()
        finally:
            with self._lock:
                self.sessions.get(peer, set()).discard(session)

    def disconnect_peer(self, peer: str):
        with self._lock:
            sessions = list(self.sessions.get(peer, ()))
        for s in sessions:
            s.close()


class Session:
    """One connected phone."""

    def __init__(self, agent: Agent, sock: socket.socket, peer: str):
        self.agent = agent
        self.sock = sock
        self.peer = peer
        self.authed = False
        self._send_lock = threading.Lock()
        # Keys/buttons this phone is holding down; released if it disconnects.
        self.held_keys: set[int] = set()
        self.held_buttons: set[str] = set()

    def send(self, msg: dict):
        data = (json.dumps(msg, separators=(",", ":")) + "\n").encode()
        with self._send_lock:
            try:
                self.sock.sendall(data)
            except OSError as exc:
                log.debug("send to %s failed: %s", self.peer, exc)

    def close(self):
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.sock.close()

    def run(self):
        log.info("%s connected", self.peer)
        buf = b""
        try:
            while True:
                chunk = self.sock.recv(4096)
                if not chunk:
                    break
                buf += chunk
                while b"\n" in buf:
                    line, buf = buf.split(b"\n", 1)
                    if line.strip():
                        self.handle_line(line)
                if len(buf) > MAX_LINE:
                    log.warning("%s sent an over-long line, dropping connection", self.peer)
                    break
        except OSError as exc:
            log.debug("%s: %s", self.peer, exc)
        finally:
            self.release_all()
            self.close()
            log.info("%s disconnected", self.peer)

    def release_all(self):
        inp = self.agent.injector
        for code in list(self.held_keys):
            inp.set_key(code, False)
        for button in list(self.held_buttons):
            inp.button(button, "up")
        self.held_keys.clear()
        self.held_buttons.clear()

    def handle_line(self, line: bytes):
        try:
            msg = json.loads(line)
            if not isinstance(msg, dict):
                raise ValueError("message must be a JSON object")
            self.handle(msg)
        except Exception as exc:
            log.warning("%s: bad message %r: %s", self.peer, line[:200], exc)
            self.send({"type": "error", "message": str(exc)})

    def hello(self) -> dict:
        cfg = self.agent.config
        return {
            "type": "hello",
            "v": PROTOCOL_VERSION,
            "name": cfg.name,
            "scripts": [s.public() for s in self.agent.all_scripts()],
            "allow_custom": cfg.allow_custom_scripts,
            "volume": self.agent.audio.state(),
            "brightness": self.agent.brightness.state(),
        }

    def handle(self, msg: dict):
        kind = msg.get("type")
        agent = self.agent
        inp = agent.injector

        if kind == "hello":
            pin = agent.config.pin
            if pin and not hmac.compare_digest(str(msg.get("pin", "")), pin):
                log.warning("%s sent a wrong PIN", self.peer)
                self.send({"type": "error", "message": "Wrong PIN (set it in the app settings)"})
                self.close()
                return
            self.authed = True
            self.send(self.hello())
            return
        if not self.authed:
            raise PermissionError("send hello first")

        match kind:
            case "move":
                inp.move(int(msg.get("dx", 0)), int(msg.get("dy", 0)))
            case "scroll":
                inp.scroll(int(msg.get("dx", 0)), int(msg.get("dy", 0)))
            case "button":
                button, action = msg.get("button", "left"), msg.get("action", "click")
                inp.button(button, action)
                if action == "down":
                    self.held_buttons.add(button)
                elif action == "up":
                    self.held_buttons.discard(button)
            case "key":
                action = msg.get("action", "tap")
                if action == "tap":
                    inp.key(str(msg["key"]), [str(m) for m in msg.get("mods", [])])
                elif action in ("down", "up"):
                    code = key_code(str(msg["key"]))
                    if code is None:
                        raise ValueError(f"unknown key {msg['key']!r}")
                    inp.set_key(code, action == "down")
                    (self.held_keys.add if action == "down" else self.held_keys.discard)(code)
                else:
                    raise ValueError(f"unknown key action {action!r}")
            case "text":
                inp.type_text(str(msg["text"]))
            case "volume":
                action = msg.get("action")
                if action not in ("up", "down", "mute"):
                    raise ValueError(f"unknown volume action {action!r}")
                agent.audio.volume(action, agent.config.volume_step)
                state = agent.audio.state()
                if state:
                    self.send({"type": "volume", **state})
            case "brightness":
                action = msg.get("action")
                if action not in ("up", "down", "set"):
                    raise ValueError(f"unknown brightness action {action!r}")
                level = msg.get("level")
                agent.brightness.change(action, agent.config.brightness_step,
                                        None if level is None else int(level))
                state = agent.brightness.state()
                if state:
                    self.send({"type": "brightness", **state})
            case "media":
                agent.audio.media(str(msg.get("action")))
            case "list_scripts":
                agent.reload_config()
                self.send(agent.scripts_message())
            case "save_script":
                script = agent.save_custom_script(dict(msg.get("script") or {}))
                self.send(agent.scripts_message())
                self.send({"type": "script_saved", "id": script.id})
            case "delete_script":
                script = agent.find_script(str(msg.get("id")))
                if script is None or not script.custom:
                    raise PermissionError("only scripts added from the phone can be deleted here")
                agent.custom_scripts.delete(script.id)
                self.send(agent.scripts_message())
            case "run_script":
                script = agent.find_script(str(msg.get("id")))
                if script is None:
                    self.send({"type": "script_result", "id": msg.get("id"), "ok": False,
                               "code": None, "output": "No such script on the PC"})
                    return
                threading.Thread(target=lambda: self.send(run_script(script)), daemon=True).start()
            case "ping":
                self.send({"type": "pong"})
            case _:
                raise ValueError(f"unknown message type {kind!r}")


# ---------------------------------------------------------------------- BlueZ


def serve_bluetooth(agent: Agent, channel: int):
    import dbus
    import dbus.mainloop.glib
    import dbus.service
    from gi.repository import GLib

    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()

    def device_label(path) -> str:
        try:
            props = dbus.Interface(bus.get_object("org.bluez", path), "org.freedesktop.DBus.Properties")
            return f"{props.Get('org.bluez.Device1', 'Alias')} ({props.Get('org.bluez.Device1', 'Address')})"
        except dbus.DBusException:
            return str(path)

    class Profile(dbus.service.Object):
        @dbus.service.method("org.bluez.Profile1", in_signature="", out_signature="")
        def Release(self):
            log.info("BlueZ released the profile")
            loop.quit()

        @dbus.service.method("org.bluez.Profile1", in_signature="", out_signature="")
        def Cancel(self):
            pass

        @dbus.service.method("org.bluez.Profile1", in_signature="oha{sv}", out_signature="")
        def NewConnection(self, device, fd, properties):
            sock = socket.socket(socket.AF_BLUETOOTH, socket.SOCK_STREAM,
                                 socket.BTPROTO_RFCOMM, fileno=fd.take())
            sock.setblocking(True)
            peer = device_label(device)
            threading.Thread(target=agent.serve, args=(sock, peer), daemon=True,
                             name=f"session-{peer}").start()

        @dbus.service.method("org.bluez.Profile1", in_signature="o", out_signature="")
        def RequestDisconnection(self, device):
            agent.disconnect_peer(device_label(device))

    Profile(bus, PROFILE_PATH)
    options = {
        "Name": dbus.String("Wireless Remote"),
        "Role": dbus.String("server"),
        "RequireAuthentication": dbus.Boolean(True),  # only paired devices
        "RequireAuthorization": dbus.Boolean(False),
        "AutoConnect": dbus.Boolean(False),
        # BlueZ only opens a listening socket for custom UUIDs when a channel is given.
        "Channel": dbus.UInt16(channel),
    }
    manager = dbus.Interface(bus.get_object("org.bluez", "/org/bluez"), "org.bluez.ProfileManager1")
    manager.RegisterProfile(PROFILE_PATH, SERVICE_UUID, options)
    log.info("Bluetooth service registered (UUID %s, channel %d). Waiting for the phone...",
             SERVICE_UUID, channel)

    loop = GLib.MainLoop()
    try:
        loop.run()
    except KeyboardInterrupt:
        pass
    finally:
        try:
            manager.UnregisterProfile(PROFILE_PATH)
        except dbus.DBusException:
            pass


def serve_tcp(agent: Agent, port: int):
    """Debug transport: same protocol over TCP on localhost only (e.g. `nc 127.0.0.1 PORT`)."""
    server = socket.create_server(("127.0.0.1", port))
    log.warning("DEBUG: listening on tcp://127.0.0.1:%d (localhost only)", port)
    with server:
        while True:
            sock, addr = server.accept()
            threading.Thread(target=agent.serve, args=(sock, f"tcp:{addr[1]}"), daemon=True).start()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("-c", "--config", type=Path,
                        help=f"config file (default: {USER_CONFIG} if it exists, else {HERE / 'config.toml'})")
    parser.add_argument("--channel", type=int, default=None,
                        help="RFCOMM channel 1-30, overrides `channel` in the config (default 22)")
    parser.add_argument("--tcp", type=int, metavar="PORT",
                        help="debug: serve the protocol on 127.0.0.1:PORT instead of Bluetooth")
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args()

    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO,
                        format="%(asctime)s %(levelname)-7s %(name)s: %(message)s", datefmt="%H:%M:%S")

    config_path = args.config or (USER_CONFIG if USER_CONFIG.exists() else HERE / "config.toml")
    log.info("config: %s", config_path)

    try:
        from evdev.uinput import UInputError
        from input_backend import InputInjector
        injector = InputInjector()
    except (PermissionError, OSError, UInputError) as exc:
        sys.exit(f"Cannot open /dev/uinput ({exc}).\n"
                 f"Fix once with:  {HERE / 'install.sh'}\n"
                 "then log out and back in (or reboot).")

    agent = Agent(config_path, injector)
    try:
        if args.tcp:
            serve_tcp(agent, args.tcp)
        else:
            serve_bluetooth(agent, args.channel or agent.config.channel)
    except KeyboardInterrupt:
        pass
    finally:
        injector.close()


if __name__ == "__main__":
    main()
