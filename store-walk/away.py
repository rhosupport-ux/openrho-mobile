"""A computer as the phone sees it from away: Allowed after the phone's own lock, the timers, and a computer that is too old."""
from phone import *
CODE = "2580"
def wipe(): sh("input", "keyevent", "123"); sh("input", "keyevent", *["67"] * 60)
def reach(label, exact=True, tries=5):
    for _ in range(tries):
        n = find(label, exact)
        if n and n["y"] < 2280: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(3); return True
        swipe(600, 1800, 600, 900)
    print("NOT THERE", label, "| on screen:", seen()[:40], flush=True); return False
def connect(machine, first):
    if first: tap("Show me"); [tap("Next") for _ in range(5)]; tap("Next"); tap("Connect my computer")
    tap("Type its address"); time.sleep(2); maybe("Enter a Server Address")
    field("Server address"); wipe(); type_text(f"{os.environ['STORE_SERVER']}/v1/machines/{machine}/c"); field("Password"); wipe(); type_text(SECRET); sh("input", "keyevent", "4"); time.sleep(1)
    tap("Connect"); time.sleep(12); say(f"{machine}-connected"); maybe("Don’t allow", 3)
def settings():
    for _ in range(4):
        if find("You") and find("Look around"): break
        back()
    maybe("You", 4); return reach("Settings")
def choose(which):
    """The first connector's menu, and one of its choices."""
    n = next((n for n in nodes() if n["desc"].startswith("What agents may do with") or n["text"] in ("Reads", "Ask", "Allowed", "Never")), None)
    if not n: print("NO CHOICE on", seen()[:40], flush=True); return
    sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(2); shot(f"menu-{which.lower()}"); maybe(which, 5); time.sleep(3)

start(); connect("m1", True)
f = film("allowed", 150)
if settings() and reach("Connectors"):
    time.sleep(4); say("connectors")
    choose("Allowed"); say("allowed-no-lock")
    print("LOCK", sh("locksettings", "set-pin", CODE).strip(), flush=True); time.sleep(2)
    choose("Allowed"); say("allowed-lock"); back(); time.sleep(2); say("allowed-lock-refused")
    choose("Allowed"); say("allowed-lock-again"); type_text(CODE); sh("input", "keyevent", "66"); time.sleep(4); say("allowed-done")
    choose("Never"); say("never-done")
keep(f, "allowed")
print("LOCK OFF", sh("locksettings", "clear", "--old", CODE).strip(), flush=True)
for _ in range(4):
    if find("You") and find("Look around"): break
    back()
maybe("Chat", 4); maybe("Open sessions", 4); say("chats"); maybe("Orders of the week", 5, exact=False); time.sleep(3); say("chat")
g = film("timers", 100)
maybe("More", 5); shot("chat-menu"); maybe("Session Info", 4, exact=False) or maybe("Info", 3, exact=False); time.sleep(3); say("sheet")
if not find("Timers"): swipe(600, 1900, 600, 900); say("sheet-2")
if maybe("Options for Read new orders", 5): shot("timer-menu"); maybe("Pause", 4); time.sleep(3); say("timer-paused")
if maybe("Options for Read new orders", 5): maybe("Resume", 4); time.sleep(3); say("timer-resumed")
if maybe("Options for Tidy the inbox", 5): maybe("Delete Timer", 4); say("timer-delete-asks"); maybe("Delete", 4); time.sleep(3); say("timer-deleted")
keep(g, "timers")

# The same computer, but every new door is refused the way a relay does it for an older one.
sh("pm", "clear", "ai.rhobear.openrho.debug"); start(); connect("old", True)
if settings():
    for label in ("What May It Do", "Connectors", "Voice", "Notifications"):
        if reach(label): time.sleep(4); say(f"old-{label.lower().replace(' ', '-')}"); swipe(600, 1900, 600, 900); shot(f"old-{label.lower().replace(' ', '-')}-2"); back(); swipe(600, 700, 600, 1900)
