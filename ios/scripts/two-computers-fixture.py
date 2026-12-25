#!/usr/bin/env python3
"""Two loopback-only computers with a few chats each, for `TwoComputersUITests`.

    python3 scripts/two-computers-fixture.py    # ports 4116 (Shop Computer) and 4117 (Studio)

Shapes as OpenRho 2.6 answers them: how a chat stands (`state`), who started it, pushed work, a computer's
health, a maker's refusal and a 3D part. The handler and event stream are approval-fixture.py's.
"""

import importlib.util
import math
import re
import struct
import sys
import threading
import time
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

spec = importlib.util.spec_from_file_location("approval_fixture", Path(__file__).with_name("approval-fixture.py"))
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)

NOW = int(time.time() * 1000)
MINUTE = 60_000
GB = 1 << 30
MODEL = {"id": "claude-opus-5-5", "providerID": "anthropic"}
OTHER = {"id": "gpt-5.6", "providerID": "openai"}


def pawn():
    """A turned chess pawn as a binary STL, 40 mm tall."""
    outline = [(0, 0), (12, 0), (12, 4), (9, 6), (6, 10), (4.5, 18), (5, 24), (8, 26), (5, 28)]
    outline += [(7.5 * math.cos(a), 33 + 7 * math.sin(a)) for a in (math.radians(d) for d in range(-40, 91, 13))] + [(0, 40)]
    turn = lambda r, z, a: (r * math.cos(a), r * math.sin(a), z)
    steps, faces = 48, []
    for (r0, z0), (r1, z1) in zip(outline, outline[1:]):
        for i in range(steps):
            a, b = 2 * math.pi * i / steps, 2 * math.pi * (i + 1) / steps
            faces += [(turn(r0, z0, a), turn(r0, z0, b), turn(r1, z1, b)), (turn(r0, z0, a), turn(r1, z1, b), turn(r1, z1, a))]
    return b"\0" * 80 + struct.pack("<I", len(faces)) + b"".join(struct.pack("<12fH", 0, 0, 0, *[v for p in face for v in p], 0) for face in faces)


def said(text, answer=None, error=None, asked=NOW):
    rows = [{"id": "msg_1", "type": "user", "text": text, "time": {"created": asked}}]
    if answer:
        rows.append({"id": "msg_2", "type": "assistant", "agent": "build", "model": MODEL, "finish": "stop",
                     "time": {"created": asked + 1000, "completed": asked + 9000}, "content": [{"type": "text", "text": answer}]})
    if error:
        rows.append({"id": "msg_2", "type": "assistant", "agent": "build", "model": OTHER, "finish": "error", "content": [], "error": error,
                     "time": {"created": asked + 1000, "completed": asked + 1200}})
    rows.append({"id": "msg_3", "type": "idle", "outcome": "failed" if error else "succeeded", "time": {"created": asked + 9000}, **({"error": error} if error else {})})
    return rows[::-1]


SPENT = {"type": "provider.quota", "message": "You exceeded your current quota.", "status": 429,
         "response": {"body": '{"error": {"message": "You exceeded your current quota.", "type": "insufficient_quota", "code": "insufficient_quota"}}'}}

COMPUTERS = {
    4116: {
        "directory": "/fixture/shop", "project": "Shop",
        "health": {"cpu": {"cores": 16, "busy": 0.31}, "memory": {"total": 64 * GB, "free": 38 * GB}, "disk": {"total": 1000 * GB, "free": 412 * GB}},
        # id, title, minutes ago, state, more, messages
        "chats": [
            ("shelf", "Photos of the new shelf", 0, None, {"metadata": {"openrho/startedBy": {"sessionID": "ses_shop_tags", "title": "Price tags for the window"}}}, said("Cut the shelf out of the photos")),
            ("pawn", "Chess pawn for the shop", 4, {"name": "done"}, {}, said("Make a pawn I can print", "The pawn is ready to print. It is 40 mm tall and stands on its own.\n\n[pawn.stl](/fixture/shop/pawn.stl)")),
            ("prices", "Prices for the spring list", 11, {"name": "broke-off", "reason": "error"}, {"outcome": "failed", "model": OTHER}, said("Compare the prices", error=SPENT)),
            ("tags", "Price tags for the window", 26, {"name": "done"}, {}, said("Make price tags", "Twelve tags are ready.")),
            ("page", "Shopping page", 48, {"name": "needs-you", "reason": "question"}, {}, said("Build the shopping page", "Should the buy button be purple or black?")),
        ],
        "working": ["shelf"],
        "pushed": [("pawn", "chess-pawn", {"number": 12, "title": "Chess pawn", "state": "merged"}, None),
                   ("tags", "price-tags", {"number": 14, "title": "Price tags", "state": "open", "checks": {"failed": 0, "running": 0}, "review": "approved"}, None)],
    },
    4117: {
        "directory": "/fixture/studio", "project": "Studio",
        "health": {"cpu": {"cores": 10, "busy": 0.72}, "memory": {"total": 32 * GB, "free": 3 * GB}, "disk": {"total": 500 * GB, "free": 61 * GB}},
        "chats": [
            ("song", "Mix the shop song", 1, None, {"model": OTHER}, said("Mix the song")),
            ("hours", "Opening hours for January", 33, {"name": "done"}, {}, said("Write the opening hours", "Done: Monday to Saturday, 9 to 6.")),
        ],
        "working": ["song"],
        "pushed": [("hours", "opening-hours", None, None)],
    },
}


