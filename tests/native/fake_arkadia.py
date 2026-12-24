#!/usr/bin/env python3
"""Local loopback Telnet/GMCP fake server for offline native Mudlet tests.

Binds exclusively to 127.0.0.1 on an ephemeral port. Implements only the game
boundary needed by ArkSylab native tests: GMCP negotiation, Char.Info and
Char.Options replies, screen_width tracking, speech delivery between two test
clients, and out-of-band test control commands with the 'asy-ctl' prefix.
"""
from __future__ import annotations

import argparse
import base64
import json
import socket
import socketserver
import threading
import time
from pathlib import Path

IAC, WILL, WONT, DO, DONT, SB, SE, GMCP = 255, 251, 252, 253, 254, 250, 240, 201


def parse_telnet_stream(buf: bytes) -> tuple[bytes, list[bytes], bytes]:
    """Extract plain text bytes and complete GMCP subnegotiation payloads once.

    Returns (plain_text_bytes, gmcp_payloads, remaining_incomplete_tail).
    An incomplete IAC sequence or subnegotiation block is left in the tail and
    never processed twice.
    """
    out = bytearray()
    gmcp: list[bytes] = []
    i = 0
    n = len(buf)
    while i < n:
        b = buf[i]
        if b != IAC:
            out.append(b)
            i += 1
            continue
        if i + 1 >= n:
            break
        cmd = buf[i + 1]
        if cmd == IAC:
            out.append(IAC)
            i += 2
        elif cmd == SB:
            end = buf.find(bytes((IAC, SE)), i + 2)
            if end < 0:
                break
            sub = buf[i + 3:end]
            if buf[i + 2] == GMCP:
                gmcp.append(sub.strip(b"\x00 \t\r\n"))
            i = end + 2
        elif cmd in (WILL, WONT, DO, DONT):
            if i + 2 >= n:
                break
            i += 3
        else:
            i += 2
    return bytes(out), gmcp, buf[i:]


class State:
    def __init__(self, log_path: Path):
        self.log_path = log_path
        self.lock = threading.RLock()
        self.clients: dict[socket.socket, dict] = {}
        self.by_role: dict[str, socket.socket] = {}

    def log(self, event: str, **data: object) -> None:
        row = {"ts": round(time.time(), 4), "event": event, **data}
        line = json.dumps(row, ensure_ascii=True, separators=(",", ":"))
        with self.lock:
            with self.log_path.open("a", encoding="ascii") as fh:
                fh.write(line + "\n")

    @staticmethod
    def send_raw(sock: socket.socket, payload: bytes) -> None:
        sock.sendall(payload)

    def send_line(self, sock: socket.socket, text: str) -> None:
        data = text.encode("utf-8").replace(b"\r\n", b"\n").replace(b"\r", b"\n").replace(b"\n", b"\r\n")
        self.send_raw(sock, data + b"\r\n")

    def send_gmcp(self, sock: socket.socket, package: str, obj: object) -> None:
        body = json.dumps(obj, ensure_ascii=True, separators=(",", ":")).encode("ascii")
        payload = package.encode("ascii") + b" " + body
        frame = bytes((IAC, SB, GMCP)) + payload + bytes((IAC, SE))
        self.send_raw(sock, frame)
        self.log("gmcp_tx", role=self.role_of(sock), pkg=package, body=body.decode("ascii"))

    def role_of(self, sock: socket.socket) -> str:
        info = self.clients.get(sock)
        return info["role"] if info else "?"

    def send_char_info(self, sock: socket.socket) -> None:
        info = self.clients[sock]
        self.send_gmcp(sock, "char.info", {
            "name": info["name"], "race": info["race"], "id": info["char_id"], "level": 12,
        })

    def send_char_options(self, sock: socket.socket, extra: dict | None = None) -> None:
        info = self.clients[sock]
        payload = {"screen_width": info["screen_width"]}
        if extra:
            payload.update(extra)
        self.send_gmcp(sock, "char.options", payload)

    def bind_login(self, sock: socket.socket, role: str, char_id: int, name: str, race: str) -> None:
        with self.lock:
            old = self.clients.get(sock, {})
            info = {
                "role": role, "char_id": char_id, "name": name, "race": race,
                "screen_width": old.get("screen_width", 120),
            }
            self.clients[sock] = info
            old_sock = self.by_role.get(role)
            if old_sock is not None and old_sock is not sock:
                self.by_role.pop(role, None)
            self.by_role[role] = sock
        self.log("login", role=role, char_id=char_id, name=name, race=race)
        self.send_char_info(sock)
        self.send_char_options(sock)
        self.send_line(sock, "ASY_WITAJ " + role)

    def socket_for_role(self, role: str) -> socket.socket | None:
        with self.lock:
            return self.by_role.get(role)

    def deliver_gmcp_to(self, target_role: str, pkg: str, body_json: str) -> None:
        json.loads(body_json)  # validate JSON before framing
        targets = []
        if target_role == "*":
            with self.lock:
                targets = list(self.by_role.values())
        else:
            sock = self.socket_for_role(target_role)
            if sock is not None:
                targets = [sock]
        for sock in targets:
            self.send_gmcp(sock, pkg, json.loads(body_json))

    def deliver_text_to(self, target_role: str, text: str) -> None:
        sock = self.socket_for_role(target_role)
        if sock is not None:
            self.send_line(sock, text)
            self.log("injected", target=target_role, text=text[:200])

    def handle_gmcp(self, sock: socket.socket, payload: bytes) -> None:
        info = self.clients.get(sock)
        text = payload.decode("utf-8", "replace")
        pkg, _, body = text.partition(" ")
        self.log("gmcp_rx", role=info["role"] if info else "?", pkg=pkg, body=body[:300])
        low = pkg.lower()
        if low == "char.options":
            self.send_char_options(sock)
            self.send_gmcp(sock, "char.options.info", {"screen_width": [0, 80, 120]})
        elif low == "char.info":
            self.send_char_info(sock)

    def handle_line(self, sock: socket.socket, line: str) -> None:
        info = self.clients.get(sock)
        if line.startswith("asy-ctl "):
            parts = line.split(" ")
            cmd = parts[1] if len(parts) > 1 else ""
            if cmd == "login" and len(parts) >= 6:
                role = parts[2]
                char_id = int(parts[3])
                name = parts[4]
                race = parts[5]
                self.bind_login(sock, role, char_id, name, race)
            elif cmd == "b64" and len(parts) >= 4:
                text = base64.b64decode(parts[3].encode("ascii")).decode("utf-8")
                self.deliver_text_to(parts[2], text)
            elif cmd == "gmcp" and len(parts) >= 5:
                body_json = base64.b64decode(parts[4].encode("ascii")).decode("utf-8")
                self.deliver_gmcp_to(parts[2], parts[3], body_json)
            else:
                self.log("control_unknown", line=line[:200])
            return

        role = info["role"] if info else "?"
        self.log("command", role=role, line=line)

        if line.startswith("opcje szerokosc "):
            tail = line[len("opcje szerokosc "):].strip()
            try:
                width = int(tail)
            except ValueError:
                self.log("bad_width_command", role=role, line=line)
                return
            with self.lock:
                info["screen_width"] = width
            self.log("width_set", role=role, width=width)
            self.send_char_options(sock)
            return

        if line == "powiedz" or line.startswith("powiedz "):
            payload = line[len("powiedz"):].lstrip()
            sender_name = info["name"] if info else "Nieznajomy"
            self.send_line(sock, f"Mowisz: {payload}")
            with self.lock:
                others = [(r, s) for r, s in self.by_role.items() if r != role and self.clients.get(s, {}).get("role") == r]
            for other_role, target_sock in others:
                self.send_line(target_sock, f"{sender_name} mowi: {payload}")
                self.log("delivered", sender=role, recipient=other_role, carrier="powiedz")
            return

        if line == "szepnij" or line.startswith("szepnij "):
            rest = line[len("szepnij"):].lstrip()
            target_tok, _, payload = rest.partition(" ")
            sender_name = info["name"] if info else "Nieznajomy"
            self.send_line(sock, f"Szepczesz do {target_tok}: {payload}")
            with self.lock:
                others = [(r, s) for r, s in self.by_role.items() if r != role and self.clients.get(s, {}).get("role") == r]
            for other_role, target_sock in others:
                self.send_line(target_sock, f"{sender_name} szepcze: {payload}")
                self.log("delivered", sender=role, recipient=other_role, carrier="szepnij", target=target_tok)
            return

        self.log("other_command", role=role, line=line[:200])

    def remove(self, sock: socket.socket) -> None:
        with self.lock:
            info = self.clients.pop(sock, None)
            role = info["role"] if info else None
            if info and self.by_role.get(role) is sock:
                self.by_role.pop(role, None)
        if role is not None:
            self.log("disconnect", role=role)


