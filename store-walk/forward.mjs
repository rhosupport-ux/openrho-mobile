// On the phone's machine: every connection to 127.0.0.1:8262 goes through one locked WebSocket to the run's throwaway address. Live streams pass.
import crypto from "node:crypto"; import http from "node:http"; import https from "node:https"; import net from "node:net"; import dns from "node:dns/promises"
const to = new URL(process.env.WALK_ACCOUNT_URL.trim()), key = process.env.WALK_ACCOUNT_KEY.trim(), port = Number(process.env.PORT ?? 8262)
for (let n = 0; n < 60; n++) { if (net.isIP(to.hostname) || to.hostname === "localhost" || await dns.resolve4(to.hostname).catch(() => null)) break; await new Promise((r) => setTimeout(r, 5000)) }
const frame = (op, data) => {
  const n = data.length, mask = crypto.randomBytes(4), head = n < 126 ? Buffer.from([0x80 | op, 0x80 | n]) : n < 65536 ? Buffer.from([0x80 | op, 0xfe, n >> 8, n & 255]) : Buffer.alloc(10)
  if (n >= 65536) { head[0] = 0x80 | op; head[1] = 0xff; head.writeBigUInt64BE(BigInt(n), 2) }
  const body = Buffer.from(data); for (let i = 0; i < n; i++) body[i] ^= mask[i & 3]
  return Buffer.concat([head, mask, body])
}
net.createServer((phone) => {
  phone.pause(); phone.setNoDelay(true)
  const q = (to.protocol === "https:" ? https : http).request({ hostname: to.hostname, port: to.port || undefined, path: "/", agent: false,
    headers: { host: to.host, connection: "Upgrade", upgrade: "websocket", "sec-websocket-version": "13", "sec-websocket-key": crypto.randomBytes(16).toString("base64"), "x-walk": key } })
  const end = (why) => { if (why) console.log("forward", why); phone.destroy(); q.destroy() }
  q.on("response", (r) => end("door says " + r.statusCode)); q.on("error", (e) => end(e.code)); phone.on("error", () => end())
  q.on("upgrade", (_, door, first) => {
    let rest = Buffer.alloc(0)
    const read = (d) => {
      rest = Buffer.concat([rest, d])
      for (;;) {
        if (rest.length < 2) return
        let n = rest[1] & 127, at = 2
        if (n === 126) { if (rest.length < 4) return; n = rest.readUInt16BE(2); at = 4 } else if (n === 127) { if (rest.length < 10) return; n = Number(rest.readBigUInt64BE(2)); at = 10 }
        if (rest.length < at + n) return
        const op = rest[0] & 15, data = rest.subarray(at, at + n); rest = rest.subarray(at + n)
        if (op < 3) phone.write(data); else if (op === 8) return phone.end(); else if (op === 9) door.write(frame(10, data))
      }
    }
    door.setNoDelay(true); door.on("data", read); if (first.length) read(first)
    phone.on("data", (d) => door.write(frame(2, d))); phone.on("close", () => door.destroy())
    door.on("error", () => phone.destroy()); door.on("close", () => phone.end()); phone.resume()
  })
  q.end()
}).listen(port, "127.0.0.1", () => console.log("forwarding", port))
