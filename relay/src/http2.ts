import { connect, type ClientHttp2Session } from "node:http2"

// One connection per origin, kept open as Apple asks, and opened again when it closes.
const open = new Map<string, ClientHttp2Session>()

function session(origin: string): ClientHttp2Session {
  const live = open.get(origin)
  if (live && !live.closed && !live.destroyed) return live
  const next = connect(origin)
  const drop = () => {
    if (open.get(origin) === next) open.delete(origin)
  }
  // Nothing is logged: an error can carry the device token's path.
  next.on("error", drop)
  next.on("close", drop)
  next.on("goaway", drop)
  next.unref()
  open.set(origin, next)
  return next
}

/** A POST over HTTP/2: neither Bun's nor Node's fetch speaks it to APNs. */
export function post(
  url: string,
  init: { method: string; headers: Record<string, string>; body: string; signal: AbortSignal },
): Promise<Response> {
  const { origin, pathname } = new URL(url)
  return new Promise((resolve, reject) => {
    const request = session(origin).request({ ":method": init.method, ":path": pathname, ...init.headers })
    const stop = () => request.destroy(new Error("timed out"))
    init.signal.addEventListener("abort", stop, { once: true })
    let status = 0
    let text = ""
    request.setEncoding("utf8")
    request.on("response", (headers) => (status = Number(headers[":status"])))
    request.on("data", (part: string) => (text += part))
    request.on("error", reject)
    request.on("close", () => {
      init.signal.removeEventListener("abort", stop)
      if (status) resolve(new Response(text || null, { status }))
      else reject(new Error("no answer"))
    })
    request.end(init.body)
  })
}
