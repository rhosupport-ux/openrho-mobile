/**
 * The relay as a small service of our own: index.ts behind Bun, with what Cloudflare gives a Worker (the limiters,
 * HTTP/2 to Apple). Listens on loopback; the web server in front ends HTTPS and names the caller in X-Real-IP.
 * Nothing is stored or logged. The v1 routes are for apps we never shipped, so they are not served.
 */
import worker, { type Env } from "./index"
import { post } from "./http2"
import { Limiter } from "./limit"

export const PER_DEVICE = { register: 10, notify: 20 }
export const PER_CALLER = 120
export const EVERYONE = 6_000

const refuse = (status: number, error: string) =>
  new Response(JSON.stringify({ error }), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  })

export function handler(env: Env, now: () => number = Date.now) {
  const callers = new Limiter(PER_CALLER, now)
  const everyone = new Limiter(EVERYONE, now)
  const full: Env = {
    APNS_FETCH: post,
    ...env,
    REGISTER_LIMITER: new Limiter(PER_DEVICE.register, now),
    NOTIFY_LIMITER: new Limiter(PER_DEVICE.notify, now),
  }
  return async (request: Request): Promise<Response> => {
    const { pathname } = new URL(request.url)
    if (pathname.startsWith("/v1/")) return refuse(404, "not_found")
    if (pathname !== "/") {
      const caller = request.headers.get("x-real-ip") ?? "unknown"
      if (!(await callers.limit({ key: caller })).success) return refuse(429, "rate_limited")
      if (!(await everyone.limit({ key: "all" })).success) return refuse(429, "rate_limited")
    }
    return worker.fetch(request, full)
  }
}

declare global {
  interface ImportMeta {
    path: string
  }
}

declare const Bun: {
  main: string
  serve(options: {
    hostname: string
    port: number
    maxRequestBodySize: number
    fetch: (request: Request) => Promise<Response>
    error: () => Response
  }): unknown
}

if (Bun.main === import.meta.path) {
  const env = process.env as unknown as Env
  for (const name of ["SEAL_KEY", "APNS_TOPIC", "APNS_TEAM_ID", "APNS_KEY_ID", "APNS_PRIVATE_KEY"] as const)
    if (!env[name]) throw new Error(`${name} is not set`)
  Bun.serve({
    hostname: process.env.HOST ?? "127.0.0.1",
    port: Number(process.env.PORT ?? 8797),
    maxRequestBodySize: 16 * 1024,
    fetch: handler(env),
    error: () => refuse(500, "unavailable"),
  })
}
