// Stands in for OpenRho on the computer: a page, live events, an upload, a WebSocket.
Bun.serve({ port: 3897, hostname: "127.0.0.1", idleTimeout: 120, maxRequestBodySize: 1 << 28,
  async fetch(req, server) {
    const url = new URL(req.url)
    if (url.pathname === "/ws") return server.upgrade(req) ? undefined : new Response("no", { status: 400 })
    if (url.pathname === "/events") return new Response(new ReadableStream({ async start(c) {
      for (let i = 0; i < 5; i++) { c.enqueue(new TextEncoder().encode(`data: ${i}\n\n`)); await Bun.sleep(400) }
      c.close() } }), { headers: { "content-type": "text/event-stream" } })
    if (url.pathname === "/upload") { const b = await req.arrayBuffer(); return Response.json({ bytes: b.byteLength, sha: new Bun.CryptoHasher("sha256").update(b).digest("hex"), auth: req.headers.get("authorization") }) }
    if (url.pathname === "/big") return new Response(new Uint8Array(20 << 20).fill(7))
    if (url.pathname === "/away") return new Response(null, { status: 302, headers: { location: "/hello" } })
    return new Response("hello from the computer", { headers: { "content-type": "text/plain" } })
  },
  websocket: { message(ws, m) { ws.send(m) } } })
