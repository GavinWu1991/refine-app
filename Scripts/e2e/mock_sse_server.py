#!/usr/bin/env python3
"""Local deterministic Mock SSE Server for Refine L3b Chrome E2E tests.

Uses Python 3 stdlib only. Binds 127.0.0.1:<port> and supports:
  - POST /v1/chat/completions (OpenAI SSE)
  - POST /v1/messages (Anthropic SSE)
  - POST /control (switch deterministic behavior)
  - GET /metrics (inspect request & disconnect timestamps)
"""

from __future__ import annotations

import argparse
import http.server
import json
import re
import socketserver
import threading
import time
from typing import Any, Dict, List


class ServerState:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.control: Dict[str, Any] = {
            "mode": "deterministic",
            "status_code": None,
            "delay_ms": 0,
            "prefix": None,
        }
        self.total_requests: int = 0
        self.active_connections: int = 0
        self.disconnect_timestamps_ms: List[float] = []


STATE = ServerState()


def extract_draft_and_style(body: Dict[str, Any]) -> tuple[str, str]:
    messages = body.get("messages") or []
    user_text = ""
    for msg in messages:
        if isinstance(msg, dict) and msg.get("role") == "user":
            content = msg.get("content", "")
            if isinstance(content, str):
                user_text = content
            elif isinstance(content, list):
                user_text = "".join(
                    part.get("text", "") for part in content if isinstance(part, dict)
                )
    style = "TECH"
    if "casual" in user_text.lower():
        style = "CASUAL"
    elif "formal" in user_text.lower():
        style = "FORMAL"

    match = re.search(r"Draft:\n([\s\S]*)$", user_text)
    draft = match.group(1) if match else user_text
    return style, draft


def build_deterministic_text(style: str, draft: str, control: Dict[str, Any]) -> str:
    mode = control.get("mode", "deterministic")
    if mode == "mutate_protected":
        return draft.replace("user_id", "user_ids").replace("PROJ-123", "PROJ-124")
    if mode == "empty":
        return ""
    if mode == "whitespace":
        return "   \n  "
    prefix = control.get("prefix") or f"[{style}]"
    trimmed = draft.strip()
    return f"{prefix} {trimmed}" if trimmed else prefix


class MockSSEHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
        return

    def _read_json(self) -> Dict[str, Any]:
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length) if length > 0 else b"{}"
        try:
            return json.loads(raw.decode("utf-8"))
        except Exception:
            return {}

    def _send_json(self, code: int, payload: Dict[str, Any]) -> None:
        encoded = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)
        self.wfile.flush()

    def do_GET(self) -> None:
        if self.path == "/metrics":
            with STATE.lock:
                payload = {
                    "total_requests": STATE.total_requests,
                    "active_connections": STATE.active_connections,
                    "disconnect_timestamps_ms": list(STATE.disconnect_timestamps_ms),
                }
            self._send_json(200, payload)
            return
        if self.path == "/health":
            self._send_json(200, {"ok": True})
            return
        self._send_json(404, {"error": "not found"})

    def do_POST(self) -> None:
        if self.path == "/control":
            cfg = self._read_json()
            with STATE.lock:
                STATE.control = {
                    "mode": cfg.get("mode", "deterministic"),
                    "status_code": cfg.get("status_code"),
                    "delay_ms": int(cfg.get("delay_ms") or 0),
                    "prefix": cfg.get("prefix"),
                }
            self._send_json(200, {"ok": True, "control": STATE.control})
            return

        if self.path in ("/v1/chat/completions", "/v1/messages", "/chat/completions", "/messages"):
            is_anthropic = self.path.endswith("/messages")
            body = self._read_json()
            with STATE.lock:
                STATE.total_requests += 1
                STATE.active_connections += 1
                control = dict(STATE.control)

            try:
                self._handle_sse(is_anthropic=is_anthropic, body=body, control=control)
            finally:
                with STATE.lock:
                    STATE.active_connections = max(0, STATE.active_connections - 1)
                    STATE.disconnect_timestamps_ms.append(time.monotonic() * 1000.0)
            return

        self._send_json(404, {"error": "unknown endpoint"})

    def _write_sse(self, text: str) -> bool:
        try:
            self.wfile.write(text.encode("utf-8"))
            self.wfile.flush()
            return True
        except (BrokenPipeError, ConnectionResetError, OSError):
            return False

    def _handle_sse(self, is_anthropic: bool, body: Dict[str, Any], control: Dict[str, Any]) -> None:
        mode = control.get("mode", "deterministic")
        delay_ms = int(control.get("delay_ms") or 0)
        if delay_ms > 0:
            time.sleep(delay_ms / 1000.0)

        if mode == "http_error":
            status = int(control.get("status_code") or 429)
            self._send_json(status, {"error": {"message": f"mock error {status}"}})
            return

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.end_headers()

        style, draft = extract_draft_and_style(body)
        output = build_deterministic_text(style, draft, control)
        truncated = mode == "truncate"

        if mode == "slow_hang":
            first_delta = f"[{style}] "
            if is_anthropic:
                self._write_sse(
                    f'event: content_block_delta\ndata: {json.dumps({"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": first_delta}})}\n\n'
                )
            else:
                self._write_sse(
                    f'data: {json.dumps({"choices": [{"index": 0, "delta": {"content": first_delta}, "finish_reason": None}]})}\n\n'
                )
            # Hold open until client cancels / closes socket.
            deadline = time.monotonic() + 15.0
            while time.monotonic() < deadline:
                time.sleep(0.05)
                if is_anthropic:
                    if not self._write_sse("event: ping\ndata: {}\n\n"):
                        return
                else:
                    if not self._write_sse(": keepalive\n\n"):
                        return
            return

        midpoint = max(1, len(output) // 2)
        chunks = [output[:midpoint], output[midpoint:]] if output else []

        if is_anthropic:
            self._write_sse('event: message_start\ndata: {"type":"message_start"}\n\n')
            for piece in chunks:
                if not piece:
                    continue
                payload = {
                    "type": "content_block_delta",
                    "index": 0,
                    "delta": {"type": "text_delta", "text": piece},
                }
                if not self._write_sse(f"event: content_block_delta\ndata: {json.dumps(payload)}\n\n"):
                    return
            if truncated:
                self._write_sse(
                    'event: message_delta\ndata: {"type":"message_delta","delta":{"stop_reason":"max_tokens"}}\n\n'
                )
            self._write_sse('event: message_stop\ndata: {"type":"message_stop"}\n\n')
        else:
            for piece in chunks:
                if not piece:
                    continue
                payload = {
                    "choices": [
                        {"index": 0, "delta": {"content": piece}, "finish_reason": None}
                    ]
                }
                if not self._write_sse(f"data: {json.dumps(payload)}\n\n"):
                    return
            finish = "length" if truncated else "stop"
            end_payload = {"choices": [{"index": 0, "delta": {}, "finish_reason": finish}]}
            self._write_sse(f"data: {json.dumps(end_payload)}\n\n")
            self._write_sse("data: [DONE]\n\n")


class ReusableThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    allow_reuse_address = True
    daemon_threads = True


def main() -> None:
    parser = argparse.ArgumentParser(description="Refine Mock SSE Server")
    parser.add_argument("--port", type=int, default=0, help="Port on 127.0.0.1 (0 = ephemeral)")
    args = parser.parse_args()

    server = ReusableThreadingHTTPServer(("127.0.0.1", args.port), MockSSEHandler)
    actual_port = server.server_address[1]
    print(f"READY port={actual_port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
