"""The person's own terminals on the emulator: a real engine, a real tmux, three stand-in programs."""
import json, urllib.request, base64
from phone import *
KEY = SECRET; BASE = "http://127.0.0.1:8272"; BAD = []; PIN = "4071"
print("::add-mask::" + KEY, flush=True)
def ask(path, data=None):
    r = urllib.request.Request(BASE + path, data=data, headers={"content-type": "application/json", "authorization": "Basic " + base64.b64encode(("opencode:" + KEY).encode()).decode()})
    return json.loads(urllib.request.urlopen(r, timeout=30).read().decode() or "null")
def check(name, ok): print("OK  " if ok else "BAD ", name, flush=True); ok or BAD.append(name); return ok
def tile(session): return next(t for t in ask("/api/experimental/terminals")["data"]["terminals"] if (t.get("tmux") or {}).get("session") == session)
def screen(session, words, wait=20):
    """What really stands in the terminal at the computer."""
    end = time.time() + wait
    while time.time() < end:
        if words in "\n".join(tile(session)["lines"]): return True
        time.sleep(1)
    print("AT THE COMPUTER", tile(session)["lines"], flush=True); return False
def there(words, wait=30, exact=False):
    end = time.time() + wait
    while time.time() < end:
        if find(words, exact): return True
        time.sleep(1)
    return False
def key(name): maybe(name, 6)
def write(text): sh("input", "text", "'" + text.replace(" ", "%s") + "'"); time.sleep(1.5)

check("the computer has three terminals", len(ask("/api/experimental/terminals")["data"]["terminals"]) == 3)
sh("locksettings", "set-pin", PIN); sh("logcat", "-c")
code = ask("/api/pair", b"{}")["code"]; print("::add-mask::" + code, flush=True)
subprocess.run(["adb", "shell", "am", "start", "-W", "-a", "android.intent.action.VIEW", "-d", f"'opencode-ios://pair?code={code}&url=http%3A%2F%2F10.0.2.2%3A8272&name=Studio'"], capture_output=True, timeout=60)
time.sleep(10); say("01-paired")
for _ in range(12):
    if find("Open chats"): break
    for b in ("Pair", "Connect", "Allow", "Skip", "Continue", "Get Started", "Not Now", "Done", "OK"):
        if find(b): print("PRESSED", b, flush=True); maybe(b, 2); break
    time.sleep(4)
time.sleep(4); say("02-home")
if not check("the phone is paired", bool(find("Open chats"))): sys.exit(1)
maybe("Open chats", 10); time.sleep(2); say("03-drawer")
f = film("terminals-1", 170)
tap("Terminals"); time.sleep(3); say("04-lock")
write(PIN); sh("input", "keyevent", "66"); time.sleep(5); say("05-list")
check("a tile that needs the person", there("Needs you", 20, False)); check("a tile that works", there("Working", 10, False))
tap("claude-c: next, Quiet", exact=False); time.sleep(6); say("06-menu")
w, h = 1200, 2400
sh("input", "tap", str(w // 2), str(h // 3)); time.sleep(3); say("07-keyboard")
check("the row of keys is there", bool(find("Escape")))
key("Down"); check("an arrow arrives", screen("claude-c", "Last key: Down"))
key("Tab"); check("Tab arrives", screen("claude-c", "Last key: Tab"))
key("Escape"); check("Esc arrives", screen("claude-c", "Last key: Esc"))
write("x"); check("a letter arrives", screen("claude-c", "Last key: x")); say("08-keys")
key("Control"); write("c"); check("Ctrl C arrives", screen("claude-c", "Stopped with Ctrl C"))
write("echo summer 123"); sh("input", "keyevent", "66"); time.sleep(3); say("09-shell")
check("a whole line runs in the shell", screen("claude-c", "123"))
keep(f, "terminals-1")
f = film("terminals-2", 170)
key("Hide Keyboard"); time.sleep(2); say("10-whole-screen")
swipe(1100, 1000, 200, 1010, 150); time.sleep(5); say("11-next")
swipe(200, 1000, 1100, 1010, 150); time.sleep(5); swipe(200, 1000, 1100, 1010, 150); time.sleep(5); say("12-before")
sh("input", "tap", str(w // 2), str(h // 3)); time.sleep(3)
write("y"); sh("input", "keyevent", "66"); check("the answer arrives at the one that asked", screen("claude-b", "Both prices are changed")); say("13-answered")
sh("cmd", "connectivity", "airplane-mode", "enable"); time.sleep(20); say("14-line-lost")
check("a lost line is said", there("Connection lost", 15)); sh("cmd", "connectivity", "airplane-mode", "disable"); time.sleep(25); say("15-line-back")
check("it came back by itself", not find("Connection lost", False))
sh("settings", "put", "system", "accelerometer_rotation", "0"); sh("settings", "put", "system", "user_rotation", "1"); time.sleep(6); say("16-landscape")
sh("settings", "put", "system", "user_rotation", "0"); time.sleep(5)
sh("input", "keyevent", "3"); time.sleep(10); subprocess.run(["adb", "shell", "am", "start", "-W", "-n", os.environ["STORE_ACTIVITY"]], capture_output=True, timeout=60); time.sleep(6); say("17-back-from-elsewhere")
sh("input", "keyevent", "111"); time.sleep(1); back(); time.sleep(4)
if not find("New Terminal"): back(); time.sleep(4)
say("18-list-again"); check("the list is back", bool(find("New Terminal")))
keep(f, "terminals-2")
sh("cmd", "uimode", "night", "yes"); time.sleep(5); say("19-list-night"); sh("cmd", "uimode", "night", "no"); time.sleep(3)
tap("New Terminal"); time.sleep(6); say("20-new-shell"); back()
crash = adb("logcat", "-d", "-b", "crash"); check("no crash", "ai.rhobear.openrho" not in crash)
print(crash[-1500:] if "ai.rhobear.openrho" in crash else "", flush=True)
print("RESULT", "GOOD" if not BAD else "BAD: " + "; ".join(BAD), flush=True); sys.exit(1 if BAD else 0)
