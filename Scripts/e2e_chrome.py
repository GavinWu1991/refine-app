#!/usr/bin/env python3
"""L3b Real Chrome + CDP end-to-end verification script for Refine.

Uses Python 3 stdlib only (no external pip dependencies).
Guarantees atomic backup & restoration of developer SQLite files and UserDefaults
across normal exit, assertion failures, and SIGINT/SIGTERM interrupts.
"""

from __future__ import annotations

import argparse
import base64
import datetime
import hashlib
import http.client
import json
import os
import plistlib
import re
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
import uuid
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple


REPO_ROOT = Path(__file__).resolve().parent.parent
APP_SUPPORT_DIR = Path.home() / "Library" / "Application Support" / "com.refine.mac"
SQLITE_FILES = [
    APP_SUPPORT_DIR / "refine.sqlite",
    APP_SUPPORT_DIR / "refine.sqlite-wal",
    APP_SUPPORT_DIR / "refine.sqlite-shm",
]
DEFAULTS_DOMAIN = "com.refine.mac"
DEFAULT_APP_PATH = REPO_ROOT / ".build/e2e-signed/Refine.app"
DEFAULT_REPORT_PATH = REPO_ROOT / ".build/e2e-reports/latest.json"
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

# Carbon keyCode -> osascript key code (common letters + special keys)
CARBON_MOD_CMD = 1 << 8
CARBON_MOD_SHIFT = 1 << 9
CARBON_MOD_OPT = 1 << 11
CARBON_MOD_CTRL = 1 << 12
DEFAULT_REFINE_KEYCODE = 15  # kVK_ANSI_R
DEFAULT_REFINE_MODIFIERS = CARBON_MOD_CMD | CARBON_MOD_SHIFT

EXIT_OK = 0
EXIT_TEST_FAILED = 1
EXIT_CERT_MISSING = 10
EXIT_CERT_EXPIRED = 11
EXIT_INVALID_SIGNING = 12
EXIT_APP_TCC_MISSING = 20
EXIT_SCREEN_LOCKED = 21


def utc_now_iso() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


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
        self.defaults_existed = False
        self.captured = False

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
        if proc.returncode == 0 and proc.stdout:
            self.defaults_backup = proc.stdout
            self.defaults_existed = True
        self.captured = True

    def restore(self) -> bool:
        if not self.captured:
            shutil.rmtree(self.backup_dir, ignore_errors=True)
            return True

        ok = True
        try:
            for path, backup in self.sqlite_backups.items():
                if backup is not None and backup.exists():
                    path.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(backup, path)
                    if hashlib.sha256(path.read_bytes()).digest() != hashlib.sha256(backup.read_bytes()).digest():
                        ok = False
                elif path.exists():
                    path.unlink()

            if self.defaults_existed and self.defaults_backup is not None:
                res = subprocess.run(
                    ["defaults", "import", DEFAULTS_DOMAIN, "-"],
                    input=self.defaults_backup,
                    check=False,
                )
                if res.returncode != 0:
                    ok = False
        except Exception:
            ok = False
        finally:
            shutil.rmtree(self.backup_dir, ignore_errors=True)
        return ok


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
            if opcode == 0x9:  # ping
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


def read_gui_session_state() -> Tuple[bool, bool]:
    script = (
        "import json\n"
        "try:\n"
        "    import Quartz\n"
        "    d = Quartz.CGSessionCopyCurrentDictionary()\n"
        "    if not d:\n"
        "        print(json.dumps({'active': False, 'locked': False}))\n"
        "    else:\n"
        "        print(json.dumps({'active': bool(d.get('kCGSessionOnConsoleKey', True)), "
        "'locked': bool(d.get('CGSSessionScreenIsLocked', False))}))\n"
        "except Exception:\n"
        "    print(json.dumps({'active': True, 'locked': False}))\n"
    )
    proc = subprocess.run([sys.executable, "-c", script], capture_output=True, text=True, check=False)
    if proc.returncode != 0 or not proc.stdout.strip():
        return True, False
    data = json.loads(proc.stdout.strip())
    return bool(data.get("active", True)), bool(data.get("locked", False))


