/**
 * The relay as a small service of our own: index.ts behind Bun, with what Cloudflare gives a Worker (the limiters,
 * HTTP/2 to Apple). Listens on loopback; the web server in front ends HTTPS and names the caller in X-Real-IP.
 * Nothing is stored, and no request is logged. The v1 routes are for apps we never shipped, so they are not served.
 */
import { isIP } from "node:net"
import { providerToken } from "./apns"
import worker, { type Env } from "./index"
import { post } from "./http2"
import { Limiter } from "./limit"
import { seal, unseal } from "./seal"

export const PER_DEVICE = { register: 10, notify: 20 }
export const PER_CALLER = 120
/** An IPv6 /48 is 256 callers in one hand. */
export const PER_SITE = 600
export const EVERYONE = 6_000

const refuse = (status: number, error: string) =>
  new Response(JSON.stringify({ error }), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  })

/** Who counts as one caller: an IPv4 address, or an IPv6 /56, which many homes get whole. Only one bare address is one. */
export function callerKey(address: string | null): string | null {
  const version = address ? isIP(address) : 0
  if (!address || !version) return null
  if (version === 4) return address
  let host: string
  try {
    host = new URL(`http://[${address}]`).hostname.slice(1, -1)
  } catch {
    return null
  }
  const [head = "", tail] = host.split("::")
  const left = head ? head.split(":") : []
  const right = tail ? tail.split(":") : []
  const groups = tail === undefined ? left : [...left, ...Array<string>(8 - left.length - right.length).fill("0"), ...right]
  if (groups.slice(0, 5).every((group) => group === "0") && groups[5] === "ffff")
    return groups.slice(6).flatMap((group) => [parseInt(group, 16) >> 8, parseInt(group, 16) & 255]).join(".")
  return [...groups.slice(0, 3), (parseInt(groups[3]!, 16) & 0xff00).toString(16)].join(":")
}

/** Settings that cannot work stop the start, not the first phone. */
export async function proveSettings(env: Env): Promise<void> {
  for (const name of ["SEAL_KEY", "APNS_TOPIC", "APNS_TEAM_ID", "APNS_KEY_ID", "APNS_PRIVATE_KEY"] as const)
    if (!env[name]) throw new Error(`${name} is not set`)
  const sealed = await seal(env.SEAL_KEY, "v2", { token: "0".repeat(64), environment: "production", ref: "start" }, 1)
  if (!(await unseal(env.SEAL_KEY, env.SEAL_KEY_PREVIOUS, "v2", sealed, 0)).ok) throw new Error("SEAL_KEY cannot open what it sealed")
  await providerToken(env, Date.now()).catch(() => {
    throw new Error("APNS_PRIVATE_KEY cannot sign")
  })
}

export function handler(env: Env, now: () => number = Date.now) {
  const devices = { register: new Limiter(PER_DEVICE.register, now), notify: new Limiter(PER_DEVICE.notify, now) }
  const callers = new Limiter(PER_CALLER, now)
  const sites = new Limiter(PER_SITE, now)
  const everyone = new Limiter(EVERYONE, now)
  // index.ts asks this only once a registration is valid or a sealed address has opened. So junk is answered and counts
  // for nobody, and registrations never use up what is there for messages.
  const real = (kind: keyof typeof devices, caller: string) => ({
    limit: async ({ key }: { key: string }) => {
      const site = caller.includes(":") ? caller.split(":").slice(0, 3).join(":") : caller
      const success =
        (await devices[kind].limit({ key })).success &&
        (await callers.limit({ key: `${kind} ${caller}` })).success &&
        (await sites.limit({ key: `${kind} ${site}` })).success &&
        (await everyone.limit({ key: kind })).success
      return { success }
    },
  })
  let told = false
  return async (request: Request): Promise<Response> => {
    const path = new URL(request.url).pathname
    if (path.startsWith("/v1/")) return refuse(404, "not_found")
    const caller = callerKey(request.headers.get("x-real-ip"))
    // A web server that names no caller would put everybody into one limit. Say so on the first request instead.
    if (!caller && path.startsWith("/v2/")) {
      if (!told) console.error("X-Real-IP does not name the caller: the web server in front must set it (README.md)")
      told = true
      return refuse(500, "caller_unknown")
    }
    return worker.fetch(request, {
      APNS_FETCH: post,
      ...env,
      REGISTER_LIMITER: real("register", caller ?? ""),
      NOTIFY_LIMITER: real("notify", caller ?? ""),
    })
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
