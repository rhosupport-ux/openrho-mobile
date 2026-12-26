#!/usr/bin/env python3
"""Walks the debug app on the runner's emulator and takes the pictures. A step that is not found is noted and passed."""
import os, re, subprocess, sys, time, json, urllib.request

OUT = os.environ.get("OUT", "out")
os.makedirs(OUT, exist_ok=True)


def adb(*args, out=False):
    r = subprocess.run(["adb", *args], capture_output=True, timeout=120)
    return r.stdout if out else r.stdout.decode(errors="replace")


def nodes():
    adb("shell", "rm", "-f", "/sdcard/ui.xml")
    adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    xml = adb("shell", "cat", "/sdcard/ui.xml")
    for tag in re.findall(r"<node [^>]*>", xml):
        a = dict(re.findall(r'([\w-]+)="([^"]*)"', tag))
        x1, y1, x2, y2 = map(int, re.findall(r"\d+", a.get("bounds", "[0,0][0,0]")))
        yield a.get("text", ""), a.get("content-desc", ""), ((x1 + x2) // 2, (y1 + y2) // 2)


def tap(label, last=False, wait=2.0):
    for _ in range(3):
        found = [xy for text, desc, xy in nodes() if label in (text, desc) or desc.startswith(label + ",") or text.startswith(label)]
        if found:
            x, y = found[-1 if last else 0]
            adb("shell", "input", "tap", str(x), str(y))
            time.sleep(wait)
            return True
        time.sleep(2)
    print("NOT FOUND:", label, "| on screen:", sorted({t or d for t, d, _ in nodes() if t or d})[:40])
    return False


def shot(name):
    with open(f"{OUT}/{name}.png", "wb") as f:
        f.write(adb("exec-out", "screencap", "-p", out=True))
    print("shot", name)


def night(on):
    adb("shell", "cmd", "uimode", "night", "yes" if on else "no")
    time.sleep(3)


def start(package, *extras):
    adb("shell", "am", "force-stop", package)
    adb("shell", "am", "start", "-n", f"{package}/ai.opencode.app.MainActivity", *extras)
    time.sleep(12)


def server_sessions(base, titles):
    for title in titles:
        for path in ("/session",):
            try:
                req = urllib.request.Request(base + path, data=json.dumps({"title": title}).encode(), headers={"content-type": "application/json"})
                urllib.request.urlopen(req, timeout=20).read()
            except Exception as e:
                print("session not made:", e)


package = sys.argv[1]
night(True)
start(package)
shot("01-first-open")
tap("Skip") if not any(t == "What do you do?" for t, _, _ in nodes()) else None
shot("02-after-open")
if not any(t == "What do you do?" for t, _, _ in nodes()):
    tap("Back")
shot("03-job-or-how")
tap("Developer")
shot("04-job-picked")
tap("Next")
shot("05-how")
tap("Just look around")
shot("06-may")
night(False)
shot("07-may-day")
night(True)
tap("Next")
shot("08-everything")
tap("Yours")
shot("09-everything-yours")
tap("Magic Board")
shot("10-board-night")
adb("shell", "input", "swipe", "540", "1900", "540", "700", "300")
time.sleep(2)
shot("11-board-buttons")
night(False)
shot("12-board-buttons-day")
night(True)
tap("Back")
tap("Chat", last=True)
shot("13-chat-no-computer")
tap("Code", last=True)
shot("14-code-no-computer")

server_sessions("http://127.0.0.1:4096", ["Fix the header on small phones", "Add an order form", "Saturday hours"])
start(package, "--es", "lab-server-url", "http://10.0.2.2:4096")
shot("20-home-night")
night(False)
shot("21-home-day")
night(True)
for n, tab in (("22-chat", "Chat"), ("23-code", "Code"), ("24-rho", "Rho"), ("25-everything-paired", "Everything")):
    tap(tab, last=True)
    shot(n)
tap("Chat", last=True)
tap("Saturday hours", wait=5)
shot("26-thread")
night(False)
shot("27-thread-day")
with open(f"{OUT}/logcat.txt", "w") as f:
    f.write("\n".join(l for l in adb("logcat", "-d").splitlines() if "AndroidRuntime" in l or "FATAL" in l)[-20000:])
