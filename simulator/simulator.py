#!/usr/bin/env python3
"""HandsFree Chef kitchen simulator.

Five virtual smart-kitchen devices, each its own MQTT client (like real hardware), plus a
small web dashboard at http://localhost:8080 that shows them and lets you act on them
"physically" (flip a switch, unplug a device).

MQTT topics (see recipe-gesture/SmartHome/SmartDevice.swift):
  hfc/kitchen/<id>/config        retained  what the device is
  hfc/kitchen/<id>/state         retained  {"on": bool, "level": 0-100, "rid": "<request id>"}
  hfc/kitchen/<id>/availability  retained  "online" / "offline" (Last Will)
  hfc/kitchen/<id>/set           commands from the app, QoS 1

Run through ./run.sh, which starts the broker first.
"""
from __future__ import annotations

import argparse
import json
import queue
import socket
import ssl
import threading
import time
from collections import deque
from dataclasses import dataclass, field
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

import paho.mqtt.client as mqtt

SIM_DIR = Path(__file__).resolve().parent
RUNTIME = SIM_DIR / "runtime"
ROOT = "hfc/kitchen"
MAX_PAYLOAD = 4096


@dataclass
class DeviceSpec:
    id: str
    name: str
    kind: str
    level: bool
    confirm: bool
    order: int
    initial_level: int = 0


DEVICES = [
    DeviceSpec("light", "Kitchen light", "light", level=True, confirm=False, order=1, initial_level=80),
    DeviceSpec("fan", "Extractor fan", "fan", level=True, confirm=False, order=2, initial_level=50),
    DeviceSpec("oven", "Oven", "plug", level=False, confirm=True, order=3),
    DeviceSpec("kettle", "Kettle", "kettle", level=False, confirm=False, order=4),
    DeviceSpec("blinds", "Window blinds", "blinds", level=True, confirm=False, order=5, initial_level=0),
]


class MessageLog:
    """The last messages, for the dashboard."""

    def __init__(self, size: int = 60) -> None:
        self._entries: deque[dict] = deque(maxlen=size)
        self._lock = threading.Lock()

    def add(self, direction: str, topic: str, payload: str) -> None:
        with self._lock:
            now = time.time()
            self._entries.appendleft({
                "time": time.strftime("%H:%M:%S", time.localtime(now)) + f".{int(now * 1000) % 1000:03d}",
                "direction": direction,
                "topic": topic,
                "payload": payload,
            })

    def snapshot(self) -> list[dict]:
        with self._lock:
            return list(self._entries)


@dataclass
class Settings:
    host: str
    port: int
    username: str
    password: str
    ca_file: Path
    delay_ms: int
    kettle_seconds: int


