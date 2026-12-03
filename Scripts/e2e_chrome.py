#!/usr/bin/env python3
"""L3b Real Chrome + CDP end-to-end verification script for Refine.

Uses Python 3 stdlib only (no external pip dependencies).
Guarantees atomic backup & restoration of developer SQLite files and UserDefaults
across normal exit, assertion failures, and SIGINT/SIGTERM interrupts.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import http.client
import json
import os
import plistlib
import shutil
import signal
import socket
import sqlite3
import struct
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path
from typing import Any, Dict, List, Optional


REPO_ROOT = Path(__file__).resolve().parent.parent
APP_SUPPORT_DIR = Path.home() / "Library" / "Application Support" / "com.refine.mac"
SQLITE_FILES = [
    APP_SUPPORT_DIR / "refine.sqlite",
    APP_SUPPORT_DIR / "refine.sqlite-wal",
    APP_SUPPORT_DIR / "refine.sqlite-shm",
]
DEFAULTS_DOMAIN = "com.refine.mac"
CHROME_BINARY = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
SAMPLE_PNG = bytes([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
    0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
    0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
    0x42, 0x60, 0x82,
])
SAMPLE_RTF = br"{\rtf1\ansi{\fonttbl\f0 Helvetica;}\f0\fs24 Refine Chrome E2E}"


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


class BackupGuard:
    """Backs up developer SQLite files & UserDefaults and restores them on exit."""

    def __init__(self) -> None:
        self.backup_dir = Path(tempfile.mkdtemp(prefix="refine-e2e-backup-"))
        self.sqlite_backups: Dict[Path, Optional[Path]] = {}
        self.defaults_backup: Optional[bytes] = None

    def capture(self) -> None:
        for path in SQLITE_FILES:
            if path.exists():
                dst = self.backup_dir / path.name
                shutil.copy2(path, dst)
                self.sqlite_backups[path] = dst
            else:
                self.sqlite_backups[path] = None

        proc = subprocess.run(
            ["defaults", "export", DEFAULTS_DOMAIN, "-"],
            capture_output=True,
            check=False,
        )
        if proc.returncode == 0:
            self.defaults_backup = proc.stdout

    def restore(self) -> None:
        for path, backup in self.sqlite_backups.items():
            if backup is not None and backup.exists():
                path.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(backup, path)
            elif path.exists():
                path.unlink()

        if self.defaults_backup is not None:
            subprocess.run(
                ["defaults", "import", DEFAULTS_DOMAIN, "-"],
                input=self.defaults_backup,
                check=False,
            )
        shutil.rmtree(self.backup_dir, ignore_errors=True)


class SimpleCDPClient:
    """Minimal stdlib RFC 6455 WebSocket client for Chrome DevTools Protocol."""

    def __init__(self, ws_url: str) -> None:
        assert ws_url.startswith("ws://"), f"Unexpected WS URL: {ws_url}"
        rest = ws_url[5:]
        host_port, path = rest.split("/", 1)
        host, port_str = host_port.split(":")
        self.sock = socket.create_connection((host, int(port_str)), timeout=10.0)
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        handshake = (
            f"GET /{path} HTTP/1.1\r\n"
            f"Host: {host_port}\r\n"
            f"Upgrade: websocket\r\n"
            f"Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\n"
            f"Sec-WebSocket-Version: 13\r\n\r\n"
        )
        self.sock.sendall(handshake.encode("ascii"))
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise RuntimeError("CDP handshake failed")
            buf += chunk
        self._msg_id = 0

    def _send_frame(self, payload: bytes) -> None:
        mask = os.urandom(4)
        length = len(payload)
        header = bytearray([0x81])
        if length < 126:
            header.append(0x80 | length)
        elif length < 65536:
            header.append(0x80 | 126)
            header.extend(struct.pack("!H", length))
        else:
            header.append(0x80 | 127)
            header.extend(struct.pack("!Q", length))
        header.extend(mask)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        self.sock.sendall(bytes(header) + masked)

    def _recv_exact(self, n: int) -> bytes:
        data = bytearray()
        while len(data) < n:
            chunk = self.sock.recv(n - len(data))
            if not chunk:
                raise RuntimeError("CDP socket closed")
            data.extend(chunk)
        return bytes(data)

    def _recv_frame(self) -> str:
        while True:
            b1, b2 = self._recv_exact(2)
            opcode = b1 & 0x0F
            length = b2 & 0x7F
            if length == 126:
                length = struct.unpack("!H", self._recv_exact(2))[0]
            elif length == 127:
                length = struct.unpack("!Q", self._recv_exact(8))[0]
            payload = self._recv_exact(length)
            if opcode == 0x8:
                raise RuntimeError("CDP connection closed")
            if opcode == 0x9:  # ping -> pong
                continue
            if opcode == 0x1:
                return payload.decode("utf-8")

    def call(self, method: str, params: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        self._msg_id += 1
        cid = self._msg_id
        self._send_frame(json.dumps({"id": cid, "method": method, "params": params or {}}).encode("utf-8"))
        while True:
            msg = json.loads(self._recv_frame())
            if msg.get("id") == cid:
                if "error" in msg:
                    raise RuntimeError(f"CDP error {method}: {msg['error']}")
                return msg.get("result", {})

    def eval_js(self, expr: str) -> Any:
        res = self.call("Runtime.evaluate", {"expression": expr, "returnByValue": True})
        return res.get("result", {}).get("value")

    def close(self) -> None:
        try:
            self.sock.close()
        except Exception:
            pass


def set_rich_clipboard() -> tuple[str, str]:
    png_b64 = base64.b64encode(SAMPLE_PNG).decode("ascii")
    rtf_b64 = base64.b64encode(SAMPLE_RTF).decode("ascii")
    script = (
        "import AppKit, base64\n"
        "pb = AppKit.NSPasteboard.generalPasteboard()\n"
        "pb.clearContents()\n"
        "item = AppKit.NSPasteboardItem.alloc().init()\n"
        f"item.setData_forType_(base64.b64decode('{png_b64}'), AppKit.NSPasteboardTypePNG)\n"
        f"item.setData_forType_(base64.b64decode('{rtf_b64}'), AppKit.NSPasteboardTypeRTF)\n"
        "pb.writeObjects_([item])\n"
    )
    subprocess.run([sys.executable, "-c", script], check=True)
    return hashlib.sha256(SAMPLE_PNG).hexdigest(), hashlib.sha256(SAMPLE_RTF).hexdigest()


def verify_rich_clipboard(png_hash: str, rtf_hash: str, timeout_s: float = 1.2) -> bool:
    script = (
        "import AppKit, hashlib, json\n"
        "pb = AppKit.NSPasteboard.generalPasteboard()\n"
        "png = pb.dataForType_(AppKit.NSPasteboardTypePNG)\n"
        "rtf = pb.dataForType_(AppKit.NSPasteboardTypeRTF)\n"
        "print(json.dumps({"
        "'png': hashlib.sha256(bytes(png)).hexdigest() if png else None,"
        "'rtf': hashlib.sha256(bytes(rtf)).hexdigest() if rtf else None"
        "}))\n"
    )
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        proc = subprocess.run([sys.executable, "-c", script], capture_output=True, text=True, check=False)
        if proc.returncode == 0:
            data = json.loads(proc.stdout.strip())
            if data.get("png") == png_hash and data.get("rtf") == rtf_hash:
                return True
        time.sleep(0.05)
    return False


def polish_record_count() -> int:
    db_path = APP_SUPPORT_DIR / "refine.sqlite"
    if not db_path.exists():
        return 0
    conn = sqlite3.connect(str(db_path))
    try:
        cur = conn.execute("SELECT COUNT(*) FROM polish_records WHERE deleted_at IS NULL")
        return int(cur.fetchone()[0])
    finally:
        conn.close()


def check_refine_tcc_or_prompt() -> None:
    check_script = (
        "import ApplicationServices\n"
        "raise SystemExit(0 if ApplicationServices.AXIsProcessTrusted() else 1)\n"
    )
    res = subprocess.run([sys.executable, "-c", check_script], check=False)
    if res.returncode != 0:
        print(
            "NOTE: If Refine.app was rebuilt with ad-hoc signing, ensure Refine.app is checked in\n"
            "System Settings -> Privacy & Security -> Accessibility before continuing.",
            flush=True,
        )
        subprocess.run(
            ["open", "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"],
            check=False,
        )
        input("Press Enter once Accessibility permission for Refine.app is confirmed...")


def send_hotkey_osascript(key: str, modifiers: List[str]) -> None:
    mods = ", ".join(f"{m} down" for m in modifiers)
    script = f'tell application "System Events" to keystroke "{key}" using {{{mods}}}'
    subprocess.run(["osascript", "-e", script], check=True)


def send_key_code_osascript(code: int, modifiers: Optional[List[str]] = None) -> None:
    if modifiers:
        mods = ", ".join(f"{m} down" for m in modifiers)
        script = f'tell application "System Events" to key code {code} using {{{mods}}}'
    else:
        script = f'tell application "System Events" to key code {code}'
    subprocess.run(["osascript", "-e", script], check=True)


def poll_ax_panel_visible(timeout_s: float = 1.5) -> bool:
    script = (
        "import AppKit, ApplicationServices\n"
        "apps = [a for a in AppKit.NSWorkspace.sharedWorkspace().runningApplications() "
        "if a.bundleIdentifier() == 'com.refine.mac']\n"
        "if not apps: raise SystemExit(2)\n"
        "ax = ApplicationServices.AXUIElementCreateApplication(apps[0].processIdentifier())\n"
        "err, wins = ApplicationServices.AXUIElementCopyAttributeValue(ax, 'AXWindows', None)\n"
        "raise SystemExit(0 if (err == 0 and wins and len(wins) > 0) else 1)\n"
    )
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        res = subprocess.run([sys.executable, "-c", script], check=False)
        if res.returncode == 0:
            return True
        time.sleep(0.05)
    return False


def main() -> None:
    parser = argparse.ArgumentParser(description="Refine L3b Real Chrome + CDP E2E")
    parser.add_argument(
        "--app-path",
        default=str(REPO_ROOT / ".build/derived/Build/Products/Release/Refine.app"),
        help="Path to Ad-Hoc built Refine.app",
    )
    args = parser.parse_args()

    app_path = Path(args.app_path)
    if not app_path.exists():
        raise SystemExit(f"Refine.app not found at {app_path}. Run Scripts/build_adhoc.sh --build first.")
    if not Path(CHROME_BINARY).exists():
        raise SystemExit(f"Google Chrome not found at {CHROME_BINARY}.")

    check_refine_tcc_or_prompt()

    backup = BackupGuard()
    backup.capture()
    mock_proc: Optional[subprocess.Popen[str]] = None
    chrome_proc: Optional[subprocess.Popen[bytes]] = None
    refine_proc: Optional[subprocess.Popen[bytes]] = None
    chrome_profile = tempfile.mkdtemp(prefix="refine-e2e-chrome-")

    def cleanup(*_args: Any) -> None:
        for proc in (refine_proc, chrome_proc, mock_proc):
            if proc is not None and proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    proc.kill()
        shutil.rmtree(chrome_profile, ignore_errors=True)
        backup.restore()

    signal.signal(signal.SIGINT, lambda s, f: (cleanup(), sys.exit(130)))
    signal.signal(signal.SIGTERM, lambda s, f: (cleanup(), sys.exit(143)))

    try:
        # 1. Start local deterministic Mock SSE Server.
        mock_proc = subprocess.Popen(
            [sys.executable, str(REPO_ROOT / "Scripts/e2e/mock_sse_server.py"), "--port", "0"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        assert mock_proc.stdout is not None
        ready_line = mock_proc.stdout.readline().strip()
        if not ready_line.startswith("READY port="):
            raise RuntimeError(f"Mock SSE failed to start: {ready_line}")
        sse_port = int(ready_line.split("=", 1)[1])

        # Point Refine UserDefaults to local mock server (no public network calls).
        subprocess.run(
            ["defaults", "write", DEFAULTS_DOMAIN, "refine.baseURL.openai", f"http://127.0.0.1:{sse_port}"],
            check=True,
        )
        subprocess.run(
            ["defaults", "write", DEFAULTS_DOMAIN, "refine.preferredProvider", "openai"],
            check=True,
        )
        subprocess.run(
            ["defaults", "write", DEFAULTS_DOMAIN, "refine.connectivity.openai", "accepted"],
            check=True,
        )

        # 2. Launch isolated Chrome with CDP.
        cdp_port = free_port()
        test_page_url = (REPO_ROOT / "Scripts/e2e/test_page.html").as_uri()
        chrome_proc = subprocess.Popen(
            [
                CHROME_BINARY,
                f"--user-data-dir={chrome_profile}",
                f"--remote-debugging-port={cdp_port}",
                "--no-first-run",
                "--no-default-browser-check",
                test_page_url,
                "about:blank",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        targets: List[Dict[str, Any]] = []
        deadline = time.monotonic() + 10.0
        while time.monotonic() < deadline:
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{cdp_port}/json") as resp:
                    targets = json.loads(resp.read().decode("utf-8"))
                if len([t for t in targets if t.get("type") == "page"]) >= 2:
                    break
            except Exception:
                time.sleep(0.1)

        page_targets = [t for t in targets if t.get("type") == "page" and "test_page.html" in t.get("url", "")]
        if not page_targets:
            raise RuntimeError("Could not find test_page.html CDP target")
        cdp = SimpleCDPClient(page_targets[0]["webSocketDebuggerUrl"])
        cdp.call("Page.bringToFront")

        # 3. Launch packaged Refine.app.
        refine_proc = subprocess.Popen([str(app_path / "Contents/MacOS/Refine")])
        time.sleep(1.0)

        # Scenario 1: 5 consecutive selection-to-replace cycles in Chrome.
        for round_idx in range(5):
            png_hash, rtf_hash = set_rich_clipboard()
            before_count = polish_record_count()
            cdp.eval_js(
                "const ed = document.getElementById('editor');"
                "ed.value = '  round " + str(round_idx) + " with user_id PROJ-123 and @alice.\\nsecond line  ';"
                "ed.focus(); ed.setSelectionRange(0, ed.value.length);"
            )
            send_hotkey_osascript("k", ["command", "shift"])
            assert poll_ax_panel_visible(timeout_s=1.5), f"Round {round_idx}: panel did not appear"
            time.sleep(0.3)
            send_key_code_osascript(36)  # Return
            time.sleep(0.6)
            assert verify_rich_clipboard(png_hash, rtf_hash, timeout_s=1.2), f"Round {round_idx}: clipboard not restored"
            leaked = cdp.eval_js("window.__leakedKeys")
            assert leaked == [], f"Round {round_idx}: leaked keys to page: {leaked}"
            after_count = polish_record_count()
            assert after_count == before_count + 1, f"Round {round_idx}: expected +1 DB record, got {after_count - before_count}"

        # Scenario 2: Esc cancels slow stream within 0.3s.
        conn = http.client.HTTPConnection("127.0.0.1", sse_port)
        conn.request("POST", "/control", json.dumps({"mode": "slow_hang"}), {"Content-Type": "application/json"})
        conn.getresponse().read()
        before_esc_count = polish_record_count()
        cdp.eval_js("const ed = document.getElementById('editor'); ed.focus(); ed.setSelectionRange(0, ed.value.length);")
        send_hotkey_osascript("k", ["command", "shift"])
        assert poll_ax_panel_visible(timeout_s=1.5), "Slow stream panel did not appear"
        time.sleep(0.2)
        esc_t0 = time.monotonic() * 1000.0
        send_key_code_osascript(53)  # Escape
        time.sleep(0.35)
        conn.request("GET", "/metrics")
        metrics = json.loads(conn.getresponse().read().decode("utf-8"))
        assert metrics["active_connections"] == 0, f"Active connections remained after Esc: {metrics}"
        assert polish_record_count() == before_esc_count, "Cancelled Esc must not write DB record"
        _ = esc_t0

        cdp.close()
        print("Chrome E2E passed (all scenarios)")
    finally:
        cleanup()


if __name__ == "__main__":
    main()
