"""A real call on the emulator, filmed with its sound: three turns, one cut-in, then the call going on behind another app."""
import threading
from phone import *

def sound(name):
    """Records what the phone plays and what is said to it, from now on."""
    return [(d, subprocess.Popen(["parec", "-d", d + ".monitor", "--file-format=wav", f"{OUT}/{name}-{d}.wav"])) for d in ("dummy", "mic")]
def said(name):
    print("SAID", name, flush=True); subprocess.run(["paplay", "-d", "mic", f"store-walk/said/{name}.wav"], timeout=30)
def end_film(p, recs, name):
    sh("pkill", "-INT", "screenrecord"); keep(p, name)
    for _, r in recs: r.terminate(); r.wait()
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", f"{OUT}/{name}.mp4", "-i", f"{OUT}/{name}-dummy.wav", "-i", f"{OUT}/{name}-mic.wav",
        "-filter_complex", "[1:a][2:a]amix=inputs=2:normalize=0[a]", "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "aac", "-b:a", "128k", f"{OUT}/{name}-sound.mp4"])
def watch(tag, seconds, every=4):
    for i in range(seconds // every): shot(f"{tag}-{i}"); time.sleep(max(0, every - 1.5))

start(); tap("Show me"); tap("Maker")
for _ in range(5): tap("Next"); time.sleep(1)
tap("Next"); tap("Connect my computer"); code()
tap("Scan the code on my computer"); maybe("While using the app", 8)
for _ in range(20):
    time.sleep(2)
    if find("Message"): break
say("chat"); maybe("Open sessions", 4); say("chats"); maybe("total miles", 4, exact=False) or back(); time.sleep(3); say("before-call")

f, r = film("call", 170), sound("call")
time.sleep(2); tap("Talk"); say("call-0"); maybe("While using the app", 6); maybe("Allow", 6); time.sleep(2); say("call-1"); maybe("Start Call", 2)
for _ in range(15):
    if not find("Connecting", exact=False): break
    time.sleep(2)
else: say("call-never-connected"); sys.exit("The call never connected")
print(subprocess.run("pactl list short source-outputs; pactl list short sink-inputs", shell=True, capture_output=True, text=True).stdout, flush=True)
said("hello"); watch("turn-1", 20)
said("tell"); watch("turn-2", 8); said("cut"); watch("turn-3", 20)
say("call-later"); end_film(f, r, "call")

f, r = film("behind", 100), sound("behind")
time.sleep(1); sh("input", "keyevent", "3"); time.sleep(3); shot("behind-home"); sh("cmd", "statusbar", "expand-notifications"); time.sleep(2); say("behind-notice")
said("where"); watch("behind-turn", 12); sh("cmd", "statusbar", "collapse"); time.sleep(1); shot("behind-home-2")
sh("am", "start", "-n", os.environ["STORE_ACTIVITY"]); time.sleep(4); say("back-in"); said("bye"); watch("last", 8)
maybe("End Call", 4) or maybe("End", 4) or maybe("Hang", 3, exact=False); time.sleep(3); say("ended"); end_film(f, r, "behind")
