import array, math, os, subprocess, sys, threading, time, wave
sys.path.insert(0, "."); import grpc, emulator_controller_pb2 as pb, emulator_controller_pb2_grpc as rpc
stub = rpc.EmulatorControllerStub(grpc.insecure_channel("localhost:8554"))
def sh(c): r = subprocess.run(["adb", "shell", c], capture_output=True, text=True); return (r.stdout + r.stderr).strip()
def tone(rate, hz, seconds): return array.array("h", [int(20000 * math.sin(2 * math.pi * hz * i / rate)) for i in range(rate * seconds)]).tobytes()
def inject(rate, mode, seconds=6):
    f = pb.AudioFormat(samplingRate=rate, channels=pb.AudioFormat.Mono, format=pb.AudioFormat.AUD_FMT_S16)
    if mode is not None: f.mode = mode
    pcm, size = tone(rate, 440, seconds), rate // 50 * 2
    def go():
        t = time.time()
        for i in range(0, len(pcm), size):
            yield pb.AudioPacket(format=f, timestamp=int(time.time() * 1e6), audio=pcm[i:i + size]); time.sleep(max(0, t + (i // size + 1) * 0.02 - time.time()))
    t = time.time()
    try: stub.injectAudio(go(), timeout=30); return f"took {time.time() - t:.1f} s"
    except grpc.RpcError as e: return f"{e.code()} {e.details()}"
def listen(name, rate, mode, early):
    out = {}
    talk = threading.Thread(target=lambda: out.update(r=inject(rate, mode)))
    rec = subprocess.Popen(["adb", "shell", f"timeout 12 {CAP} /data/local/tmp/{name}.wav"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    time.sleep(0 if early else 2); talk.start(); talk.join(); rec.wait(20)
    subprocess.run(["adb", "pull", f"/data/local/tmp/{name}.wav", "."], capture_output=True)
    try:
        d = open(name + ".wav", "rb").read()[44:]; a = array.array("h"); a.frombytes(d[:len(d) // 2 * 2]); peak = max(map(abs, a), default=0)
    except OSError as e: a, peak = [], e
    print("MIC", FLAG, name, "samples", len(a), "loudest", peak, "|", out.get("r"), "|", (rec.stdout.read() or "").strip()[-160:].replace("\n", " "), flush=True)
FLAG = sys.argv[1]
subprocess.run(["adb", "root"]); time.sleep(4); subprocess.run(["adb", "wait-for-device"])
print("TOOLS", sh("which tinycap; cat /proc/asound/cards /proc/asound/pcm; getenforce; dumpsys audio | grep -i 'mic mute'"))
sh("setenforce 0")
def card(name, ch, rate, inj, mode=None):
    global CAP
    CAP = f"sh -c 'tinycap $0 -D 0 -d 0 -c {ch} -r {rate} -b 16 -T 8'"; listen(name, inj, mode, False)
def app(name, source, rate, inj, mode=None, first=False, ear=False, play=False):
    """The way an app records: through Android's sound layer."""
    out, hear = {}, stub.streamAudio(pb.AudioFormat(samplingRate=44100, channels=pb.AudioFormat.Mono, format=pb.AudioFormat.AUD_FMT_S16)) if ear else None
    if hear: threading.Thread(target=lambda: [None for _ in quiet(hear)], daemon=True).start()
    talk = threading.Thread(target=lambda: out.update(r=inject(inj, mode, 8)))
    if first: talk.start(); time.sleep(1)
    rec = subprocess.Popen(["adb", "shell", f"su 2000 sh -c 'CLASSPATH=/data/local/tmp/rec.jar app_process / Rec {source} {rate} 10' 2>&1"], stdout=subprocess.PIPE, text=True)
    if not first: time.sleep(3); talk.start()
    talk.join(); text = rec.communicate(timeout=30)[0].strip().replace("\n", " ")[-300:]
    if hear: hear.cancel()
    hal = [l.strip() for l in sh("dumpsys media.audio_flinger | grep -A4 'name AudioIn' | grep -E 'Sample rate|name AudioIn'").splitlines()][:4]
    print("APP", FLAG, name, "|", text, "|", out.get("r"), "|", hal, flush=True)
def quiet(it):
    try:
        for x in it: yield x
    except grpc.RpcError: pass
app("voice24-in44", 7, 24000, 44100)
app("mic48-in44", 1, 48000, 44100)
app("voice24-in44-again", 7, 24000, 44100)
app("voice24-in32", 7, 24000, 32000)
app("voice24-in16", 7, 24000, 16000)
app("voice24-in48-real", 7, 24000, 48000, 1)
app("voice48-in48", 7, 48000, 48000)
app("voice24-talk-first", 7, 24000, 44100, None, True)
app("voice24-ear", 7, 24000, 44100, None, False, True)
card("card-1ch-32000", 1, 32000, 44100)
card("card-2ch-48000", 2, 48000, 44100)
card("card-1ch-48000", 1, 48000, 44100)
print("HAL", sh("getprop | grep -iE 'audio|ranchu.*mic|hw.mic'")[:1500], flush=True)
print("LOG", sh("logcat -d | grep -iE 'audio.*hal|pcm|tinyalsa|mic' | tail -40")[:6000], flush=True)
