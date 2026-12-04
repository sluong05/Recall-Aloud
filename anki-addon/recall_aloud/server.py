"""Tiny localhost web server that hosts the Recall Aloud page and relays its requests
to Anki. Bound to 127.0.0.1 only; every API call needs the per-launch token, and the
Host header is checked so other websites can't reach it."""
import json
import os
import secrets
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAX_UPLOAD = 2 * 1024 ** 3


class Server:
    def __init__(self, html_path, call, on_import, port=8766):
        self.html_path, self.call, self.on_import = html_path, call, on_import
        self.port, self.token, self.httpd = port, secrets.token_urlsafe(24), None

    @property
    def url(self):
        return "http://127.0.0.1:%d/" % self.port

    def start(self):
        handler = _make_handler(self)
        for p in (self.port, 0):
            try:
                self.httpd = ThreadingHTTPServer(("127.0.0.1", p), handler)
                break
            except OSError:
                continue
        self.port = self.httpd.server_address[1]
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def stop(self):
        if self.httpd:
            self.httpd.shutdown()
            self.httpd = None


def _make_handler(srv):
    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _host_ok(self):
            return self.headers.get("Host", "") in ("127.0.0.1:%d" % srv.port, "localhost:%d" % srv.port)

        def _send(self, code, body, ctype="application/json"):
            data = body if isinstance(body, bytes) else json.dumps(body).encode()
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if not self._host_ok():
                return self._send(403, {"error": "forbidden"})
            if self.path.split("?")[0] not in ("/", "/index.html"):
                return self._send(404, {"error": "not found"})
            with open(srv.html_path, encoding="utf-8") as f:
                html = f.read()
            boot = "<script>window.RA=%s</script>" % json.dumps({"addon": True, "token": srv.token})
            self._send(200, html.replace("<!--RA_BOOT-->", boot, 1).encode(), "text/html; charset=utf-8")

        def do_POST(self):
            if not self._host_ok():
                return self._send(403, {"error": "forbidden"})
            n = int(self.headers.get("Content-Length") or 0)
            path = self.path.split("?")[0]
            if path == "/api":
                if n > 1_000_000:
                    return self._send(413, {"error": "too large"})
                try:
                    p = json.loads(self.rfile.read(n) or b"{}")
                except ValueError:
                    return self._send(400, {"error": "bad json"})
                # sendBeacon can't set headers, so the token may also come in the body
                if not secrets.compare_digest(str(self.headers.get("X-RA-Token") or p.get("token") or ""), srv.token):
                    return self._send(403, {"error": "bad token"})
                try:
                    return self._send(200, {"result": srv.call(p.get("action", ""), p)})
                except Exception as e:  # report to the page instead of crashing the thread
                    return self._send(200, {"error": str(e)})
            if path == "/upload":
                if not secrets.compare_digest(str(self.headers.get("X-RA-Token") or ""), srv.token):
                    return self._send(403, {"error": "bad token"})
                if n <= 0 or n > MAX_UPLOAD:
                    return self._send(413, {"error": "file too large or empty"})
                fd, tmp = tempfile.mkstemp(suffix=".apkg", prefix="recall_aloud_")
                with os.fdopen(fd, "wb") as out:
                    left = n
                    while left:
                        chunk = self.rfile.read(min(left, 1 << 20))
                        if not chunk:
                            break
                        out.write(chunk)
                        left -= len(chunk)
                srv.on_import(tmp)
                return self._send(200, {"result": {"ok": True}})
            self._send(404, {"error": "not found"})

    return H
