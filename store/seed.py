"""Made-up chats on a real OpenCode server with a free model, for the store pictures."""
import base64, json, sys, time, urllib.request
U, PW, ROOT = "http://127.0.0.1:4931", sys.argv[1], sys.argv[2]
A = base64.b64encode(("opencode:" + PW).encode()).decode()
def call(p, b=None):
    r = urllib.request.Request(U + p, data=None if b is None else json.dumps(b).encode(), headers={"authorization": "Basic " + A, "content-type": "application/json"}, method="GET" if b is None else "POST")
    d = urllib.request.urlopen(r, timeout=90).read(); return json.loads(d) if d else None
provider, model = sys.argv[3].split("/", 1)
NO = " Do not run any commands."
bad = 0
for title, text in (("Trip budget", "Read trip.txt and say in two short sentences whether it fits in 900 dollars."),
                    ("Dinner ideas", "Name three quick dinners with eggs and rice, one line each."),
                    ("Website", "Write index.html: one plain page for Maple Street Bakery that says Open on Saturday, 8 to 2. Then say in one sentence what you made."),
                    ("Roof", "Read quotes.txt and compare the two quotes in a short table. Then put the cheaper one into letter.txt and say in one sentence that you did.")):
    folder = f"{ROOT}/{title.split()[0]}"
    s = call("/api/session", {"title": title, "model": {"providerID": provider, "id": model}, "location": {"directory": folder}})["data"]
    call(f"/api/session/{s['id']}/prompt", {"text": text + NO})
    time.sleep(3)
    for _ in range(80):
        if s["id"] not in json.dumps(call("/api/session/active") or {}): break
        time.sleep(2)
    out = json.dumps(call(f"/api/session/{s['id']}/message?limit=6"))
    ok = '"assistant"' in out
    bad += not ok
    print(title, "ANSWERED" if ok else "NO ANSWER " + out[:600], flush=True)
sys.exit(1 if bad else 0)
