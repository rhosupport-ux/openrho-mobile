"""One real chat, one approval and one file from the phone app, against a real computer on this runner. Never prints the password."""
from phone import *
from seed import read
GOOD = {}
def say(name): shot(name); print("SEEN", name, "|", seen()[:40], flush=True)
def done(what, ok): GOOD[what] = ok; print(("PASS " if ok else "FAIL ") + what, flush=True)
def on(label, wait=8, exact=True):
    end = time.time() + wait
    while time.time() < end:
        n = find(label, exact)
        if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(2); return True
        time.sleep(1)
    print("NOT THERE", label, "| on screen:", seen()[:40], flush=True); return False
def until(check, wait):
    end = time.time() + wait
    while time.time() < end:
        try:
            if check(): return True
        except Exception as e: print("not yet:", type(e).__name__, flush=True)
        time.sleep(3)
    return False
def replies(): return [t for k, t, _ in read() if k == "assistant" and t.strip()]
def tools(): return [x for _, _, ts in read() for x in ts]
def box():
    n = need("Message", wait=30, exact=False); sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(1)
def send(words):
    box(); type_text(words); time.sleep(1); on("Send message")

sh("am", "start", "-W", "-n", os.environ["STORE_ACTIVITY"]); time.sleep(8)
tap("Show me")
for _ in range(6): tap("Next")
tap("Connect my computer"); tap("Type its address"); time.sleep(2); on("Enter a Server Address", 3)
field("Server address"); type_text("http://10.0.2.2:4917"); field("Password"); type_text(SECRET); sh("input", "keyevent", "4"); time.sleep(1)
tap("Connect"); time.sleep(12); on("Don’t allow", 3); say("01-connected")
if not find("Message", False): on("Open chats"); on("Quotes")
say("02-chat")
send("Say in one short sentence which quote in quotes.txt is cheaper.")
ok = until(lambda: replies() and "Tidepool" in " ".join(replies()), 120); time.sleep(5); say("03-answer")
done("chat: a real answer came and is on the screen", ok and bool(find("Tidepool", exact=False)))
send("Run the shell command: date -u. Then tell me the year.")
card = bool(until(lambda: find("Yes, Once"), 90)); say("04-asks")
if card: on("Yes, Once")
ran = card and until(lambda: any(n in ("bash", "shell") and s == "completed" for n, s in tools()), 90); time.sleep(8); say("05-approved")
done("approval: the card came, Yes Once was pressed, the command ran", ran)
opened = on("More")
if opened:
    for _ in range(3):
        if find("Files"): break
        swipe(900, 1800, 900, 900)
    opened = on("Files"); time.sleep(5); say("06-files")
    opened = opened and on("quotes.txt"); time.sleep(5); say("07-file")
done("file: a file of the computer is open on the phone", bool(opened and find("Harbor Roofing", exact=False)))
print(*read(), sep="\n")
sys.exit(0 if len(GOOD) == 3 and all(GOOD.values()) else 1)
