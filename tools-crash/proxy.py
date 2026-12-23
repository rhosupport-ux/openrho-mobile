"""Temporary: passes reads through to the review server and answers every write with 503, so no message ever reaches a model."""
import http.client, http.server, os, sys
UP = os.environ["UPSTREAM_HOST"]
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def handle_any(self):
        n = int(self.headers.get("content-length") or 0); body = self.rfile.read(n) if n else None
        print(self.command, self.path.split("?")[0], flush=True)
        read = self.command in ("GET", "HEAD", "OPTIONS") or "/auth" in self.path or "/pair" in self.path or "/login" in self.path
        if not read:
            out = b'{"error":"blocked by the test"}'
            self.send_response(503); self.send_header("content-type", "application/json"); self.send_header("content-length", str(len(out))); self.end_headers(); self.wfile.write(out); return
        c = http.client.HTTPSConnection(UP, timeout=600)
        skip = {"host", "connection", "accept-encoding", "content-length"}
        head = {k: v for k, v in self.headers.items() if k.lower() not in skip}
        c.request(self.command, self.path, body=body, headers=head)
        r = c.getresponse()
        self.send_response(r.status)
        for k, v in r.getheaders():
            if k.lower() not in ("transfer-encoding", "connection", "content-length"): self.send_header(k, v)
        self.send_header("connection", "close"); self.end_headers(); self.close_connection = True
        while True:
            b = r.read1(65536)
            if not b: break
            self.wfile.write(b); self.wfile.flush()
    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = do_OPTIONS = handle_any
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", 8199), H).serve_forever()