class Fixture(base.Fixture):
    def __init__(self, port):
        self.computer = COMPUTERS[port]
        super().__init__()

    def session(self, chat):
        name, title, ago, state, more, _ = chat
        idle = NOW - ago * MINUTE
        value = {"id": f"ses_shop_{name}", "projectID": f"prj_{self.computer['project'].lower()}", "title": title, "agent": "build", "model": MODEL,
                 "location": {"directory": self.computer["directory"]}, "metadata": {}, "outcome": "succeeded",
                 "time": {"created": idle - 20 * MINUTE, "updated": idle, "busy": idle - MINUTE, "idle": idle, "viewed": idle}}
        value.update(more)
        if state:
            value["state"] = state
        else:
            del value["outcome"], value["time"]["idle"], value["time"]["viewed"]
        return value

    def get(self, path, query):
        it = self.computer
        if path == "/api/info":
            return 200, {"version": "2.6.0", "pid": 1, "health": it["health"]}
        if path == "/api/project":
            return 200, [{"id": f"prj_{it['project'].lower()}", "canonical": it["directory"], "name": it["project"]}]
        if path == "/api/session":
            return 200, {"data": [] if query.get("parentID", ["null"])[0] != "null" else [self.session(c) for c in it["chats"]]}
        if path == "/api/session/active":
            return 200, {"data": {f"ses_shop_{name}": {"type": "busy"} for name in it["working"]}}
        if path == "/api/vcs/pushed":
            return 200, {"access": "ready", "items": [
                {"sessionID": f"ses_shop_{name}", "repo": "shop/site", "branch": branch, "base": "main", "at": NOW, "files": 3, "additions": 80, "deletions": 4,
                 **({"pull": pull} if pull else {}), **({"live": live} if live else {})} for name, branch, pull, live in it["pushed"]]}
        if path in ("/api/model", "/api/model/default"):
            model = {"modelID": MODEL["id"], "providerID": "anthropic", "name": "Claude Opus 5.5", "enabled": True, "status": "active"}
            other = {"modelID": OTHER["id"], "providerID": "openai", "name": "GPT-5.6", "enabled": True, "status": "active"}
            return 200, {"data": [model, other] if path == "/api/model" else model}
        if path in ("/api/permission/request", "/api/form", "/api/agent", "/api/command", "/api/skill", "/api/shell"):
            return 200, {"data": []}
        match = re.fullmatch(r"/api/session/ses_shop_(\w+)(?:/(.*))?", path)
        chat = next((c for c in it["chats"] if match and c[0] == match[1]), None)
        if chat:
            return 200, {"data": self.session(chat) if match[2] is None else chat[5] if match[2] == "message" else []}
        return 404, {"error": f"Fixture route not implemented: {path}"}


class Handler(base.Handler):
    def do_GET(self):
        if not urlsplit(self.path).path.startswith("/api/fs/read"):
            return super().do_GET()
        data = pawn()
        self.send_response(200)
        self.send_header("Content-Type", "model/stl")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", "0")))
        self.respond(204, None)

    do_PATCH = do_POST


def server(port, listen=None):
    instance = ThreadingHTTPServer(("127.0.0.1", port if listen is None else listen), Handler)
    instance.daemon_threads = True
    instance.fixture = Fixture(port)
    return instance


def self_test():
    import json
    import urllib.request
    for port, count in ((4116, 5), (4117, 2)):
        it = server(port, 0)
        threading.Thread(target=it.serve_forever, daemon=True).start()
        read = lambda path: urllib.request.urlopen(f"http://127.0.0.1:{it.server_port}{path}").read()
        assert len(json.loads(read("/api/session?parentID=null"))["data"]) == count
        assert json.loads(read("/api/info"))["health"]["cpu"]["cores"]
        assert len(json.loads(read("/api/session/active"))["data"]) == 1
        part = read("/api/fs/read/pawn.stl")
        assert len(part) == 84 + 50 * struct.unpack("<I", part[80:84])[0]
    print("ok")


if __name__ == "__main__":
    if "--self-test" in sys.argv:
        self_test()
    else:
        threading.Thread(target=server(4117).serve_forever, daemon=True).start()
        server(4116).serve_forever()
