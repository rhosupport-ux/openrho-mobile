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

check("the computer has its three terminals", len(ask("/api/experimental/terminals")["data"]["terminals"]) >= 3)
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
sh("input", "swipe", "60", "588", "60", "588", "1200"); time.sleep(2); say("09b-held")
if maybe("Copy", 5): key("Paste"); time.sleep(2); say("09c-pasted")
print("AFTER PASTE", tile("claude-c")["lines"][-3:], flush=True)
key("Hide Keyboard"); time.sleep(2); say("10-whole-screen"); check("the keyboard and its row are gone", not find("Escape"))
swipe(1100, 1000, 200, 1010, 150); time.sleep(5); say("11-next")
for _ in range(4):
    if find("May I change them", False): break
    swipe(1100, 1000, 200, 1010, 150); time.sleep(5)
say("12-before")
sh("input", "tap", str(w // 2), str(h // 3)); time.sleep(3)
write("y"); sh("input", "keyevent", "66"); check("the answer arrives at the one that asked", screen("claude-b", "Both prices are changed")); say("13-answered")
sh("cmd", "connectivity", "airplane-mode", "enable"); time.sleep(20); say("14-line-lost")
check("a lost line is said", there("Connection lost", 15)); sh("cmd", "connectivity", "airplane-mode", "disable"); time.sleep(25); say("15-line-back")
check("it came back by itself", not find("Connection lost", False))
sh("settings", "put", "system", "accelerometer_rotation", "0"); sh("settings", "put", "system", "user_rotation", "1"); time.sleep(6); say("16-landscape")
sh("settings", "put", "system", "user_rotation", "0"); time.sleep(5)
sh("input", "keyevent", "3"); time.sleep(10); subprocess.run(["adb", "shell", "am", "start", "-W", "-n", os.environ["STORE_ACTIVITY"]], capture_output=True, timeout=60); time.sleep(6); say("17-back-from-elsewhere")
back(); time.sleep(4)
if not find("New Terminal"): back(); time.sleep(4)
say("18-list-again"); check("the list is back", bool(find("New Terminal")))
keep(f, "terminals-2")
f = film("terminals-3", 120)
n = need("claude-b: prices", exact=False); sh("input", "swipe", str(n["x"]), str(n["y"]), str(n["x"]), str(n["y"]), "1200"); time.sleep(2); say("18a-held")
if maybe("Add to Home Screen", 6):
    time.sleep(2); say("18b-asked"); maybe("Add to home screen", 5) or maybe("Add automatically", 3); time.sleep(3)
    sh("input", "keyevent", "3"); time.sleep(4); say("18c-home")
    if maybe("claude-b: prices", 8, exact=False): time.sleep(8); say("18d-from-the-icon"); check("the icon opens that terminal", bool(find("Escape") or find("Terminal output"))); back(); time.sleep(2); find("New Terminal") or back()
    else: check("the icon stands on the Home Screen", False)
else: check("a held tile offers the Home Screen", False)
keep(f, "terminals-3")
# A computer without OpenRho, by ssh: the runner itself, with its own sshd and tmux.
def box(*a): return subprocess.run(["bash", "store-walk/ssh-box.sh", *a], capture_output=True, text=True, timeout=300).stdout.strip()
def tmux(target): return subprocess.run(["tmux", "capture-pane", "-p", "-t", target], capture_output=True, text=True).stdout
def stands(target, words, wait=20):
    end = time.time() + wait
    while time.time() < end:
        if words in tmux(target): return True
        time.sleep(1)
    print("ON THE SERVER", tmux(target), flush=True); return False
def down(label, turns=6):
    for _ in range(turns):
        n = find(label, False)
        if n and n["y"] < 2250: return n
        swipe(600, 1700, 600, 900, 400); time.sleep(1.5)
    return find(label, False)
def into(label, words):
    """The slow test phone loses letters that come faster than it draws: read back, and once more by fours."""
    field(label); write(words)
    if there(words, 25, True): return
    print("TYPED AGAIN", label, flush=True); field(label); sh("input", "keycombination", "113", "29"); sh("input", "keyevent", "67"); time.sleep(3)
    for i in range(0, len(words), 4): sh("input", "text", words[i:i+4]); time.sleep(4)
    check(label + " is filled in", there(words, 25, True))
one = box("up"); print("SERVER", one, flush=True)
f = film("terminals-4", 170)
down("Add a Computer by ssh"); tap("Add a Computer by ssh"); say("21-add")
into("Address", "10.0.2.2:2222"); into("User", os.environ["USER"]); into("Name (optional)", "Web"); say("22-filled"); n = need("Add"); check("Add stands above the keyboard", n["y"] < 1500)
tap("Add"); time.sleep(6); down("Trust This Computer"); say("23-new")
check("the fingerprint is the server's own", bool(find(one, False)))
tap("Trust This Computer"); time.sleep(6); down("Copy the Line"); say("24-line")
line = next((n["text"] for n in nodes() if "authorized_keys" in n["text"]), ""); check("one line to paste", line.startswith("mkdir -p ~/.ssh"))
subprocess.run(["bash", "-c", line]); tap("Try Again"); time.sleep(6)
down("shop: prices"); say("25-tiles"); check("its tmux windows are the tiles", bool(find("shop: prices", False)))
tap("shop: prices", exact=False); time.sleep(6); say("26-shell")
sh("input", "tap", str(w // 2), str(h // 3)); time.sleep(3); write("y"); sh("input", "keyevent", "66")
check("the answer arrives on the server", stands("shop:prices", "Both prices are changed")); say("27-answered")
keep(f, "terminals-4")
f = film("terminals-5", 170)
box("cut"); time.sleep(12); say("28-cut"); sh("input", "keyevent", "66"); write("no"); sh("input", "keyevent", "66")
check("the line is back by itself after a cut", stands("shop:prices", "You wrote: no")); say("29-back")
back(); time.sleep(3); find("Hide Keyboard") and back(); time.sleep(5)
if not find("Terminals"): back(); time.sleep(4)
left = subprocess.run(["tmux", "list-sessions", "-F", "#{session_name}"], capture_output=True, text=True).stdout.split(); print("SESSIONS", left, flush=True)
check("no view is left on the server", left == ["logs", "shop"]); say("30-list")
two = box("other"); print("ANOTHER SERVER", two, flush=True)
down("Stopped: another computer", 8); time.sleep(6); down("Stopped: another computer", 8); say("31-changed")
check("a changed server is a hard stop", bool(find("Stopped: another computer", False)) and bool(find(two, False)) and not find("Trust This Computer"))
keep(f, "terminals-5")
sh("cmd", "uimode", "night", "yes"); time.sleep(5); say("19-list-night"); sh("cmd", "uimode", "night", "no"); time.sleep(3)
swipe(600, 900, 600, 2100, 200); swipe(600, 900, 600, 2100, 200); time.sleep(2)
tap("New Terminal"); time.sleep(6); say("20-new-shell"); back()
crash = adb("logcat", "-d", "-b", "crash"); check("no crash", "ai.rhobear.openrho" not in crash)
print(crash[-1500:] if "ai.rhobear.openrho" in crash else "", flush=True)
print("RESULT", "GOOD" if not BAD else "BAD: " + "; ".join(BAD), flush=True); sys.exit(1 if BAD else 0)
