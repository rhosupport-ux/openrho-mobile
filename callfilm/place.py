"""Where this chat runs: the folder chip under a new chat's box, its list, a path pasted, the chat's own row. The lab server, no key."""
import os, sys
os.environ.setdefault("STORE_PASSWORD", "unused-here")
from phone import *
PKG, ACT, TAG = os.environ["PKG"], os.environ["STORE_ACTIVITY"], "place-" + sys.argv[1]
bad = []
def want(label, name, wait=12, exact=True):
    end = time.time() + wait
    while time.time() < end:
        n = find(label, exact)
        if n: print("OK", name, flush=True); return n
        time.sleep(.5)
    bad.append(name); print("NOT AS WANTED", name, "| on screen:", seen()[:50], flush=True); shot(f"{TAG}-lost-" + name.replace(" ", "-")); return None
def press(n):
    if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(2)
    return n
def pic(name): shot(f"{TAG}-{name}"); print(name, seen()[:50], flush=True)
sh("cmd", "uimode", "night", "no" if "day" in TAG else "yes")
sh("am", "force-stop", PKG)
sh("am", "start", "-W", "-n", ACT, "--es", "lab-server-url", "http://10.0.2.2:4110", "--ez", "lab-reset-model-preferences", "true")
time.sleep(14)
press(want("Open chats", "the list opens")); pic("1-list")
press(want("New Chat", "a new chat")); time.sleep(3); pic("2-new-chat")
chip = find("This folder is gone. Pick another.") or find("Your home folder") or find("harbor-api") or find("tidepool-web") or find("home")
if not chip: bad.append("the chip"); print("NOT AS WANTED the chip", flush=True)
press(chip); time.sleep(2); pic("3-list-of-folders")
press(want("Search, or paste a path", "the search field", exact=False)); sh("input", "text", "/fixture/home/code/lantern-ios"); time.sleep(3)
def held(how): print("FIELD", how, [n["text"] for n in nodes() if n["cls"].endswith("EditText")], flush=True)
held("typed in one go"); time.sleep(5); held("five seconds later")
if not find("Open /fixture/home/code/lantern-ios"):
    for _ in range(2): sh("input", "keycombination", "113", "29"); sh("input", "keyevent", "67"); time.sleep(1)
    held("emptied"); type_text("/fixture/home/code/lantern-ios"); time.sleep(2); held("typed in fours")
pic("4-a-pasted-path")
press(want("Open /fixture", "the pasted folder opens", exact=False)); time.sleep(3); pic("5-the-chip-follows")
press(want("Select", "Select picks the folder")); time.sleep(3); pic("5b-picked")
if find("Select Folder"): bad.append("the folder sheet stays open")
want("lantern-ios", "the chip names the picked folder", exact=False)
press(want("Open chats", "the list again")); press(want("Session rendering lab", "a chat", exact=False)); time.sleep(4); pic("6-a-running-chat")
print("NOT AS WANTED:", bad, flush=True); sys.exit(1 if bad else 0)
