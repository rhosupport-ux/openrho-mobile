import { afterAll, beforeAll, describe, expect, spyOn, test } from "bun:test"
import { createServer, type Http2Server } from "node:http2"
import { createServer as createTCPServer, type AddressInfo } from "node:net"
import { post } from "../src/http2"
import type { Env } from "../src/index"
import { Limiter } from "../src/limit"
import { callerKey, EVERYONE, handler, PER_CALLER, PER_SITE, PER_DEVICE, proveSettings } from "../src/serve"

const REF = "0f8fad5b-d9cb-469f-a165-70867728950e"
const BOX = btoa("x".repeat(64))
const ORIGIN = "https://notify.test"

// A stand-in for Apple that speaks only HTTP/2, as Apple does.
let apple: Http2Server
let origin = ""
let answer = { status: 200, body: "" }
let got: { path: string; topic: string; body: string }[] = []
let key = ""

beforeAll(async () => {
  apple = createServer()
  apple.on("stream", (stream, headers) => {
    let body = ""
    stream.setEncoding("utf8")
    stream.on("data", (part) => (body += part))
    stream.on("end", () => {
      got.push({ path: String(headers[":path"]), topic: String(headers["apns-topic"]), body })
      stream.respond({ ":status": answer.status })
      stream.end(answer.body)
    })
  })
  await new Promise<void>((done) => apple.listen(0, "127.0.0.1", done))
  origin = `http://127.0.0.1:${(apple.address() as AddressInfo).port}`
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"])
  const der = Buffer.from(await crypto.subtle.exportKey("pkcs8", pair.privateKey)).toString("base64")
  key = `-----BEGIN PRIVATE KEY-----\n${der}\n-----END PRIVATE KEY-----`
})
afterAll(() => apple.close())

const env = (): Env => ({
  SEAL_KEY: btoa("k".repeat(32)),
  APNS_TOPIC: "ai.rhobear.openrho",
  APNS_TEAM_ID: "TEAM123456",
  APNS_KEY_ID: "KEY1234567",
  APNS_PRIVATE_KEY: key,
  APNS_ORIGIN: origin,
})
const token = (n: number) => n.toString(16).padStart(64, "0")
const call = (path: string, body: unknown, caller = "192.0.2.1") =>
  new Request(ORIGIN + path, { method: "POST", body: JSON.stringify(body), headers: { "x-real-ip": caller } })
const register = async (serve: ReturnType<typeof handler>, n: number, caller?: string) => {
  const response = await serve(call("/v2/register", { token: token(n), environment: "production", ref: REF }, caller))
  return { status: response.status, body: (await response.json()) as { callbackURL?: string } }
}
const path = (url: string) => new URL(url).pathname

