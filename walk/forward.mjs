// On the phone's machine: 127.0.0.1:8262 goes to the run's throwaway address, with the run's key. Streams both ways.
import http from "node:http"; import https from "node:https"
const to = new URL(process.env.WALK_ACCOUNT_URL.trim()), key = process.env.WALK_ACCOUNT_KEY.trim(), port = Number(process.env.PORT ?? 8262)
const lib = to.protocol === "https:" ? https : http, agent = new lib.Agent({ keepAlive: true })
http.createServer((q, a) => {
  const out = lib.request({ agent, protocol: to.protocol, hostname: to.hostname, port: to.port || undefined, method: q.method, path: q.url, headers: { ...q.headers, host: to.host, "x-walk": key, "accept-encoding": "identity" } }, (r) => {
    a.writeHead(r.statusCode, r.headers); a.flushHeaders(); r.pipe(a); r.on("error", () => a.destroy())
  })
  out.on("error", (e) => { console.log("forward", e.code); a.headersSent ? a.destroy() : a.writeHead(502).end() })
  a.on("close", () => out.destroy()); q.pipe(out)
}).listen(port, "127.0.0.1", () => console.log("forwarding", port))
