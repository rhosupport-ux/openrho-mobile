// A rehearsal without any address: this answers the sign-in and says that the one computer is away.
import http from "node:http"
const key = process.env.STORE_PASSWORD, id = "00000000-0000-4000-8000-000000000001", machine = { id, name: "Studio PC", os: "linux", online: false, away: "switched_off" }
http.createServer(async (q, a) => {
  let body = ""; for await (const part of q) body += part
  const say = (status, value) => { console.log(q.method, q.url.split("?")[0], status); a.writeHead(status, { "content-type": "application/json" }).end(JSON.stringify(value)) }
  const at = `${q.method} ${q.url.split("?")[0]}`
  if (at === "GET /v1/auth/rhobear/options") return say(200, { enabled: true, methods: ["email"] })
  if (at === "POST /v1/auth/rhobear/start") return say(200, { handoff: "walk", secret: "walk-secret" })
  if (at === "POST /v1/auth/rhobear/finish") return JSON.parse(body || "{}").code === key.slice(-24) ? say(200, { accessToken: `phone-${key}`, email: "ann@example.com", signedInWith: "email" }) : say(400, { error: "invalid_code" })
  if (q.headers.authorization !== `Bearer phone-${key}`) return say(401, { error: "unauthorized" })
  if (at === "GET /walk/link") return a.end(process.env.DRY_LINK)
  if (at === "POST /walk/step") return say(200, { ok: true })
  if (at === "GET /v1/machines") return say(200, { machines: [machine] })
  if (at === `GET /v1/machines/${id}`) return say(200, { machine })
  if (q.url.startsWith(`/v1/machines/${id}/c/`)) return say(503, { error: "machine_offline" })
  say(404, { error: "not_found" })
}).listen(8262, "127.0.0.1", () => console.log("rehearsal"))
