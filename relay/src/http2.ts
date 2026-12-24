import { connect, constants, type ClientHttp2Session } from "node:http2"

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

type Init = { method: string; headers: Record<string, string>; body: string; signal: AbortSignal }

// The server did not look at the request, so sending it again cannot send it twice.
const refused = (error: unknown) =>
  constants.NGHTTP2_REFUSED_STREAM === (error as { refused?: number } | undefined)?.refused

/**
 * A POST over HTTP/2: neither Bun's nor Node's fetch speaks it to APNs. A new connection to Apple takes one request
 * at a time, which it says only after the first ones left; those it refuses go once more, now in line.
 */
export function post(url: string, init: Init): Promise<Response> {
  return once(url, init).catch((error) => {
    if (refused(error) && !init.signal.aborted) return once(url, init)
    throw error
  })
}

function once(url: string, init: Init): Promise<Response> {
  const { origin, pathname } = new URL(url)
  return new Promise((resolve, reject) => {
    const used = session(origin)
    const request = used.request({ ":method": init.method, ":path": pathname, ...init.headers })
    const stop = () => {
      // The whole connection may have gone silent, which nothing else tells: the next request opens a new one.
      if (open.get(origin) === used) open.delete(origin)
      used.close()
      request.destroy(new Error("timed out"))
    }
    const fail = (error: Error) => reject(Object.assign(error, { refused: request.rstCode }))
    init.signal.addEventListener("abort", stop, { once: true })
    let status = 0
    let text = ""
    request.setEncoding("utf8")
    request.on("response", (headers) => (status = Number(headers[":status"])))
    request.on("data", (part: string) => (text += part))
    request.on("error", fail)
    request.on("close", () => {
      init.signal.removeEventListener("abort", stop)
      if (status) resolve(new Response(text || null, { status }))
      else fail(new Error("no answer"))
    })
    request.end(init.body)
  })
}
