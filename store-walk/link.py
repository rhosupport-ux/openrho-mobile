"""The code of /remote-control on the emulator: one chat opens, both sides write, nothing else is there, off ends it."""
import urllib.request
from phone import *
KEY = SECRET; BASE = "http://127.0.0.1:8262"; BAD = []; OTHERS = ("Summer list", "Fixing the shop page")
def other(): return any(find(w, exact=False) for w in OTHERS) or bool(find("Front page"))
print("::add-mask::phone-" + KEY, flush=True); print("::add-mask::" + KEY[-24:], flush=True)
def ask(path, data=None):
    r = urllib.request.Request(BASE + path, data=data, headers={"authorization": "Bearer phone-" + KEY}); return urllib.request.urlopen(r, timeout=30).read().decode()
def step(words): ask("/walk/step", words.encode()); print("STEP", words, flush=True)
def check(name, ok): print("OK  " if ok else "BAD ", name, flush=True); ok or BAD.append(name)
def there(words, wait=30, exact=False):
    end = time.time() + wait
    while time.time() < end:
        if find(words, exact): return True
        time.sleep(1)
    return False
def open_(url): subprocess.run(["adb", "shell", "am", "start", "-W", "-a", "android.intent.action.VIEW", "-c", "android.intent.category.BROWSABLE", "-d", "'" + url + "'"], capture_output=True, timeout=60); time.sleep(4)

step("phone is up, show the code")
link = ""
for _ in range(120):
    link = ask("/walk/link")
    if link: break
    time.sleep(5)
if not link: print("NO LINK came from the terminal"); sys.exit(1)
check("the code is the agreed shape", re.fullmatch(r"openrho://session/ses_\w+\?server=[0-9a-f]{12}", link) is not None)
sh("logcat", "-c")
open_(link); time.sleep(4); say("1-code-opened-signed-out")
maybe("Email me a link", 15); field("Email"); type_text("ann@example.com"); sh("input", "keyevent", "111"); say("2-email"); tap("Send the link"); time.sleep(3); say("3-link-sent")
open_("openrho://auth/done?handoff=walk&code=" + KEY[-24:]); time.sleep(8); say("4-signed-in")
if os.environ.get("DRY"):
    check("signed in: nothing asks for the sign-in any more", not find("Email me a link")); time.sleep(20); say("5-computer-away")
    check("no crash", "ai.rhobear.openrho" not in adb("logcat", "-d", "-b", "crash")); print("REHEARSAL", BAD or "GOOD", flush=True); sys.exit(1 if BAD else 0)
check("the chat opened by itself: its name and last words are there", there("Front page (fork #5)", 60) and there("Shelf 60", 20)); say("5-chat")
check("no other chat is on the screen", not other())
step("write from the terminal: say BRIDGE")
check("what the terminal wrote is on the phone", there("BRIDGE", 25)); say("6-from-the-terminal")
maybe("Message", 6, exact=False); type_text("say HARBOUR"); say("7-typed"); maybe("Send message", 6)
check("what the phone wrote is in the chat", there("HARBOUR", 60)); time.sleep(6); say("8-from-the-phone")
step("phone wrote HARBOUR")
sh("input", "keyevent", "111"); maybe("Open chats", 6); time.sleep(3); say("9-chats")
names = " ".join(seen()); check("the list has no New Chat", "New Chat" not in names); check("this chat is in the list", "Front page (fork #5)" in names); check("no other chat is in the list", not other())
back(); time.sleep(2)
step("switch it off now")
gone = there("no longer on your", 90) or there("Phone access is off", 30); say("10-off"); check("the phone says that it ended", gone)
maybe("Message", 4, exact=False); type_text("hello"); maybe("Send message", 6); time.sleep(8); say("11-after-off")
crash = adb("logcat", "-d", "-b", "crash"); check("no crash", "ai.rhobear.openrho" not in crash)
step("done")
print("RESULT", "GOOD" if not BAD else "BAD: " + "; ".join(BAD), flush=True); sys.exit(1 if BAD else 0)
