/**
 * The relay as a small service of our own: index.ts behind Bun, with what Cloudflare gives a Worker (the limiters,
 * HTTP/2 to Apple). Listens on loopback; the web server in front ends HTTPS and names the caller in X-Real-IP.
 * Nothing is stored or logged. The v1 routes are for apps we never shipped, so they are not served.
 */
import worker, { type Env } from "./index"
import { post } from "./http2"
import { Limiter } from "./limit"
import { seal } from "./seal"

export const PER_DEVICE = { register: 10, notify: 20 }
export const PER_CALLER = 120
export const EVERYONE = 6_000

const refuse = (status: number, error: string) =>
  new Response(JSON.stringify({ error }), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  })

/** Who counts as one caller: an IPv4 address, or an IPv6 /64, which is the least one home gets. */
export function callerKey(address: string | null): string {
  if (!address) return "unknown"
  if (!address.includes(":")) return address
  let host: string
  try {
    host = new URL(`http://[${address}]`).hostname.slice(1, -1)
  } catch {
    return "unknown"
  }
  const [head = "", tail] = host.split("::")
  const left = head ? head.split(":") : []
  const right = tail ? tail.split(":") : []
  const groups = tail === undefined ? left : [...left, ...Array<string>(8 - left.length - right.length).fill("0"), ...right]
  if (groups.slice(0, 5).every((group) => group === "0") && groups[5] === "ffff")
    return groups.slice(6).flatMap((group) => [parseInt(group, 16) >> 8, parseInt(group, 16) & 255]).join(".")
  return groups.slice(0, 4).join(":")
}

/** Settings that cannot work stop the start, not the first phone. */
export async function proveSettings(env: Env): Promise<void> {
  for (const name of ["SEAL_KEY", "APNS_TOPIC", "APNS_TEAM_ID", "APNS_KEY_ID", "APNS_PRIVATE_KEY"] as const)
    if (!env[name]) throw new Error(`${name} is not set`)
  await seal(env.SEAL_KEY, "v2", { token: "0".repeat(64), environment: "production", ref: "start" }, 0)
}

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
      const caller = callerKey(request.headers.get("x-real-ip"))
      if (!(await callers.limit({ key: caller })).success) return refuse(429, "rate_limited")
      // Junk never uses up what is there for everyone.
      if (!pathname.startsWith("/v2/")) return refuse(404, "not_found")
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
  await proveSettings(env)
  Bun.serve({
    hostname: process.env.HOST ?? "127.0.0.1",
    port: Number(process.env.PORT ?? 8797),
    maxRequestBodySize: 16 * 1024,
    fetch: handler(env),
    error: () => refuse(500, "unavailable"),
  })
}