@dataclass
class Device:
    spec: DeviceSpec
    settings: Settings
    log: MessageLog
    on: bool = False
    level: int = 0
    plugged_in: bool = True
    connected: bool = False
    boil_ends_at: float | None = None
    flash_until: float | None = None
    client: mqtt.Client | None = field(default=None, repr=False)
    lock: threading.RLock = field(default_factory=threading.RLock, repr=False)

    def __post_init__(self) -> None:
        self.level = self.spec.initial_level
        # Commands are applied one at a time, in arrival order, by a worker thread, as a
        # real device's firmware would. (Separate timers could reorder them.)
        self._commands: queue.Queue = queue.Queue()
        threading.Thread(target=self._run_commands, name=f"{self.spec.id}-commands", daemon=True).start()

    # --- Topics ------------------------------------------------------------------------------

    def topic(self, channel: str) -> str:
        return f"{ROOT}/{self.spec.id}/{channel}"

    # --- MQTT connection ------------------------------------------------------------------------

    def connect(self) -> None:
        client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=f"hfc-device-{self.spec.id}", clean_session=True)
        client.username_pw_set(self.settings.username, self.settings.password)
        client.tls_set(ca_certs=str(self.settings.ca_file), tls_version=ssl.PROTOCOL_TLS_CLIENT)
        # Every device registers a Last Will: if it vanishes, the broker announces it offline.
        client.will_set(self.topic("availability"), "offline", qos=1, retain=True)
        client.on_connect = self._on_connect
        client.on_disconnect = self._on_disconnect
        client.on_message = self._on_message
        client.reconnect_delay_set(min_delay=1, max_delay=10)
        self.client = client
        client.connect_async(self.settings.host, self.settings.port, keepalive=30)
        client.loop_start()

    def _on_connect(self, client, userdata, flags, reason_code, properties) -> None:
        if reason_code.is_failure:
            print(f"  {self.spec.name}: broker refused the connection ({reason_code})")
            return
        with self.lock:
            self.connected = True
        config = {
            "id": self.spec.id, "name": self.spec.name, "kind": self.spec.kind,
            "level": self.spec.level, "confirm": self.spec.confirm, "order": self.spec.order,
        }
        self._publish("config", json.dumps(config), retain=True)
        self._publish("availability", "online", retain=True)
        self.publish_state()
        client.subscribe(self.topic("set"), qos=1)

    def _on_disconnect(self, client, userdata, flags, reason_code, properties) -> None:
        with self.lock:
            self.connected = False

    def _publish(self, channel: str, payload: str, retain: bool = False) -> None:
        if self.client is None:
            return
        self.client.publish(self.topic(channel), payload, qos=1, retain=retain)
        self.log.add("device →", self.topic(channel), payload)

    def publish_state(self, rid: str | None = None) -> None:
        with self.lock:
            state = {"on": self.on, "level": self.level if self.spec.level else None}
        if rid:
            state["rid"] = rid
        self._publish("state", json.dumps({k: v for k, v in state.items() if v is not None}), retain=True)

    # --- Commands from the app ------------------------------------------------------------------

    def _on_message(self, client, userdata, message) -> None:
        payload = message.payload[:MAX_PAYLOAD + 1]
        text = payload.decode("utf-8", errors="replace")
        self.log.add("app →", message.topic, text)
        if len(payload) > MAX_PAYLOAD:
            return
        try:
            command = json.loads(text)
        except json.JSONDecodeError:
            return
        if not isinstance(command, dict):
            return
        rid = command.get("rid")[:16] if isinstance(command.get("rid"), str) else None
        on = command.get("on")
        level = command.get("level")
        alert = command.get("alert")
        if on is not None and not isinstance(on, bool):
            return
        if level is not None and (not isinstance(level, int) or isinstance(level, bool)):
            return
        if alert is not None and alert != "flash":
            return
        self._commands.put((on, level, alert, rid))

    def _run_commands(self) -> None:
        while True:
            on, level, alert, rid = self._commands.get()
            # A real device takes a moment to switch.
            if self.settings.delay_ms > 0:
                time.sleep(self.settings.delay_ms / 1000)
            with self.lock:
                powered = self.plugged_in
            if not powered:
                continue  # unplugged while the command was waiting: nothing happens
            if alert == "flash":
                # Blink for 4 s (shown on the dashboard) and keep the state.
                with self.lock:
                    self.flash_until = time.time() + 4
            else:
                self.apply(on=on, level=level)
            self.publish_state(rid=rid)

    def apply(self, on: bool | None = None, level: int | None = None) -> None:
        with self.lock:
            if level is not None and self.spec.level:
                self.level = max(0, min(100, level))
                self.on = self.level > 0 if on is None else on
            elif on is not None:
                self.on = on
                if self.spec.level and on and self.level == 0:
                    self.level = 100
                if self.spec.kind == "blinds":
                    self.level = 100 if on else 0
            if self.spec.kind == "kettle":
                self.boil_ends_at = time.time() + self.settings.kettle_seconds if self.on else None

    # --- "Physical" actions from the dashboard --------------------------------------------------

    def toggle(self) -> bool:
        """Flip the device's own switch. Returns False when it has no power (unplugged)."""
        with self.lock:
            if not self.plugged_in:
                return False
            self.apply(on=not self.on)
        self.publish_state()
        return True

    def unplug(self) -> None:
        """Pull the plug: the device loses power (switches off) and drops its TCP connection
        without saying goodbye, so the broker publishes its Last Will ("offline")."""
        with self.lock:
            if not self.plugged_in or self.client is None:
                return
            self.plugged_in = False
            self.connected = False
            self.on = False
            self.boil_ends_at = None
            self.flash_until = None
            client = self.client
            self.client = None
        client.loop_stop()
        sock = client.socket()
        if sock is not None:
            sock.shutdown(socket.SHUT_RDWR)
            sock.close()

    def plug_in(self) -> None:
        with self.lock:
            if self.plugged_in:
                return
            self.plugged_in = True
        self.connect()

    def tick(self) -> None:
        """The kettle switches itself off when the water has boiled."""
        if self.boil_ends_at is not None and time.time() >= self.boil_ends_at and self.connected:
            with self.lock:
                self.on = False
                self.boil_ends_at = None
            self.publish_state()

    def snapshot(self) -> dict:
        with self.lock:
            return {
                "id": self.spec.id, "name": self.spec.name, "kind": self.spec.kind,
                "on": self.on, "level": self.level if self.spec.level else None,
                "pluggedIn": self.plugged_in, "connected": self.connected,
                "boilSecondsLeft": max(0, round(self.boil_ends_at - time.time())) if self.boil_ends_at else None,
                "flashing": self.flash_until is not None and time.time() < self.flash_until,
            }


