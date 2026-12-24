"""The phone's room: what it plays is written down, and what is said goes into its microphone, through the emulator's own channel."""
import array, os, subprocess, sys, threading, time, wave
sys.path.insert(0, os.environ.get("ROOM_PROTO", "proto"))
import grpc, emulator_controller_pb2 as pb, emulator_controller_pb2_grpc as rpc

RATE = 44100
stub = rpc.EmulatorControllerStub(grpc.insecure_channel("localhost:8554"))
FORMAT = pb.AudioFormat(samplingRate=RATE, channels=pb.AudioFormat.Mono, format=pb.AudioFormat.AUD_FMT_S16)

class Track:
    """Sound where it happened: the channel is quiet while the phone is, so each piece is put at its own time."""
    def __init__(self): self.start, self.pcm, self.lock = time.time(), bytearray(), threading.Lock()
    def add(self, data):
        with self.lock:
            now = max(0, int((time.time() - self.start) * RATE) * 2 - len(data))
            if now - len(self.pcm) > RATE // 2: self.pcm += bytes(now - len(self.pcm))
            self.pcm += data
    def save(self, path):
        with self.lock, wave.open(path, "wb") as w: w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE); w.writeframes(bytes(self.pcm) or bytes(RATE))
        a = array.array("h"); a.frombytes(bytes(self.pcm)); loud = [i for i in range(0, len(a), RATE // 2) if max(map(abs, a[i:i + RATE // 2]), default=0) > 600]
        print("ROOM", os.path.basename(path), f"{len(a) / RATE:.0f} s, loud in {len(loud) / 2:.1f} s, first at {loud[0] / RATE if loud else -1:.1f} s, loudest {max(map(abs, a), default=0)}", flush=True)

class Room:
    def __init__(self):
        self.phone, self.mic, self.call = Track(), Track(), None
        if not os.environ.get("ROOM_DEAF"): self.call = stub.streamAudio(FORMAT); threading.Thread(target=self.listen, daemon=True).start()
    def listen(self):
        try:
            for p in self.call: self.phone.add(p.audio)
        except grpc.RpcError as e:
            if e.code() != grpc.StatusCode.CANCELLED: print("ROOM cannot hear", e.code(), e.details(), flush=True)
    def say(self, wav):
        pcm = subprocess.run(["ffmpeg", "-v", "error", "-i", wav, "-ac", "1", "-ar", str(RATE), "-f", "s16le", "-"], capture_output=True, check=True).stdout + bytes(RATE)
        def pieces():
            t, size = time.time(), RATE // 50 * 2
            for i in range(0, len(pcm), size):
                self.mic.add(pcm[i:i + size]); yield pb.AudioPacket(format=FORMAT, timestamp=int(time.time() * 1e6), audio=pcm[i:i + size])
                time.sleep(max(0, t + (i // size + 1) * 0.02 - time.time()))
        try: stub.injectAudio(pieces(), timeout=60)
        except grpc.RpcError as e: print("ROOM cannot speak", e.code(), e.details(), flush=True)
    def end(self, phone, mic):
        if self.call: self.call.cancel()
        time.sleep(0.5); self.phone.save(phone); self.mic.save(mic)
