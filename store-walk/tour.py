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
time.sleep(20); say("answer"); maybe("Thought", 4, exact=False); shot("thoughts-open")
if maybe("Listen to reply", 6): time.sleep(3); say("listen"); time.sleep(5); shot("listen-later"); maybe("Speed", 3, exact=False); say("listen-speed"); close(); maybe("Pause", 3)
keep(g, "question")

# 3. What hangs on a chat.
maybe("More", 5); say("chat-menu"); swipe(600, 1700, 600, 900); say("chat-menu-2")
if maybe("How Freely May It Work?", 4, exact=False): say("chat-freely"); close()
close()
maybe("Files", 4) or (maybe("More", 5) and maybe("Files", 4)); say("files"); close()
maybe("Add attachment", 4); say("plus"); close()
maybe("Choose agent", 4); say("agents"); close()
say("after-chat")

# 4. A thing that wants an answer.
ask("Run this shell command and nothing else: touch /tmp/made-by-the-walk", 20); say("asks-me"); maybe("Yes, Once", 5); time.sleep(8); say("asked-done")
maybe("Open sessions", 4); say("chats"); close()

# 5. Every page, by day and by night.
def pages(tag):
    maybe("Chat", 4); shot(f"{tag}-chats"); maybe("For You", 4); say(f"{tag}-for-you"); maybe("Chat", 3)
    maybe("Look around", 4); page(f"{tag}-look"); maybe("Servers", 4); shot(f"{tag}-look-servers"); maybe("All", 3)
    maybe("You", 4); page(f"{tag}-you", 1); swipe(600, 700, 600, 1900)
    if reach("My Servers"): say(f"{tag}-my-servers"); back(); maybe("You", 3)
    if not (maybe("Settings", 5) or reach("Settings")): return
    page(f"{tag}-settings", 1); swipe(600, 700, 600, 1900)
    for label, more in (("Appearance", 2), ("Sessions", 1), ("Keys", 2), ("Models", 1), ("What May It Do", 1), ("Voice", 3), ("Notifications", 0), ("What’s New", 1)):
        if reach(label): page(f"{tag}-{label.lower().replace(' ', '-').replace('’', '')}", more); back(); swipe(600, 700, 600, 1900)
    back()
pages("day")
night(True); pages("night")

# 6. The three grounds, each by night and by day, on settings and on a chat.
for skin in ("Graphite", "Pink", "Clear Colors"):
    maybe("You", 4); maybe("Settings", 5) or reach("Settings"); reach("Appearance"); reach(skin); say(f"skin-{skin.split()[0].lower()}-night"); night(False); shot(f"skin-{skin.split()[0].lower()}-day"); night(True)
    back(); shot(f"skin-{skin.split()[0].lower()}-settings"); back(); maybe("Chat", 4); shot(f"skin-{skin.split()[0].lower()}-chats")
start(); time.sleep(4); say("launched-again")
