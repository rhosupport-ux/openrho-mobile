"""Every page of the app once by day and once by night, on a computer let in by its code. Pictures and four films."""
from phone import *

def page(name, more=0):
    say(name)
    for i in range(more): swipe(600, 1900, 600, 700); shot(f"{name}-{i + 2}")
def reach(label, exact=True, tries=5):
    """Taps a row, scrolling down to it first."""
    for _ in range(tries):
        n = find(label, exact)
        if n and n["y"] < 2280: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(2.5); return True
        swipe(600, 1800, 600, 900)
    print("NOT THERE", label, "| on screen:", seen()[:40], flush=True); return False
def close(*open_things):
    """Back, but only while the chat itself is not in front: there it would leave the app."""
    for _ in range(3):
        if find("Message") and not find("Close session list"): return
        back()
def done(limit=300):
    """Until the answer is finished: the button in the message box is no longer Stop."""
    end = time.time() + limit
    while time.time() < end:
        if not find("Stop") and not any(w in t for t in seen() for w in ("Waiting for the model", "retrying in", "Thinking")): return True
        time.sleep(4)
    print("STILL WORKING after", limit, flush=True); return False
def front():
    """The app itself in front, with its three tabs; nothing is closed that is not on top of them."""
    for _ in range(5):
        if find("You") and find("Look around"): return True
        if not any("OpenRho" in t for t in seen()) and find("Phone"): sh("am", "start", "-n", os.environ["STORE_ACTIVITY"]); time.sleep(3); continue
        back()
    start(); return bool(find("You"))
def settings():
    front(); maybe("You", 4); return reach("Settings")
def night(on): sh("cmd", "uimode", "night", "yes" if on else "no"); time.sleep(3)
def ask(words, wait=25):
    tap("Message", last=True); type_text(words); sh("input", "keyevent", "4"); time.sleep(1); maybe("Send", exact=False); time.sleep(wait)

# 1. The first start, the code before the camera, and the moment it is connected.
f = film("first-start", 120)
start(); shot("start-1"); tap("Show me"); tap("Maker"); shot("start-2")
for i in range(4): tap("Next"); time.sleep(1); shot(f"start-{i + 3}")
tap("Next"); time.sleep(3); tap("Next"); shot("start-ways"); tap("Connect my computer"); shot("start-connect"); code()
tap("Scan the code on my computer"); maybe("While using the app", 8)
for i in range(14):
    time.sleep(1); shot(f"connected-{i:02d}")
    if i > 4 and not any("Point at the code" in t for t in seen()): break
for i in range(4): time.sleep(0.5); shot(f"connected-after-{i}")
say("chat-first"); keep(f, "first-start")

# 2. One question, thoughts, the answer, and the bar that reads it.
g = film("question", 150)
ask("Write one line about this shop, then look which files are here and count them.", 3)
for i in range(6): shot(f"working-{i}"); time.sleep(2)
done(); say("answer"); maybe("Thought", 4, exact=False); shot("thoughts-open")
if maybe("Listen to reply", 6): time.sleep(3); say("listen"); time.sleep(5); shot("listen-later"); maybe("Speed", 3, exact=False); say("listen-speed"); close(); maybe("Pause", 3)
keep(g, "question")

# 3. What hangs on a chat.
maybe("More", 5); say("chat-menu")
if maybe("How Freely May It Work?", 4, exact=False): say("chat-freely")
front()
maybe("More", 5) and maybe("Files", 4); time.sleep(3); say("files"); front()
maybe("Add attachment", 4); say("plus"); close()
maybe("Choose agent", 4); say("agents"); close()
say("after-chat")

# 4. A thing that wants an answer.
ask("Run this shell command and nothing else: touch /tmp/made-by-the-walk", 20); [time.sleep(4) for _ in range(40) if not find("Yes, once") and not find("Yes, Once")]; say("asks-me"); maybe("Yes, once", 3) or maybe("Yes, Once", 3); done(120); say("asked-done")
maybe("Open sessions", 4); say("chats"); close()

# 5. Every page, by day and by night.
PAGES = (("Appearance", 1), ("Language", 0), ("Sessions", 1), ("Keys", 1), ("Models", 1), ("Skills", 1), ("Connectors", 1), ("What May It Do", 0), ("Voice", 1), ("Notifications", 1), ("What’s New", 3), ("Open-Source Licenses", 0))
def pages(tag):
    front(); maybe("Chat", 4); shot(f"{tag}-chats"); maybe("Open sessions", 4); say(f"{tag}-list")
    if maybe("For You", 3): say(f"{tag}-for-you")
    front(); maybe("Look around", 4); page(f"{tag}-look"); maybe("Servers", 4); shot(f"{tag}-look-servers"); maybe("All", 3)
    maybe("You", 4); page(f"{tag}-you")
    if reach("My Servers"): say(f"{tag}-my-servers"); front()
    if not settings(): return
    page(f"{tag}-settings", 1); swipe(600, 700, 600, 1900)
    for label, more in PAGES:
        if reach(label): page(f"{tag}-{label.lower().replace(' ', '-').replace('’', '')}", more); back(); swipe(600, 700, 600, 1900)
    front()
pages("day")
night(True); pages("night")

# 6. The three grounds, each by night and by day, on settings and on a chat.
for skin in ("Graphite", "Pink", "Clear Colors"):
    tag = f"skin-{skin.split()[0].lower()}"
    if not (settings() and reach("Appearance") and reach("Theme") and reach(skin)): continue
    time.sleep(2); say(f"{tag}-night"); night(False); shot(f"{tag}-day")
    front(); maybe("Chat", 4); shot(f"{tag}-chat-day"); night(True); shot(f"{tag}-chat-night")
start(); time.sleep(4); say("launched-again")
