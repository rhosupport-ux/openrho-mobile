#!/usr/bin/env python3
"""Loopback-only computer with two For You cards, for `ForYouUITests`.

    python3 scripts/for-you-fixture.py          # port 4115
    curl -X POST localhost:4115/fixture/reset   # both cards again
    curl localhost:4115/fixture/state           # what was said, what was taken down

The handler and event stream are approval-fixture.py's.
"""

import importlib.util
import re
import struct
import sys
import threading
import zlib
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

spec = importlib.util.spec_from_file_location("approval_fixture", Path(__file__).with_name("approval-fixture.py"))
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)

DIRECTORY = "/fixture/shop"
ASKS, SHOWS, PLAIN = "ses_for_you_asks", "ses_for_you_shows", "ses_for_you_plain"
PICTURE = f"{DIRECTORY}/night.png"


def picture():
    """A night sky over a hill, 480 by 300."""
    rows = b"".join(
        b"\0" + b"".join(
            bytes((40, 90, 60) if y > 220 - (x - 240) ** 2 // 900 else (20 + y // 8, 24 + y // 6, 70 + y // 3)) for x in range(480))
        for y in range(300))
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 480, 300, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def cards():
    return {
        ASKS: {"id": "card_asks", "sessionID": ASKS, "time": 1788602400000, "title": "Which colour should the buy button have?",
               "text": "Purple is my pick: it is our own colour. Black keeps it plain.", "asks": True,
               "choices": [{"label": "Purple", "detail": "Our own colour"}, {"label": "Black", "detail": "Plain and sharp"}]},
        SHOWS: {"id": "card_shows", "sessionID": SHOWS, "time": 1788602300000, "title": "The night picture is ready",
                "text": "It goes on top of the page.", "asks": False, "files": [{"path": PICTURE, "mime": "image/png"}]},
    }


class Fixture(base.Fixture):
    def reset(self, mode=None, emit_event=True):
        with self.condition:
            self.mode, self.posts, self.reads, self.cards = "for-you", [], {}, cards()
            return self.snapshot()

    def snapshot(self):
        return {"posts": list(self.posts), "cards": sorted(self.cards)}

    def session(self, identifier):
        title, updated = {ASKS: ("Shopping page", 3), SHOWS: ("Night picture", 2), PLAIN: ("Old notes", 1)}[identifier]
        card = self.cards.get(identifier)
        return {"id": identifier, "projectID": "prj_shop", "title": title, "location": {"directory": DIRECTORY},
                "time": {"created": 1788602000000, "updated": 1788602000000 + updated * 1000, "idle": 1788602000000 + updated * 1000},
                "model": {"id": "fixture-model", "providerID": "fixture"}, "metadata": {"forYou": card} if card else {}}

    def get(self, path, query):
        with self.condition:
            if path == "/fixture/state":
                return 200, self.snapshot()
            if path == "/api/info":
                return 200, {"version": "2.6.0", "pid": 4115}
            if path == "/api/project":
                return 200, [{"id": "prj_shop", "canonical": DIRECTORY, "name": "Shop"}]
            if path == "/api/session":
                return 200, {"data": [] if query.get("parentID", ["null"])[0] != "null" else [self.session(i) for i in (ASKS, SHOWS, PLAIN)]}
            if path in ("/api/permission/request", "/api/form"):
                return 200, {"data": []}
            match = re.fullmatch(r"/api/session/(ses_for_you_\w+)(?:/(.*))?", path)
            if match:
                if match[2] is None:
                    return 200, {"data": self.session(match[1])}
                said = [{"id": post["id"], "type": "user", "text": post["text"]} for post in self.posts if post["sessionID"] == match[1]]
                return 200, {"data": said[::-1] if match[2] == "message" else []}
        return super().get(path, query)

    def write(self, method, path, body):
        """A sent message takes the card down, as the real server does; so does a PATCH without it."""
        with self.condition:
            match = re.fullmatch(r"/api/session/(ses_for_you_\w+)(?:/(\w+))?", path)
            if not match:
                return 404, {"error": f"Fixture does not accept {method} {path}"}
            identifier, what = match.groups()
            if what == "prompt":
                self.posts.append({"id": body.get("id"), "sessionID": identifier, "text": body.get("text") or body.get("prompt", {}).get("text")})
                self.cards.pop(identifier, None)
            elif method == "PATCH" and "metadata" in body:
                card = body["metadata"].get("forYou")
                self.cards.pop(identifier, None)
                if card:
                    self.cards[identifier] = card
            else:
                return 204, None
            self.emit("session.metadata.updated", {"sessionID": identifier, "metadata": self.session(identifier)["metadata"]})
            return 200, {"data": self.session(identifier)}


class Handler(base.Handler):
    def do_GET(self):
        path = urlsplit(self.path).path
        if not path.startswith("/api/fs/read"):
            return super().do_GET()
        data = picture()
        self.send_response(200)
        self.send_header("Content-Type", "image/png")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        path = urlsplit(self.path).path
        body = base.json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))) or b"{}")
        if path == "/fixture/reset":
            return self.respond(200, self.server.fixture.reset())
        self.respond(*self.server.fixture.write(self.command, path, body))

    do_PATCH = do_POST


def server(port):
    instance = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    instance.daemon_threads = True
    instance.fixture = Fixture()
    return instance


def self_test():
    import json
    import urllib.request
    it = server(0)
    threading.Thread(target=it.serve_forever, daemon=True).start()

    def call(path, body=None, method="GET"):
        data = None if body is None else json.dumps(body).encode()
        with urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{it.server_port}{path}", data=data, method=method)) as answer:
            text = answer.read()
            return json.loads(text) if text[:1] in b"{[" and text else text

    assert call("/api/session")["data"][0]["metadata"]["forYou"]["asks"]
    call(f"/api/session/{ASKS}/prompt", {"id": "msg_1", "text": "Purple"}, "POST")
    call(f"/api/session/{SHOWS}", {"metadata": {}}, "PATCH")
    assert call("/fixture/state") == {"posts": [{"id": "msg_1", "sessionID": ASKS, "text": "Purple"}], "cards": []}
    assert call("/api/fs/read/night.png")[1:4] == b"PNG"
    print("ok")


if __name__ == "__main__":
    self_test() if "--self-test" in sys.argv else server(4115).serve_forever()