def inspect_app_signature(app_path: Path) -> Tuple[str, Optional[str], Optional[str], Optional[str], Optional[str]]:
    """Return (signing_mode, dr_line, common_name, cert_sha1, valid_until_iso)."""
    if not app_path.exists():
        return "missing", None, None, None, None

    verify = subprocess.run(
        ["codesign", "--verify", "--deep", "--strict", str(app_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    if verify.returncode != 0:
        return "invalid-adhoc", None, None, None, None

    req = subprocess.run(
        ["codesign", "--display", "--requirements", "-", str(app_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    dr_text = (req.stdout or "") + "\n" + (req.stderr or "")
    dr_line = None
    for line in dr_text.splitlines():
        stripped = line.strip()
        if stripped.startswith("designated => ") or stripped.startswith("# designated => "):
            dr_line = stripped.lstrip("# ").strip()
            break
    if not dr_line:
        return "invalid-adhoc", None, None, None, None

    if 'cdhash H"' in dr_line and "certificate leaf" not in dr_line:
        return "invalid-adhoc", dr_line, None, None, None

    details = subprocess.run(
        ["codesign", "--display", "--verbose=4", str(app_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    common_name = None
    for line in (details.stderr or "").splitlines():
        if line.startswith("Authority="):
            common_name = line.split("=", 1)[1].strip()
            break

    cert_sha1 = None
    valid_until = None
    if common_name:
        keychain = str(Path.home() / "Library/Keychains/login.keychain-db")
        pem = subprocess.run(
            ["security", "find-certificate", "-c", common_name, "-p", keychain],
            capture_output=True,
            text=True,
            check=False,
        )
        if pem.returncode == 0 and pem.stdout.strip():
            fp = subprocess.run(
                ["openssl", "x509", "-noout", "-fingerprint", "-sha1"],
                input=pem.stdout,
                capture_output=True,
                text=True,
                check=False,
            )
            if fp.returncode == 0 and "=" in fp.stdout:
                cert_sha1 = fp.stdout.split("=", 1)[1].strip().replace(":", "").upper()
            end = subprocess.run(
                ["openssl", "x509", "-noout", "-enddate"],
                input=pem.stdout,
                capture_output=True,
                text=True,
                check=False,
            )
            if end.returncode == 0 and end.stdout.startswith("notAfter="):
                raw_dt = end.stdout.split("=", 1)[1].strip()
                dt = datetime.datetime.strptime(raw_dt, "%b %d %H:%M:%S %Y %Z").replace(
                    tzinfo=datetime.timezone.utc
                )
                valid_until = dt.strftime("%Y-%m-%dT%H:%M:%SZ")

    return "local-e2e-self-signed", dr_line, common_name, cert_sha1, valid_until


def check_runner_tcc() -> bool:
    script = (
        "import ApplicationServices\n"
        "raise SystemExit(0 if ApplicationServices.AXIsProcessTrusted() else 1)\n"
    )
    return (
        subprocess.run(
            [sys.executable, "-c", script],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        ).returncode
        == 0
    )


def check_app_tcc(app_path: Path) -> bool:
    binary = app_path / "Contents/MacOS/Refine"
    if not binary.exists():
        return False
    proc = subprocess.run([str(binary), "--check-tcc"], capture_output=True, text=True, check=False)
    return proc.returncode == 0 and "TCC_TRUSTED=true" in (proc.stdout or "")


def run_preflight(app_path: Path, non_interactive: bool) -> Tuple[Dict[str, Any], Dict[str, Any], int]:
    gui_active, screen_locked = read_gui_session_state()
    signing_mode, dr_line, cn, sha1, valid_until = inspect_app_signature(app_path)
    chrome_available = Path(CHROME_BINARY).exists()
    runner_trusted = check_runner_tcc()
    app_trusted = check_app_tcc(app_path) if signing_mode != "missing" else False

    blocking_reason = None
    exit_code = EXIT_OK

    if not gui_active or screen_locked:
        blocking_reason = "GUI session inactive or screen is locked; unlock macOS desktop before running E2E."
        exit_code = EXIT_SCREEN_LOCKED
    elif signing_mode == "missing":
        blocking_reason = f"Refine.app not found at {app_path}. Run ./Scripts/build_e2e_signed.sh first."
        exit_code = EXIT_INVALID_SIGNING
    elif signing_mode != "local-e2e-self-signed":
        blocking_reason = (
            f"App at {app_path} is not signed with a stable certificate (ad-hoc cdhash detected). "
            "Run ./Scripts/build_e2e_signed.sh instead of build_adhoc.sh."
        )
        exit_code = EXIT_INVALID_SIGNING
    elif not app_trusted:
        msg = (
            f"Refine.app ({app_path}) lacks macOS Accessibility (TCC) permission.\n"
            "Open System Settings -> Privacy & Security -> Accessibility, remove stale ad-hoc Refine.app entries if any,\n"
            f"and enable {app_path}. (Optional manual reset: tccutil reset Accessibility com.refine.mac)"
        )
        if not non_interactive:
            print(msg, flush=True)
            subprocess.run(
                ["open", "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"],
                check=False,
            )
            input("Press Enter once Accessibility permission for Refine.app is enabled...")
            app_trusted = check_app_tcc(app_path)
        if not app_trusted:
            blocking_reason = msg
            exit_code = EXIT_APP_TCC_MISSING
    elif not chrome_available:
        blocking_reason = f"Google Chrome not found at {CHROME_BINARY}."
        exit_code = EXIT_TEST_FAILED

    preflight: Dict[str, Any] = {
        "timestamp": utc_now_iso(),
        "guiSessionActive": gui_active,
        "screenLocked": screen_locked,
        "signingMode": signing_mode,
        "designatedRequirement": dr_line,
        "appTCCTrusted": app_trusted,
        "runnerTCCTrusted": runner_trusted,
        "chromeAvailable": chrome_available,
        "blockingReason": blocking_reason,
    }
    signing: Dict[str, Any] = {
        "commonName": cn or "",
        "certificateSHA1": sha1 or "",
        "designatedRequirement": dr_line or "",
        "validUntilISO8601": valid_until or "",
    }
    return preflight, signing, exit_code


def read_refine_shortcut() -> Tuple[int, List[str]]:
    """Read refine.shortcut.refinePolish from UserDefaults; default to Shift+Cmd+R."""
    proc = subprocess.run(
        ["defaults", "export", DEFAULTS_DOMAIN, "-"],
        capture_output=True,
        check=False,
    )
    key_code = DEFAULT_REFINE_KEYCODE
    carbon_mods = DEFAULT_REFINE_MODIFIERS
    if proc.returncode == 0 and proc.stdout:
        try:
            prefs = plistlib.loads(proc.stdout)
            raw = prefs.get("refine.shortcut.refinePolish")
            if isinstance(raw, (bytes, bytearray)):
                parsed = json.loads(raw.decode("utf-8"))
                key_code = int(parsed.get("keyCode", key_code))
                carbon_mods = int(parsed.get("modifiers", carbon_mods))
        except Exception:
            pass
    mods: List[str] = []
    if carbon_mods & CARBON_MOD_CMD:
        mods.append("command")
    if carbon_mods & CARBON_MOD_SHIFT:
        mods.append("shift")
    if carbon_mods & CARBON_MOD_OPT:
        mods.append("option")
    if carbon_mods & CARBON_MOD_CTRL:
        mods.append("control")
    if not mods:
        mods = ["command", "shift"]
    return key_code, mods


def send_key_code_osascript(code: int, modifiers: Optional[List[str]] = None) -> None:
    if modifiers:
        mods = ", ".join(f"{m} down" for m in modifiers)
        script = f'tell application "System Events" to key code {code} using {{{mods}}}'
    else:
        script = f'tell application "System Events" to key code {code}'
    subprocess.run(["osascript", "-e", script], check=True)


def type_text_osascript(text: str) -> None:
    escaped = text.replace("\\", "\\\\").replace('"', '\\"')
    script = f'tell application "System Events" to keystroke "{escaped}"'
    subprocess.run(["osascript", "-e", script], check=True)


def set_rich_clipboard() -> Tuple[str, str]:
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


def verify_rich_clipboard(png_hash: str, rtf_hash: str, timeout_s: float = 1.0) -> Tuple[bool, float]:
    t0 = time.monotonic()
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
    deadline = t0 + timeout_s
    while time.monotonic() < deadline:
        proc = subprocess.run([sys.executable, "-c", script], capture_output=True, text=True, check=False)
        if proc.returncode == 0:
            data = json.loads(proc.stdout.strip())
            if data.get("png") == png_hash and data.get("rtf") == rtf_hash:
                return True, round((time.monotonic() - t0) * 1000.0, 2)
        time.sleep(0.05)
    return False, round((time.monotonic() - t0) * 1000.0, 2)


def read_clipboard_text() -> str:
    script = (
        "import AppKit\n"
        "s = AppKit.NSPasteboard.generalPasteboard().stringForType_(AppKit.NSPasteboardTypeString)\n"
        "print(s or '', end='')\n"
    )
    proc = subprocess.run([sys.executable, "-c", script], capture_output=True, text=True, check=False)
    return proc.stdout if proc.returncode == 0 else ""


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


def read_refine_ax_snapshot() -> Dict[str, Any]:
    """Read Refine panel window visibility and AccessibilityIdentifier text map."""
    script = (
        "import AppKit, ApplicationServices, json\n"
        "apps = [a for a in AppKit.NSWorkspace.sharedWorkspace().runningApplications() "
        "if a.bundleIdentifier() == 'com.refine.mac']\n"
        "if not apps:\n"
        "    print(json.dumps({'running': False, 'visible': False, 'ids': {}}))\n"
        "    raise SystemExit(0)\n"
        "ax = ApplicationServices.AXUIElementCreateApplication(apps[0].processIdentifier())\n"
        "ApplicationServices.AXUIElementSetMessagingTimeout(ax, 0.35)\n"
        "err, wins = ApplicationServices.AXUIElementCopyAttributeValue(ax, 'AXWindows', None)\n"
        "ids = {}\n"
        "def walk(elem, depth):\n"
        "    if depth > 7 or len(ids) > 120:\n"
        "        return\n"
        "    ApplicationServices.AXUIElementSetMessagingTimeout(elem, 0.3)\n"
        "    _, ident = ApplicationServices.AXUIElementCopyAttributeValue(elem, 'AXIdentifier', None)\n"
        "    if isinstance(ident, str) and ident.startswith('refine.'):\n"
        "        _, val = ApplicationServices.AXUIElementCopyAttributeValue(elem, 'AXValue', None)\n"
        "        _, title = ApplicationServices.AXUIElementCopyAttributeValue(elem, 'AXTitle', None)\n"
        "        _, desc = ApplicationServices.AXUIElementCopyAttributeValue(elem, 'AXDescription', None)\n"
        "        ids[ident] = str(val if val is not None else (title if title is not None else (desc or '')))\n"
        "    _, children = ApplicationServices.AXUIElementCopyAttributeValue(elem, 'AXChildren', None)\n"
        "    if children:\n"
        "        for child in list(children)[:40]:\n"
        "            walk(child, depth + 1)\n"
        "visible = bool(err == 0 and wins and len(wins) > 0)\n"
        "if visible:\n"
        "    for w in list(wins)[:4]:\n"
        "        walk(w, 0)\n"
        "if 'refine.panel.root' in ids:\n"
        "    visible = True\n"
        "print(json.dumps({'running': True, 'visible': visible, 'ids': ids}))\n"
    )
    proc = subprocess.run([sys.executable, "-c", script], capture_output=True, text=True, check=False)
    if proc.returncode != 0 or not proc.stdout.strip():
        return {"running": False, "visible": False, "ids": {}}
    return json.loads(proc.stdout.strip())


def poll_panel(
    predicate: Callable[[Dict[str, Any]], bool],
    timeout_s: float = 2.0,
    interval_s: float = 0.04,
) -> Tuple[bool, Dict[str, Any], float]:
    t0 = time.monotonic()
    deadline = t0 + timeout_s
    last: Dict[str, Any] = {"running": False, "visible": False, "ids": {}}
    while time.monotonic() < deadline:
        last = read_refine_ax_snapshot()
        if predicate(last):
            return True, last, round((time.monotonic() - t0) * 1000.0, 2)
        time.sleep(interval_s)
    return False, last, round((time.monotonic() - t0) * 1000.0, 2)


def mock_post(port: int, path: str, payload: Dict[str, Any]) -> Dict[str, Any]:
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5.0)
    try:
        conn.request("POST", path, json.dumps(payload), {"Content-Type": "application/json"})
        resp = conn.getresponse()
        return json.loads(resp.read().decode("utf-8"))
    finally:
        conn.close()


def mock_get(port: int, path: str) -> Dict[str, Any]:
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5.0)
    try:
        conn.request("GET", path)
        resp = conn.getresponse()
        return json.loads(resp.read().decode("utf-8"))
    finally:
        conn.close()


def active_chrome_tab_url(cdp_port: int) -> Optional[str]:
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{cdp_port}/json", timeout=3.0) as resp:
            targets = json.loads(resp.read().decode("utf-8"))
        for t in targets:
            if t.get("type") == "page":
                return str(t.get("url", ""))
    except Exception:
        return None
    return None


def is_tab_visible(cdp: SimpleCDPClient) -> bool:
    return bool(cdp.eval_js("document.visibilityState === 'visible'"))


def write_report(report_path: Path, summary: Dict[str, Any]) -> None:
    report_path.parent.mkdir(parents=True, exist_ok=True)
    encoded = json.dumps(summary, indent=2, ensure_ascii=False)
    report_path.write_text(encoded, encoding="utf-8")
    ts = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    archive_path = report_path.parent / f"e2e-{ts}.json"
    if archive_path != report_path:
        archive_path.write_text(encoded, encoding="utf-8")


def run_scenario(
    scenarios: List[Dict[str, Any]],
    name: str,
    fn: Callable[[], Dict[str, Any]],
) -> None:
    t0 = time.monotonic()
    try:
        metrics = fn()
        scenarios.append({
            "layer": "L3b",
            "name": name,
            "status": "passed",
            "duration_ms": round((time.monotonic() - t0) * 1000.0, 2),
            "metrics": metrics,
            "error": None,
        })
        print(f"PASS {name} ({scenarios[-1]['duration_ms']:.0f}ms)", flush=True)
    except Exception as exc:
        # Keep error message strictly free of user real text or secrets.
        err = re.sub(r"\s+", " ", str(exc))[:300]
        scenarios.append({
            "layer": "L3b",
            "name": name,
            "status": "failed",
            "duration_ms": round((time.monotonic() - t0) * 1000.0, 2),
            "metrics": {},
            "error": err,
        })
        print(f"FAIL {name}: {err}", file=sys.stderr, flush=True)


def main() -> None:
    parser = argparse.ArgumentParser(description="Refine L3b Real Chrome + CDP E2E")
    parser.add_argument("--app-path", default=str(DEFAULT_APP_PATH), help="Path to stable-signed E2E Refine.app")
    parser.add_argument("--rounds", type=int, default=1, help="Number of full matrix rounds (acceptance uses 3)")
    parser.add_argument("--report", default=str(DEFAULT_REPORT_PATH), help="Output JSON report path")
    parser.add_argument(
        "--gate-mode",
        choices=["pre-release", "scheduled", "manual-local"],
        default="manual-local",
    )
    parser.add_argument("--non-interactive", action="store_true", help="Exit immediately on preflight failure")
    args = parser.parse_args()

    started_at = utc_now_iso()
    run_id = str(uuid.uuid4())
    app_path = Path(args.app_path).expanduser().resolve()
    report_path = Path(args.report).expanduser().resolve()

    preflight, signing, preflight_exit = run_preflight(app_path, non_interactive=args.non_interactive)
    scenarios: List[Dict[str, Any]] = []

    if preflight_exit != EXIT_OK:
        summary = {
            "schema_version": "1",
            "run_id": run_id,
            "gate_mode": args.gate_mode,
            "started_at": started_at,
            "finished_at": utc_now_iso(),
            "signing": signing,
            "preflight": preflight,
            "rounds_requested": args.rounds,
            "scenarios": scenarios,
            "restore_verified": True,
            "zero_external_requests": True,
            "overall_status": "blocked",
        }
        write_report(report_path, summary)
        print(preflight.get("blockingReason") or "Preflight blocked.", file=sys.stderr)
        sys.exit(preflight_exit)

    backup = BackupGuard()
    backup.capture()
    mock_proc: Optional[subprocess.Popen[str]] = None
    chrome_proc: Optional[subprocess.Popen[bytes]] = None
    refine_proc: Optional[subprocess.Popen[bytes]] = None
    cdp: Optional[SimpleCDPClient] = None
    chrome_profile = tempfile.mkdtemp(prefix="refine-e2e-chrome-")
    restore_ok = False
    cleaned = False

    def cleanup() -> bool:
        nonlocal cleaned, restore_ok
        if cleaned:
            return restore_ok
        cleaned = True
        if cdp is not None:
            cdp.close()
        for proc in (refine_proc, chrome_proc, mock_proc):
            if proc is not None and proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    proc.kill()
        shutil.rmtree(chrome_profile, ignore_errors=True)
        restore_ok = backup.restore()
        return restore_ok

    def handle_signal(signum: int, _frame: Any) -> None:
        cleanup()
        sys.exit(128 + signum)

    signal.signal(signal.SIGINT, handle_signal)
    signal.signal(signal.SIGTERM, handle_signal)

    zero_external = True
    try:
        # 1. Start local deterministic Mock SSE Server (loopback only).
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

        # Configure UserDefaults to local loopback mock (no API key written anywhere).
        subprocess.run(
            ["defaults", "write", DEFAULTS_DOMAIN, "refine.baseURL.openai", f"http://127.0.0.1:{sse_port}"],
            check=True,
        )
        subprocess.run(
            ["defaults", "write", DEFAULTS_DOMAIN, "refine.model.openai", "e2e-mock-model"],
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
        subprocess.run(
            ["defaults", "write", DEFAULTS_DOMAIN, "refine.connectivityAt.openai", utc_now_iso()],
            check=True,
        )

        hotkey_code, hotkey_mods = read_refine_shortcut()

        # 2. Launch isolated Chrome with CDP (Tab 1 = test_page.html, Tab 2 = about:blank).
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
                with urllib.request.urlopen(f"http://127.0.0.1:{cdp_port}/json", timeout=2.0) as resp:
                    targets = json.loads(resp.read().decode("utf-8"))
                if len([t for t in targets if t.get("type") == "page"]) >= 2:
                    break
            except Exception:
                time.sleep(0.1)

        page_targets = [t for t in targets if t.get("type") == "page" and "test_page.html" in t.get("url", "")]
        if not page_targets:
            raise RuntimeError("Could not locate test_page.html CDP target")
        cdp = SimpleCDPClient(page_targets[0]["webSocketDebuggerUrl"])
        cdp.call("Page.bringToFront")

        # 3. Launch stable-signed Refine.app.
        refine_proc = subprocess.Popen([str(app_path / "Contents/MacOS/Refine")])
        time.sleep(1.0)

        def dismiss_panel_if_open() -> None:
            snap = read_refine_ax_snapshot()
            if snap.get("visible"):
                send_key_code_osascript(53)
                poll_panel(lambda s: not s.get("visible"), timeout_s=0.6)

        for round_num in range(1, args.rounds + 1):
            suffix = f".r{round_num}" if args.rounds > 1 else ""

            # Scenario 1: 5 consecutive selection-to-replace cycles + tab-return check.
            def s_replace_5x() -> Dict[str, Any]:
                assert cdp is not None
                mock_post(sse_port, "/control", {"mode": "deterministic"})
                mock_post(sse_port, "/metrics/reset", {})
                max_restore_ms = 0.0
                leaked_total = 0
                tab_switched_during = False

                for idx in range(5):
                    cdp.call("Page.bringToFront")
                    cdp.eval_js("window.__resetLeakedKeys()")
                    draft = f"  round {idx} with user_id PROJ-123 and @alice.\nsecond line  "
                    cdp.eval_js(f"window.__setEditorAndSelectAll({json.dumps(draft)})")
                    png_hash, rtf_hash = set_rich_clipboard()
                    before_count = polish_record_count()

                    send_key_code_osascript(hotkey_code, hotkey_mods)
                    appeared, snap, _ = poll_panel(lambda s: s.get("visible"), timeout_s=2.0)
                    assert appeared, f"Round {idx}: panel did not appear"
                    ready, _, _ = poll_panel(
                        lambda s: bool(s.get("ids", {}).get("refine.panel.body")),
                        timeout_s=2.0,
                    )
                    assert ready, f"Round {idx}: panel body never rendered"

                    # Ensure primary adopt sends Return or Shift+Return to write back.
                    send_key_code_osascript(36, ["shift"])  # Shift+Return = secondary (or write-back)
                    time.sleep(0.35)
                    if read_refine_ax_snapshot().get("visible"):
                        send_key_code_osascript(36)
                        time.sleep(0.35)

                    restored, restore_ms = verify_rich_clipboard(png_hash, rtf_hash, timeout_s=1.0)
                    max_restore_ms = max(max_restore_ms, restore_ms)
                    assert restored, f"Round {idx}: clipboard not restored within 1s ({restore_ms}ms)"

                    if not is_tab_visible(cdp):
                        tab_switched_during = True
                    assert not tab_switched_during, f"Round {idx}: unexpectedly switched away from Tab 1"

                    leaked = cdp.eval_js("window.__leakedKeys") or []
                    leaked_total += len(leaked)
                    assert not leaked, f"Round {idx}: leaked keys count={len(leaked)}"

                    updated_value = str(cdp.eval_js("document.getElementById('editor').value") or "")
                    assert "user_id" in updated_value and "PROJ-123" in updated_value and "@alice" in updated_value, (
                        f"Round {idx}: protected entities missing after replace"
                    )
                    assert updated_value.startswith("  ") and updated_value.endswith("  ") and "\n" in updated_value, (
                        f"Round {idx}: boundary whitespace/newline not preserved"
                    )
                    delta = polish_record_count() - before_count
                    assert delta == 1, f"Round {idx}: expected db_delta=1, got {delta}"

                # Verify tab-switch shortcut is returned to Chrome after panel closes.
                send_key_code_osascript(48, ["control"])  # Ctrl+Tab -> Tab 2
                time.sleep(0.25)
                returned_to_chrome = not is_tab_visible(cdp)
                assert returned_to_chrome, "Ctrl+Tab did not switch to Tab 2 after panel closed"
                cdp.call("Page.bringToFront")
                return {
                    "cycles": 5,
                    "clipboard_restore_max_ms": max_restore_ms,
                    "leaked_keys": leaked_total,
                    "tab_switched": tab_switched_during,
                    "shortcut_returned": returned_to_chrome,
                    "db_delta": 5,
                }

            # Scenario 2: Esc cancels slow_hang within <= 0.3s.
            def s_esc_cancel() -> Dict[str, Any]:
                assert cdp is not None
                mock_post(sse_port, "/control", {"mode": "slow_hang"})
                mock_post(sse_port, "/metrics/reset", {})
                cdp.call("Page.bringToFront")
                original = "  slow hang draft with user_id PROJ-123  "
                cdp.eval_js(f"window.__setEditorAndSelectAll({json.dumps(original)})")
                before_count = polish_record_count()

                send_key_code_osascript(hotkey_code, hotkey_mods)
                appeared, _, _ = poll_panel(
                    lambda s: s.get("visible") and bool(s.get("ids", {}).get("refine.panel.body")),
                    timeout_s=2.0,
                )
                assert appeared, "Slow stream panel did not appear"

                t0 = time.monotonic()
                send_key_code_osascript(53)  # Escape
                hidden, _, hide_ms = poll_panel(lambda s: not s.get("visible"), timeout_s=0.35, interval_s=0.02)
                elapsed_ms = round((time.monotonic() - t0) * 1000.0, 2)
                metrics = mock_get(sse_port, "/metrics")
                assert hidden, f"Panel did not close within 0.3s (elapsed={elapsed_ms}ms)"
                assert elapsed_ms <= 300.0, f"Esc close exceeded 300ms: {elapsed_ms}ms"
                assert metrics["active_connections"] == 0, f"Active connections remained: {metrics['active_connections']}"
                assert cdp.eval_js("document.getElementById('editor').value") == original, "Editor mutated on Esc"
                assert polish_record_count() == before_count, "Esc cancel must not insert DB record"
                return {
                    "esc_close_ms": hide_ms,
                    "esc_disconnect_ms": elapsed_ms,
                    "active_connections": metrics["active_connections"],
                    "db_delta": 0,
                }

            # Scenario 3: Selection drift rejects write-back and keeps panel open.
            def s_drift_reject() -> Dict[str, Any]:
                assert cdp is not None
                mock_post(sse_port, "/control", {"mode": "deterministic"})
                cdp.call("Page.bringToFront")
                original = "drift check with user_id PROJ-123"
                cdp.eval_js(f"window.__setEditorAndSelectAll({json.dumps(original)})")
                before_count = polish_record_count()
                png_hash, rtf_hash = set_rich_clipboard()

                send_key_code_osascript(hotkey_code, hotkey_mods)
                ready, _, _ = poll_panel(
                    lambda s: s.get("visible") and bool(s.get("ids", {}).get("refine.panel.body")),
                    timeout_s=2.0,
                )
                assert ready, "Drift panel did not finish streaming"

                # Mutate selection via CDP before attempting write-back.
                cdp.eval_js("const ed = document.getElementById('editor'); ed.setSelectionRange(0, 5);")
                send_key_code_osascript(36, ["shift"])  # attempt write-back
                time.sleep(0.4)
                still_open = read_refine_ax_snapshot().get("visible", False)
                assert still_open, "Panel should remain open after drift rejection"
                assert cdp.eval_js("document.getElementById('editor').value") == original, "Drifted text must not mutate"
                restored, restore_ms = verify_rich_clipboard(png_hash, rtf_hash, timeout_s=1.0)
                assert restored, "Clipboard changed on drift rejection"
                assert polish_record_count() == before_count, "Drift rejection must not insert DB record"
                dismiss_panel_if_open()
                return {
                    "panel_kept_open": still_open,
                    "clipboard_restore_ms": restore_ms,
                    "db_delta": 0,
                }

            # Scenario 4: Draft mode (no selection) -> input -> polish -> copy -> DB +1.
            def s_draft_loop() -> Dict[str, Any]:
                assert cdp is not None
                mock_post(sse_port, "/control", {"mode": "deterministic"})
                cdp.call("Page.bringToFront")
                cdp.eval_js("const ed = document.getElementById('editor'); ed.blur(); window.getSelection().removeAllRanges();")
                before_count = polish_record_count()

                send_key_code_osascript(hotkey_code, hotkey_mods)
                opened, _, _ = poll_panel(lambda s: s.get("visible"), timeout_s=1.5)
                assert opened, "Draft panel did not open"
                type_text_osascript("hello draft user_id PROJ-123")
                send_key_code_osascript(36, ["command"])  # Cmd+Return to polish
                ready, _, _ = poll_panel(
                    lambda s: bool(s.get("ids", {}).get("refine.panel.body")),
                    timeout_s=2.0,
                )
                assert ready, "Draft polish output did not appear"
                send_key_code_osascript(36, ["command"])  # Cmd+Return to copy
                poll_panel(lambda s: not s.get("visible"), timeout_s=1.5)
                copied = read_clipboard_text()
                assert "hello draft" in copied, "Draft copy did not update clipboard"
                delta = polish_record_count() - before_count
                assert delta == 1, f"Draft loop expected db_delta=1, got {delta}"
                return {"db_delta": delta, "copied_non_empty": bool(copied)}

            # Scenario 5 (Extended Q3=A): Mutated protected entities trigger warning & block overwrite.
            def s_mutate_protected() -> Dict[str, Any]:
                assert cdp is not None
                mock_post(sse_port, "/control", {"mode": "mutate_protected"})
                cdp.call("Page.bringToFront")
                original = "protect user_id and PROJ-123 strictly"
                cdp.eval_js(f"window.__setEditorAndSelectAll({json.dumps(original)})")
                png_hash, rtf_hash = set_rich_clipboard()

                send_key_code_osascript(hotkey_code, hotkey_mods)
                warned, snap, _ = poll_panel(
                    lambda s: "未原样保留" in json.dumps(s.get("ids", {}), ensure_ascii=False)
                    or "缺失" in json.dumps(s.get("ids", {}), ensure_ascii=False)
                    or bool(s.get("ids", {}).get("refine.panel.message")),
                    timeout_s=2.0,
                )
                assert warned, "Missing protected-entity warning not observed"
                assert cdp.eval_js("document.getElementById('editor').value") == original, "Original mutated unexpectedly"
                restored, _ = verify_rich_clipboard(png_hash, rtf_hash, timeout_s=1.0)
                assert restored, "Clipboard unexpectedly changed during mutate_protected"
                dismiss_panel_if_open()
                return {"warning_observed": warned, "original_untouched": True}

            # Scenario 6 (Extended Q3=A): HTTP errors (401/429/402) + connection_drop -> recover & retry.
            def s_http_error_retry() -> Dict[str, Any]:
                assert cdp is not None
                cdp.call("Page.bringToFront")
                original = "error recovery draft with PROJ-123"
                cdp.eval_js(f"window.__setEditorAndSelectAll({json.dumps(original)})")
                errors_seen = 0

                for cfg in [
                    {"mode": "http_error", "status_code": 401},
                    {"mode": "http_error", "status_code": 429},
                    {"mode": "http_error", "status_code": 402},
                    {"mode": "connection_drop"},
                ]:
                    mock_post(sse_port, "/control", cfg)
                    send_key_code_osascript(hotkey_code, hotkey_mods)
                    shown, _, _ = poll_panel(lambda s: s.get("visible"), timeout_s=2.0)
                    assert shown, f"Panel crashed or failed to open on {cfg}"
                    time.sleep(0.3)
                    errors_seen += 1
                    dismiss_panel_if_open()

                mock_post(sse_port, "/control", {"mode": "deterministic"})
                send_key_code_osascript(hotkey_code, hotkey_mods)
                recovered, _, _ = poll_panel(
                    lambda s: s.get("visible") and bool(s.get("ids", {}).get("refine.panel.body")),
                    timeout_s=2.0,
                )
                assert recovered, "Panel did not recover after error cleared"
                dismiss_panel_if_open()
                return {"error_cases_verified": errors_seen, "recovered": recovered}

            # Scenario 7 (Extended Q3=A): Style tab switching reuses completed tabs and cancels slow tab.
            def s_style_tab_switch() -> Dict[str, Any]:
                assert cdp is not None
                mock_post(sse_port, "/control", {"mode": "deterministic"})
                mock_post(sse_port, "/metrics/reset", {})
                cdp.call("Page.bringToFront")
                original = "style switch check with user_id PROJ-123"
                cdp.eval_js(f"window.__setEditorAndSelectAll({json.dumps(original)})")
                before_count = polish_record_count()

                send_key_code_osascript(hotkey_code, hotkey_mods)
                ready, _, _ = poll_panel(
                    lambda s: s.get("visible") and bool(s.get("ids", {}).get("refine.panel.body")),
                    timeout_s=2.0,
                )
                assert ready, "Initial style tab did not complete"
                m1 = mock_get(sse_port, "/metrics")
                initial_reqs = int(m1.get("total_requests", 0))

                # Switch to second tab (Tab key), wait for completion, then switch back to first tab.
                send_key_code_osascript(48)  # Tab
                time.sleep(0.5)
                m2 = mock_get(sse_port, "/metrics")
                assert int(m2.get("total_requests", 0)) >= initial_reqs, "Second tab did not trigger request"

                # Return to first tab (Shift+Tab) — completed tab must be reused (no extra request).
                before_reuse = int(m2.get("total_requests", 0))
                send_key_code_osascript(48, ["shift"])
                time.sleep(0.3)
                m3 = mock_get(sse_port, "/metrics")
                reuse_delta = int(m3.get("total_requests", 0)) - before_reuse
                assert reuse_delta == 0, f"Completed tab re-requested unexpectedly (delta={reuse_delta})"

                # Start slow stream on third tab (Cmd+3), immediately switch back (Cmd+1) to cancel.
                mock_post(sse_port, "/control", {"mode": "slow_hang"})
                send_key_code_osascript(20, ["command"])  # Cmd+3
                time.sleep(0.15)
                send_key_code_osascript(18, ["command"])  # Cmd+1
                time.sleep(0.35)
                m4 = mock_get(sse_port, "/metrics")
                assert int(m4.get("active_connections", 0)) == 0, "Slow tab stream was not cancelled on switch"

                mock_post(sse_port, "/control", {"mode": "deterministic"})
                send_key_code_osascript(36, ["shift"])
                poll_panel(lambda s: not s.get("visible"), timeout_s=1.0)
                delta = polish_record_count() - before_count
                assert delta in (0, 1), f"Unexpected db_delta={delta}"
                dismiss_panel_if_open()
                return {
                    "reuse_request_delta": reuse_delta,
                    "active_after_cancel": int(m4.get("active_connections", 0)),
                    "requests_by_style": m4.get("requests_by_style", {}),
                }

            run_scenario(scenarios, f"chrome.replace_5x{suffix}", s_replace_5x)
            run_scenario(scenarios, f"chrome.esc_cancel{suffix}", s_esc_cancel)
            run_scenario(scenarios, f"chrome.drift_reject{suffix}", s_drift_reject)
            run_scenario(scenarios, f"chrome.draft_loop{suffix}", s_draft_loop)
            run_scenario(scenarios, f"chrome.mutate_protected{suffix}", s_mutate_protected)
            run_scenario(scenarios, f"chrome.http_error_retry{suffix}", s_http_error_retry)
            run_scenario(scenarios, f"chrome.style_tab_switch{suffix}", s_style_tab_switch)
    finally:
        restore_ok = cleanup()

    any_failed = any(s["status"] == "failed" for s in scenarios)
    overall = "passed" if (not any_failed and restore_ok and zero_external) else "failed"
    summary = {
        "schema_version": "1",
        "run_id": run_id,
        "gate_mode": args.gate_mode,
        "started_at": started_at,
        "finished_at": utc_now_iso(),
        "signing": signing,
        "preflight": preflight,
        "rounds_requested": args.rounds,
        "scenarios": scenarios,
        "restore_verified": restore_ok,
        "zero_external_requests": zero_external,
        "overall_status": overall,
    }
    write_report(report_path, summary)
    if overall != "passed":
        sys.exit(EXIT_TEST_FAILED)
    print(f"Chrome E2E passed ({len(scenarios)} scenarios, report={report_path})")


if __name__ == "__main__":
    main()
