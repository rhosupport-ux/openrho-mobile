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
CAP = "tinycap"
sh("setenforce 0"); R = "" 
for card in ("0",):
    def variant(n, r, m, e=False): listen(n, r, m, e)
    CAP = "sh -c 'tinycap $0 -D 0 -d 0 -c 2 -r 48000 -b 16 -T 8'"
    for n, r, m in (("plain44", 44100, None), ("real44", 44100, 1), ("real48", 48000, 1), ("plain16", 16000, None)): variant(n, r, m)
print("HOST MIC ON", subprocess.run(["adb", "emu", "avd", "hostmicon"], capture_output=True, text=True).stdout.strip())
listen("hostmic44", 44100, None, False)
