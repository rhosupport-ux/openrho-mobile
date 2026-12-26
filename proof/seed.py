"""One empty chat "Quotes" on the computer, and afterwards what really happened in it (read from the computer, not the screen)."""
import base64, json, os, sys, urllib.request
U = "http://127.0.0.1:4917"; A = base64.b64encode(("opencode:" + os.environ["PROOF_PASSWORD"]).encode()).decode()
def call(p, b=None):
    r = urllib.request.Request(U + p, data=None if b is None else json.dumps(b).encode(), headers={"authorization": "Basic " + A, "content-type": "application/json"})
    d = urllib.request.urlopen(r, timeout=60).read(); return json.loads(d) if d else None
def make():
    provider, model = os.environ["PROOF_MODEL_USED"].split("/", 1)
    call("/api/session", {"title": "Quotes", "model": {"providerID": provider, "id": model}, "location": {"directory": os.environ["PROOF_WORK"]}})
def read():
    """The messages of the chat "Quotes": who said what, and how each tool ended."""
    s = next(s for s in call("/api/session")["data"] if s["title"] == "Quotes" or s.get("location", {}).get("directory") == os.environ["PROOF_WORK"])
    out = []
    for m in call(f"/api/session/{s['id']}/message?limit=50&order=asc")["data"]:
        parts = [p for p in m.get("content", []) if isinstance(p, dict)]
        text = m.get("text") or " ".join(p.get("text", "") for p in parts if p.get("type") == "text")
        tools = [(p.get("name"), p.get("state", {}).get("status")) for p in parts if p.get("type") == "tool"]
        out.append((m.get("type"), (text or "")[:200], tools))
    return out
if __name__ == "__main__":
    make() if sys.argv[1] == "make" else print(*read(), sep="\n")