# --- Dashboard ------------------------------------------------------------------------------------

def make_handler(devices: dict[str, Device], log: MessageLog, info: dict):
    page = (SIM_DIR / "dashboard.html").read_bytes()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args) -> None:  # keep the terminal quiet
            pass

        def _send(self, status: HTTPStatus, body: bytes, content_type: str) -> None:
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:
            path = urlsplit(self.path).path  # ignore ?query and #fragment
            if path in ("/", "/index.html"):
                self._send(HTTPStatus.OK, page, "text/html; charset=utf-8")
            elif path == "/api/state":
                body = json.dumps({
                    "info": info,
                    "devices": [device.snapshot() for device in devices.values()],
                    "log": log.snapshot(),
                }).encode()
                self._send(HTTPStatus.OK, body, "application/json")
            else:
                self._send(HTTPStatus.NOT_FOUND, b"not found", "text/plain")

        def do_POST(self) -> None:
            parts = urlsplit(self.path).path.strip("/").split("/")
            if len(parts) == 4 and parts[:2] == ["api", "device"] and parts[2] in devices:
                device = devices[parts[2]]
                action = {"toggle": device.toggle, "unplug": device.unplug, "plug": device.plug_in}.get(parts[3])
                if action:
                    if action() is False:
                        self._send(HTTPStatus.CONFLICT, b"the device has no power", "text/plain")
                    else:
                        self._send(HTTPStatus.NO_CONTENT, b"", "text/plain")
                    return
            self._send(HTTPStatus.NOT_FOUND, b"not found", "text/plain")

    return Handler


def local_addresses() -> list[str]:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            probe.connect(("10.255.255.255", 1))  # no packet is sent; this picks the Wi-Fi interface
            return [probe.getsockname()[0]]
    except OSError:
        return []


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--broker-host", default="localhost")
    parser.add_argument("--broker-port", type=int, default=8883)
    parser.add_argument("--dashboard-port", type=int, default=8080)
    parser.add_argument("--dashboard-host", default="127.0.0.1", help="use 0.0.0.0 to open the dashboard from another device")
    parser.add_argument("--delay-ms", type=int, default=25, help="how long a device takes to switch")
    parser.add_argument("--kettle-seconds", type=int, default=30, help="how long the kettle takes to boil")
    args = parser.parse_args()

    credentials_file = RUNTIME / "credentials.json"
    if not credentials_file.exists():
        raise SystemExit("Run ./simulator/setup.sh first.")
    credentials = json.loads(credentials_file.read_text())

    settings = Settings(
        host=args.broker_host, port=args.broker_port,
        username=credentials["device_username"], password=credentials["device_password"],
        ca_file=RUNTIME / "certs" / "ca.crt", delay_ms=max(0, args.delay_ms),
        kettle_seconds=max(1, args.kettle_seconds),
    )
    log = MessageLog()
    devices = {spec.id: Device(spec, settings, log) for spec in DEVICES}
    for device in devices.values():
        device.connect()

    addresses = local_addresses()
    info = {"broker": f"mqtts://{args.broker_host}:{args.broker_port}", "macAddresses": addresses, "appUser": credentials["app_username"]}
    server = ThreadingHTTPServer((args.dashboard_host, args.dashboard_port), make_handler(devices, log, info))
    threading.Thread(target=server.serve_forever, daemon=True).start()

    print("HandsFree Chef kitchen simulator")
    print(f"  Broker     mqtts (TLS) on port {args.broker_port}, advertised with Bonjour as _mqtt._tcp")
    if addresses:
        print(f"  This Mac   {', '.join(addresses)}  (for manual setup in the app)")
    print(f"  Dashboard  http://localhost:{args.dashboard_port}")
    print(f"  App login  {credentials['app_username']} / {credentials['app_password']}")
    print("  Ctrl-C to stop.")

    try:
        while True:
            for device in devices.values():
                device.tick()
            time.sleep(0.5)
    except KeyboardInterrupt:
        pass
    finally:
        server.shutdown()
        for device in devices.values():
            if device.client is not None:
                # A clean shutdown: say we are going offline, then disconnect.
                device.client.publish(device.topic("availability"), "offline", qos=1, retain=True).wait_for_publish(1)
                device.client.disconnect()
                device.client.loop_stop()


if __name__ == "__main__":
    main()