class Handler(socketserver.BaseRequestHandler):
    def handle(self) -> None:
        sock = self.request
        state: State = self.server.state  # type: ignore[attr-defined]
        sock.settimeout(0.5)
        try:
            sock.sendall(bytes((IAC, WILL, GMCP)))
        except OSError:
            return
        state.lock.acquire()
        state.clients[sock] = {"role": "?", "char_id": 0, "name": "?", "race": "czlowiek", "screen_width": 120}
        state.lock.release()
        state.log("connect")
        network_buf = b""
        text_buf = b""
        try:
            while not self.server.stop_event.is_set():  # type: ignore[attr-defined]
                try:
                    chunk = sock.recv(65536)
                except socket.timeout:
                    continue
                except OSError:
                    break
                if not chunk:
                    break
                network_buf += chunk
                plain, gmcp_list, network_buf = parse_telnet_stream(network_buf)
                for payload in gmcp_list:
                    state.handle_gmcp(sock, payload)
                text_buf += plain
                while b"\n" in text_buf:
                    raw, text_buf = text_buf.split(b"\n", 1)
                    line = raw.rstrip(b"\r").decode("utf-8", "replace")
                    if line:
                        state.handle_line(sock, line)
        finally:
            state.remove(sock)


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--port-file", type=Path, required=True)
    parser.add_argument("--log", type=Path, required=True)
    args = parser.parse_args()
    args.port_file.parent.mkdir(parents=True, exist_ok=True)
    args.log.parent.mkdir(parents=True, exist_ok=True)
    server = Server(("127.0.0.1", 0), Handler)
    server.state = State(args.log)  # type: ignore[attr-defined]
    server.stop_event = threading.Event()  # type: ignore[attr-defined]
    args.port_file.write_text(str(server.server_address[1]), encoding="ascii")
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        while True:
            time.sleep(0.2)
    except KeyboardInterrupt:
        pass
    finally:
        server.stop_event.set()  # type: ignore[attr-defined]
        server.shutdown()
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
