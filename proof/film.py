"""Film for Google's data sync declaration: a model download on Android 13 that goes on when the app is left."""
import os, re, subprocess, sys, time, xml.etree.ElementTree as ET
OUT = "shots"; os.makedirs(OUT, exist_ok=True); PKG = os.environ["PKG"]
def adb(*a, text=True): return subprocess.run(["adb", *a], capture_output=True, text=text, timeout=90).stdout
def sh(*a): return adb("shell", *a)
def nodes():
    sh("uiautomator", "dump", "/sdcard/ui.xml")
    try: root = ET.fromstring(adb("exec-out", "cat", "/sdcard/ui.xml"))
    except ET.ParseError: return []
    out = []
    for n in root.iter("node"):
        b = [int(v) for v in re.findall(r"\d+", n.get("bounds", ""))]
        if len(b) == 4: out.append(((n.get("text") or n.get("content-desc") or "").strip(), (b[0]+b[2])//2, (b[1]+b[3])//2))
    return out
def shot(name):
    open(f"{OUT}/{name}.png", "wb").write(adb("exec-out", "screencap", "-p", text=False))
    print(name, "|", " / ".join(t for t, _, _ in nodes() if t)[:900], flush=True)
def tap(pattern, tries=8, scroll=True, last=False):
    for _ in range(tries):
        hits = [(t, x, y) for t, x, y in nodes() if re.search(pattern, t, re.I)]
        if hits:
            t, x, y = hits[-1 if last else 0]; sh("input", "tap", str(x), str(y)); print("tapped", t[:80], flush=True); time.sleep(3); return True
        if scroll: sh("input", "swipe", "600", "1700", "600", "900", "400")
        time.sleep(2)
    print("not found", pattern, flush=True); return False
sh("pm", "grant", PKG, "android.permission.POST_NOTIFICATIONS")
sh("monkey", "-p", PKG, "-c", "android.intent.category.LAUNCHER", "1"); time.sleep(15); shot("01-open")
for n in range(4):
    if not tap(r"^Skip( for now)?$|^Not now$|^Maybe later$|^Just look around$", tries=2, scroll=False): break
    shot(f"01-after-skip-{n}")
rec = subprocess.Popen(["adb", "shell", "screenrecord", "--time-limit", "150", "--size", "720x1440", "/sdcard/film.mp4"])
time.sleep(3)
shot("02-chat")
tap(r"^Chat$", scroll=False, last=True); tap(r"^You$", scroll=False, last=True); time.sleep(3); shot("02b-you"); tap(r"Models on this (phone|tablet)", tries=14); time.sleep(8); shot("03-models")
tap(r"^Download", tries=10); shot("04-after-download-tap")
if any(re.fullmatch(r"Download|Download anyway|Get|Continue|Allow", t) for t, _, _ in nodes()): tap(r"^(Download anyway|Download|Get|Continue|Allow)$", scroll=False, last=True)
time.sleep(4); shot("05-downloading")
sh("input", "keyevent", "3"); time.sleep(3); shot("06-home")
sh("cmd", "statusbar", "expand-notifications"); time.sleep(6); shot("07-notification"); time.sleep(6); shot("08-still-going")
print(sh("dumpsys", "activity", "services", PKG)[:2500], flush=True)
sh("cmd", "statusbar", "collapse"); sh("monkey", "-p", PKG, "-c", "android.intent.category.LAUNCHER", "1"); time.sleep(6); shot("09-back")
sh("pkill", "-INT", "screenrecord"); rec.wait(timeout=60); time.sleep(3); adb("pull", "/sdcard/film.mp4", f"{OUT}/film.mp4")