describe("our own service", () => {
  test("registers a phone and carries its closed box to Apple over HTTP/2", async () => {
    got = []
    answer = { status: 200, body: "" }
    const serve = handler(env())
    const { body } = await register(serve, 1)
    expect(body.callbackURL).toStartWith(`${ORIGIN}/v2/notify/`)
    expect((await serve(call(path(body.callbackURL!), { box: BOX }))).status).toBe(202)
    expect(got[0]!.path).toBe(`/3/device/${token(1)}`)
    expect(got[0]!.topic).toBe("ai.rhobear.openrho")
    expect(JSON.parse(got[0]!.body)).toEqual({
      aps: { alert: { title: "OpenRho", body: "New activity" }, sound: "default", "mutable-content": 1 },
      opencode: { v: 2, ref: REF, box: BOX },
    })
  })

  test("a message in plain words is refused and never reaches Apple", async () => {
    got = []
    const serve = handler(env())
    const { body } = await register(serve, 2)
    for (const plain of [{ title: "Taxes" }, { body: "hello" }, { box: BOX, title: "Taxes" }])
      expect((await serve(call(path(body.callbackURL!), plain))).status).toBe(400)
    expect(got).toEqual([])
  })

  test("a phone that is gone is told to the computer, so it forgets it", async () => {
    const serve = handler(env())
    const { body } = await register(serve, 3)
    answer = { status: 410, body: JSON.stringify({ reason: "Unregistered" }) }
    expect((await serve(call(path(body.callbackURL!), { box: BOX }))).status).toBe(410)
    answer = { status: 400, body: JSON.stringify({ reason: "BadDeviceToken" }) }
    expect((await serve(call(path(body.callbackURL!), { box: BOX }))).status).toBe(410)
    answer = { status: 200, body: "" }
  })

  test("the old plain routes are not served", async () => {
    const serve = handler(env())
    expect((await serve(call("/v1/register", { token: token(4), environment: "production", ref: REF }))).status).toBe(404)
  })

  test("one phone, one caller and everyone together each have a limit, for a minute", async () => {
    let now = 0
    const serve = handler(env(), () => now)
    for (let i = 0; i < PER_DEVICE.register; i++) expect((await register(serve, 5)).status).toBe(200)
    expect((await register(serve, 5)).status).toBe(429)
    for (let i = PER_DEVICE.register; i < PER_CALLER; i++) await register(serve, 1000 + i)
    expect((await register(serve, 6)).status).toBe(429)
    expect((await register(serve, 6, "192.0.2.2")).status).toBe(200)
    now = 60_000
    expect((await register(serve, 5)).status).toBe(200)
  })

  test("everyone together has a limit, which only real requests count towards", async () => {
    const serve = handler(env(), () => 0)
    const from = (i: number) => `198.51.${i >> 8}.${i & 255}`
    for (const junk of ["/x", "/v2/junk", "/v2/notify/x"])
      for (let i = 0; i < EVERYONE; i++) await serve(call(junk, {}, from(i % 200)))
    for (let i = 0; i < EVERYONE; i++) await serve(call("/v2/register", {}, from(i % 200)))
    const { body } = await register(serve, 1, "192.0.2.1")
    for (let i = 1; i < EVERYONE; i++)
      expect((await register(serve, 10_000 + i, from(1000 + (i % 100)))).status).toBe(200)
    expect((await register(serve, 2, "192.0.2.9")).status).toBe(429)
    expect((await serve(call(path(body.callbackURL!), {}, "192.0.2.9"))).status).not.toBe(429)
  })

  test("junk from a phone's own network never costs that phone its place", async () => {
    const serve = handler(env(), () => 0)
    const { body } = await register(serve, 1, "192.0.2.1")
    for (const junk of ["/x", "/v2/notify/x", "/v2/register"])
      for (let i = 0; i < PER_CALLER * 2; i++) await serve(call(junk, {}, "192.0.2.1"))
    for (let i = 0; i < PER_CALLER; i++) await register(serve, 30_000 + i, "192.0.2.1")
    expect((await register(serve, 2, "192.0.2.1")).status).toBe(429)
    expect((await serve(call(path(body.callbackURL!), { box: BOX }, "192.0.2.1"))).status).toBe(202)
  })

  test("one network cannot use up the messages for everyone, also with many phones it made up", async () => {
    const serve = handler(env(), () => 0)
    const made = []
    for (let i = 0; i < PER_SITE; i++) {
      const caller = `2001:db8:0:${((i % 50) * 256).toString(16)}::1`
      made.push({ caller, to: path((await register(serve, 40_000 + i, caller)).body.callbackURL!) })
    }
    const { body } = await register(serve, 1, "192.0.2.1")
    let passed = 0
    for (let round = 0; round < 12; round++)
      for (const { caller, to } of made) if ((await serve(call(to, "plain", caller))).status === 400) passed++
    expect(passed).toBe(PER_SITE)
    expect((await serve(call(path(body.callbackURL!), { box: BOX }, "192.0.2.1"))).status).toBe(202)
  })

  test("a flood of addresses cannot shut a new caller out", async () => {
    const serve = handler(env(), () => 0)
    for (const junk of ["/x", "/v2/notify/x"])
      for (let i = 0; i < 50_000; i++) await serve(call(junk, {}, `10.${i >> 16}.${(i >> 8) & 255}.${i & 255}`))
    expect((await register(serve, 1, "192.0.2.1")).status).toBe(200)
  })

  test("one home's IPv6 addresses count as one caller", async () => {
    const serve = handler(env(), () => 0)
    for (let i = 0; i < PER_CALLER; i++)
      expect((await register(serve, 2000 + i, `2001:db8:0:7::${i.toString(16)}`)).status).toBe(200)
    expect((await register(serve, 1, "2001:db8::7:a:b:c:d")).status).toBe(429)
    expect((await register(serve, 1, "2001:db8:0:100::1")).status).toBe(200)
  })

  test("a home with 256 networks cannot use up what is there for everyone", async () => {
    const serve = handler(env(), () => 0)
    for (let i = 0; i < EVERYONE; i++) await serve(call("/v2/register", {}, `2001:db8:0:${(i % 50).toString(16)}::1`))
    expect((await register(serve, 1, "192.0.2.1")).status).toBe(200)
  })

  test("one IPv6 /48 has a limit of its own, below the one for everyone", async () => {
    const serve = handler(env(), () => 0)
    let passed = 0
    for (let i = 0; i < EVERYONE; i++) {
      const caller = `2001:db8:0:${((i % 50) * 256).toString(16)}::1`
      if ((await register(serve, 20_000 + i, caller)).status === 200) passed++
    }
    expect(passed).toBe(PER_SITE)
    expect((await register(serve, 1, "2001:db8:1::1")).status).toBe(200)
    expect((await register(serve, 1, "192.0.2.1")).status).toBe(200)
  })

  test("a caller is an IPv4 address or an IPv6 network", () => {
    expect(callerKey("192.0.2.1")).toBe("192.0.2.1")
    expect(callerKey("::ffff:192.0.2.1")).toBe("192.0.2.1")
    expect(callerKey("2001:DB8::1")).toBe("2001:db8:0:0")
    expect(callerKey("2001:db8:1:12ff::1")).toBe("2001:db8:1:1200")
    expect(callerKey("1::")).toBe("1:0:0:0")
    expect(callerKey("::1")).toBe("0:0:0:0")
    expect(callerKey(null)).toBeNull()
    for (const other of ["not:an address", "1.2.3.4, 5.6.7.8", "1.2.3.4 x", "1.2.3.999", "192.0.2.1:5678", "[2001:db8::1]", ""])
      expect(callerKey(other)).toBeNull()
  })

  test("settings that cannot work stop the start", async () => {
    await expect(proveSettings(env())).resolves.toBeUndefined()
    await expect(proveSettings({ ...env(), SEAL_KEY: "short" })).rejects.toThrow()
    await expect(proveSettings({ ...env(), APNS_TOPIC: "" })).rejects.toThrow("APNS_TOPIC is not set")
    await expect(proveSettings({ ...env(), SEAL_KEY_PREVIOUS: btoa("p".repeat(32)) })).resolves.toBeUndefined()
    await expect(proveSettings({ ...env(), SEAL_KEY_PREVIOUS: "short" })).rejects.toThrow("SEAL_KEY_PREVIOUS")
    for (const broken of ["nonsense", key.slice(0, 90), key.replace(/[A-Za-z0-9]{8}/, "AAAAAAAA")])
      await expect(proveSettings({ ...env(), APNS_PRIVATE_KEY: broken })).rejects.toThrow("APNS_PRIVATE_KEY cannot sign")
  })

  test("a flood of new names neither fills the memory nor frees the one that is still asking", async () => {
    const limiter = new Limiter(2, () => 0, 3)
    const ask = async (key: string) => (await limiter.limit({ key })).success
    for (const name of ["a", "b", "c", "a"]) expect(await ask(name)).toBe(true)
    expect(await ask("d")).toBe(true)
    expect(await ask("a")).toBe(false)
    expect((limiter as unknown as { counts: Map<string, number> }).counts.size).toBe(3)
  })

  test("nothing is written to the log, also when Apple cannot be reached", async () => {
    const spies = (["log", "warn", "error", "info"] as const).map((name) => spyOn(console, name))
    const serve = handler({ ...env(), APNS_ORIGIN: "http://127.0.0.1:1" })
    const { body } = await register(serve, 7)
    expect((await serve(call(path(body.callbackURL!), { box: BOX }))).status).toBe(502)
    for (const spy of spies) {
      expect(spy).not.toHaveBeenCalled()
      spy.mockRestore()
    }
  })

  test("a request that takes too long ends", async () => {
    const slow = createServer()
    slow.on("stream", () => {})
    await new Promise<void>((done) => slow.listen(0, "127.0.0.1", done))
    const url = `http://127.0.0.1:${(slow.address() as AddressInfo).port}/x`
    await expect(post(url, { method: "POST", headers: {}, body: "{}", signal: AbortSignal.timeout(50) })).rejects.toThrow()
    slow.close()
  })

  const send = (url: string, ms: number) =>
    post(url, { method: "POST", headers: {}, body: "{}", signal: AbortSignal.timeout(ms) })

  test("without a caller's address nothing is served but the health check", async () => {
    const serve = handler(env())
    for (const caller of ["", "192.0.2.1:5678", "192.0.2.1, 192.0.2.2"]) {
      const response = await serve(call("/v2/register", { token: token(1), environment: "production", ref: REF }, caller))
      expect(response.status).toBe(500)
      expect(await response.json()).toEqual({ error: "caller_unknown" })
    }
    expect((await serve(new Request(`${ORIGIN}/`))).status).toBe(200)
  })

  test("a connection that went silent is replaced, so only the first push is lost", async () => {
    let connections = 0
    const closed: number[] = []
    const silent = createServer()
    silent.on("session", (session) => {
      const number = ++connections
      session.on("close", () => closed.push(number))
    })
    silent.on("stream", (stream) => {
      if (connections === 1) return
      stream.respond({ ":status": 200 })
      stream.end()
    })
    await new Promise<void>((done) => silent.listen(0, "127.0.0.1", done))
    const url = `http://127.0.0.1:${(silent.address() as AddressInfo).port}/x`
    await expect(send(url, 50)).rejects.toThrow()
    for (let i = 0; i < 3; i++) expect((await send(url, 1_000)).status).toBe(200)
    expect(connections).toBe(2)
    expect(closed).toEqual([1])
    silent.close()
  })

  test("a burst on a new connection that takes one request at a time all arrives", async () => {
    const narrow = createServer({ settings: { maxConcurrentStreams: 1 } })
    narrow.on("stream", (stream) => {
      stream.respond({ ":status": 200 })
      stream.end()
    })
    await new Promise<void>((done) => narrow.listen(0, "127.0.0.1", done))
    const url = `http://127.0.0.1:${(narrow.address() as AddressInfo).port}/x`
    const answers = await Promise.all(Array.from({ length: 20 }, () => send(url, 2_000)))
    expect(answers.map((answer) => answer.status)).toEqual(Array(20).fill(200))
    narrow.close()
  })

  // node:http2 cannot say "I looked at none of it" (its 0 means "up to the last one"), so these frames are by hand.
  const frame = (type: number, flags: number, stream: number, body: number[] = []) => {
    const head = Buffer.alloc(9)
    head.writeUIntBE(body.length, 0, 3)
    head[3] = type
    head[4] = flags
    head.writeUInt32BE(stream, 5)
    return Buffer.concat([head, Buffer.from(body)])
  }

  test("what a closing connection never looked at goes again on a new one", async () => {
    let connections = 0
    const server = createTCPServer((socket) => {
      const first = ++connections === 1
      let left = Buffer.alloc(0)
      let skip = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n".length
      socket.on("error", () => {})
      socket.write(frame(4, 0, 0))
      socket.on("data", (part) => {
        left = Buffer.concat([left, part])
        while (left.length >= skip + 9 && left.length >= skip + 9 + left.readUIntBE(skip, 3)) {
          const [size, type, flags, stream] = [left.readUIntBE(skip, 3), left[skip + 3], left[skip + 4]!, left.readUInt32BE(skip + 5)]
          left = left.subarray(skip + 9 + size)
          skip = 0
          if (type === 4 && !(flags & 1)) socket.write(frame(4, 1, 0))
          // GOAWAY with last stream 0, and the connection stays open; the second one answers :status 200.
          if (type === 1) socket.write(first ? frame(7, 0, 0, Array(8).fill(0)) : frame(1, 5, stream, [0x88]))
        }
      })
    })
    await new Promise<void>((done) => server.listen(0, "127.0.0.1", done))
    expect((await send(`http://127.0.0.1:${(server.address() as AddressInfo).port}/x`, 1_000)).status).toBe(200)
    expect(connections).toBe(2)
    server.close()
  })
})
