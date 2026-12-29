#!/usr/bin/env python3
"""Local deterministic Mock SSE Server for Refine L3b Chrome E2E tests.

Uses Python 3 stdlib only. Binds 127.0.0.1:<port> and supports:
  - POST /v1/chat/completions (OpenAI SSE)
  - POST /v1/messages (Anthropic SSE)
  - POST /control (switch deterministic behavior)
  - GET /metrics (inspect request, style breakdown & disconnect timestamps)
  - POST /metrics/reset (reset counters & timestamps)
"""

from __future__ import annotations

import argparse
import http.server
import json
import re
import socketserver
import threading
import time
from typing import Any, Dict, List, Optional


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
        self.last_request_timestamp_ms: Optional[float] = None
        self.last_disconnect_timestamp_ms: Optional[float] = None
        self.requests_by_style: Dict[str, int] = {}


STATE = ServerState()


def extract_draft_and_style(body: Dict[str, Any]) -> tuple[str, str]:
    messages = body.get("messages") or []
    system_text = ""
    raw_sys = body.get("system")
    if isinstance(raw_sys, str):
        system_text = raw_sys
    elif isinstance(raw_sys, list):
        system_text = "".join(
            part.get("text", "") for part in raw_sys if isinstance(part, dict)
        )

    user_text = ""
    for msg in messages:
        if not isinstance(msg, dict):
            continue
        role = msg.get("role")
        content = msg.get("content", "")
        if isinstance(content, str):
            text = content
        elif isinstance(content, list):
            text = "".join(
                part.get("text", "") for part in content if isinstance(part, dict)
            )
        else:
            text = ""
        if role == "system":
            system_text += "\n" + text
        elif role == "user":
            user_text = text

    combined_lower = (system_text + "\n" + user_text).lower()
    style = "TECH"
    if "casual" in combined_lower or "自然" in combined_lower or "口语" in combined_lower:
        style = "CASUAL"
    elif "formal" in combined_lower or "正式" in combined_lower:
        style = "FORMAL"
    elif "syntax" in combined_lower or "语法" in combined_lower:
        style = "SYNTAX"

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
                    "last_request_timestamp_ms": STATE.last_request_timestamp_ms,
                    "last_disconnect_timestamp_ms": STATE.last_disconnect_timestamp_ms,
                    "requests_by_style": dict(STATE.requests_by_style),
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
            mode = str(cfg.get("mode") or "deterministic")
            allowed_modes = {
                "deterministic",
                "slow_hang",
                "mutate_protected",
                "truncate",
                "empty",
                "whitespace",
                "http_error",
                "connection_drop",
            }
            if mode not in allowed_modes:
                self._send_json(400, {"error": f"unsupported mode: {mode}"})
                return
            status_code = cfg.get("status_code")
            if status_code is not None:
                status_code = int(status_code)
            with STATE.lock:
                STATE.control = {
                    "mode": mode,
                    "status_code": status_code,
                    "delay_ms": int(cfg.get("delay_ms") or 0),
                    "prefix": cfg.get("prefix"),
                }
            self._send_json(200, {"ok": True, "control": STATE.control})
            return

        if self.path == "/metrics/reset":
            with STATE.lock:
                STATE.total_requests = 0
                STATE.active_connections = 0
                STATE.disconnect_timestamps_ms = []
                STATE.last_request_timestamp_ms = None
                STATE.last_disconnect_timestamp_ms = None
                STATE.requests_by_style = {}
            self._send_json(200, {"ok": True})
            return

        if self.path in ("/v1/chat/completions", "/v1/messages", "/chat/completions", "/messages"):
            is_anthropic = self.path.endswith("/messages")
            body = self._read_json()
            style, draft = extract_draft_and_style(body)
            now_ms = time.monotonic() * 1000.0
            with STATE.lock:
                STATE.total_requests += 1
                STATE.active_connections += 1
                STATE.last_request_timestamp_ms = now_ms
                STATE.requests_by_style[style] = STATE.requests_by_style.get(style, 0) + 1
                control = dict(STATE.control)

            try:
                self._handle_sse(
                    is_anthropic=is_anthropic,
                    style=style,
                    draft=draft,
                    control=control,
                )
            finally:
                disconnect_ms = time.monotonic() * 1000.0
                with STATE.lock:
                    STATE.active_connections = max(0, STATE.active_connections - 1)
                    STATE.disconnect_timestamps_ms.append(disconnect_ms)
                    STATE.last_disconnect_timestamp_ms = disconnect_ms
            return

        self._send_json(404, {"error": "unknown endpoint"})

    def _write_sse(self, text: str) -> bool:
        try:
            self.wfile.write(text.encode("utf-8"))
            self.wfile.flush()
            return True
        except (BrokenPipeError, ConnectionResetError, OSError):
            return False

    def _handle_sse(
        self,
        is_anthropic: bool,
        style: str,
        draft: str,
        control: Dict[str, Any],
    ) -> None:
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

        if mode == "connection_drop":
            partial = f"[{style}] "
            if is_anthropic:
                self._write_sse(
                    f'event: content_block_delta\ndata: {json.dumps({"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": partial}})}\n\n'
                )
            else:
                self._write_sse(
                    f'data: {json.dumps({"choices": [{"index": 0, "delta": {"content": partial}, "finish_reason": None}]})}\n\n'
                )
            # Abruptly drop socket without terminator event to simulate network error.
            try:
                self.connection.shutdown(2)
            except OSError:
                pass
            return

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
