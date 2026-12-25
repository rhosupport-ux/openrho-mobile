"""Two computers, a chat's files, keys, skills, connectors and the night look, against computers seen from away."""
from phone import *
from away_steps import reach, settings, wipe, connect

def on(label, wait=5, exact=True):
    ok = maybe(label, wait, exact); print("TAP", label, ok, flush=True); return ok
def drawer():
    if not find("Open chats"): start()
    on("Open chats"); time.sleep(2)
def page(label, name):
    if settings() and reach(label): time.sleep(3); say(name); back(); back()

start(); connect("m1", True); start(); time.sleep(4)
# A chat opened by itself at the start: the two tabs must be there all the same.
drawer(); say("tabs-first")
on("Code"); time.sleep(1); on("Orders of the week"); time.sleep(4); start(); time.sleep(4); drawer(); say("tabs-after-start")
on("Orders of the week"); time.sleep(3)
if on("More"):
    for _ in range(3):
        if find("Files"): break
        swipe(900, 1800, 900, 900)
    if on("Files"): time.sleep(5); say("files"); on("README.md"); time.sleep(5); say("file-read")
start()
# The second computer.
if settings(): back()
maybe("You", 4); reach("My Servers"); say("servers-one")
if reach("Add Server"):
    time.sleep(2); on("Enter Address", 3); say("add-form")
    if find("Name"): field("Name"); type_text("Workshop")
    field("Server address"); wipe(); type_text(f"{os.environ['STORE_SERVER']}/v1/machines/m2/c"); field("Password"); wipe(); type_text(SECRET); sh("input", "keyevent", "4"); time.sleep(1)
    tap("Connect"); time.sleep(12); say("servers-two")
    for _ in range(4): swipe(600, 900, 600, 1900)
    if reach("At Work Now"): time.sleep(8); say("at-work-now")
start(); drawer(); say("list-two")
n = find("Workshop"); n and sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(2); say("switch-menu")
for label, name in (("Keys", "keys"), ("What May It Do", "may-do"), ("Skills", "skills"), ("Connectors", "connectors"), ("Voice", "voice"), ("What’s New", "whats-new")):
    start(); page(label, name)
start()
if settings() and reach("Models on this phone"):
    time.sleep(3)
    for _ in range(6): swipe(600, 1900, 600, 700)
    say("models-end")
sh("cmd", "uimode", "night", "yes"); start(); time.sleep(3); say("night-chat"); drawer(); say("night-list"); on("New Chat"); time.sleep(3); say("night-new"); start(); maybe("You", 4); say("night-you")
sh("am", "force-stop", "ai.rhobear.openrho.debug"); f = film("start", 12); sh("am", "start", "-n", os.environ["STORE_ACTIVITY"]); time.sleep(8); keep(f, "start")
