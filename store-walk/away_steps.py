"""Steps against a computer seen from away."""
from phone import *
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
