#include <metal_stdlib>
using namespace metal;

/// The Rho orb, OpenRho's own look: a glass sphere on the midnight ground,
/// a waveform ring both voices draw (the agent's arc on top, yours below),
/// and a signal layer for the call's phase. One fragment per pixel; the
/// sim (`RhoOrbSim`) hands over one `RhoOrbUniforms` plus the newest 64
/// trace steps per voice, newest first (x user, y agent).
struct RhoOrbUniforms {
  float4 view;       // centre (px), pixels per point, anti-alias width (pt)
  float4 body;       // radius (pt), breath, dim, Reduce Motion
  float4 clock;      // time, thinking sweep, connecting arc, confirm clock
  float4 levels;     // user level, agent level, user glow, agent glow
  float4 weightsA;   // sleep, connecting, thinking, confirming
  float4 weightsB;   // listening, speaking, muted, tool accent (0/1/2)
  float4 tintTop;    // body tint top, tool pulse
  float4 tintBottom; // body tint bottom
  float4 agentColor; // the agent's arc
  float4 userColor;  // your arc
  float4 ring;       // radius share, wave reach (pt), ring width (pt), bin count
  float4 glow;       // strength, reach (pt), shadow drop (pt), unused
  float4 clipRect;   // the glass a grown orb feathers into (px)
  float4 clipShape;  // corner, feather (px; corner -1 none), bottom, bottom fade
};

static inline float rhoCoverage(float d, float aa) { return clamp(0.5 - d / max(aa, 1e-4), 0.0, 1.0); }

static inline void rhoComposite(thread float4 &dst, float3 rgb, float alpha) {
  float a = clamp(alpha, 0.0, 1.0);
  dst = float4(dst.rgb * (1.0 - a) + rgb * a, dst.a * (1.0 - a) + a);
}

static float rhoBox(float2 p, float4 box, float corner) {
  float2 hs = 0.5 * (box.zw - box.xy);
  float r = min(corner, min(hs.x, hs.y));
  float2 q = abs(p - 0.5 * (box.xy + box.zw)) - hs + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

/// The trace under an angle of the ring: bins run newest at the arc's
/// trailing end so fresh syllables land at the same side on both arcs.
static float rhoTrace(const device float2 *traces, float share, int bins, bool agent) {
  int i = clamp(int(share * float(bins)), 0, bins - 1);
  float2 s = traces[i];
  return agent ? s.y : s.x;
}

fragment float4 rhoOrbFragment(float4 position [[position]],
                               constant RhoOrbUniforms &u [[buffer(0)]],
                               const device float2 *traces [[buffer(1)]]) {
  float ppp = u.view.z, aa = u.view.w;
  float2 pt = (position.xy - u.view.xy) / ppp;   // point space, y down
  float radius = max(u.body.x, 1.0);
  float r = length(pt);
  float bleed = 12.0;
  float shadowDrop = u.glow.z;
  float2 shPt = pt - float2(0.0, shadowDrop);
  if (r > radius + bleed && length(shPt) > radius + bleed) return float4(0.0);

  float4 res = float4(0.0);
  float dim = u.body.z;
  float muted = clamp(u.weightsB.z, 0.0, 1.0);

  // The drop shadow under the disc.
  float shD = length(shPt) - radius;
  if (shD < bleed) {
    float fall = clamp(1.0 - shD / bleed, 0.0, 1.0);
    res.a = 0.38 * fall * fall * dim;
  }

  float shape = rhoCoverage(r - radius, aa);
  if (shape > 0.0) {
    // The glass sphere: midnight tint, a key light upper-left, a fresnel rim.
    float rho = min(r / radius, 1.0);
    float nz = sqrt(max(1.0 - rho * rho, 0.0));
    float3 n = float3(pt / radius, nz);
    float3 base = mix(u.tintBottom.rgb, u.tintTop.rgb, clamp(n.y * 0.5 + 0.5, 0.0, 1.0));
    float3 L = normalize(float3(-0.55, -0.75, 0.35));
    float diffuse = max(dot(n, L), 0.0);
    float3 h = normalize(L + float3(0.0, 0.0, 1.0));
    float spec = pow(max(dot(n, h), 0.0), 42.0);
    float fres = pow(1.0 - nz, 2.2);
    float voiceGlow = clamp(u.levels.z + u.levels.w, 0.0, 1.5);
    float3 rimColor = mix(u.userColor.rgb, u.agentColor.rgb, u.levels.w / max(u.levels.z + u.levels.w, 1e-3));
    rimColor = mix(rimColor, float3(0.45, 0.46, 0.52), 0.85 * muted);
    float3 body = base * (0.55 + 0.45 * diffuse) + spec * float3(0.9) * 0.35 + fres * rimColor * (0.22 + 0.30 * voiceGlow);
    rhoComposite(res, body, 0.94 * shape * dim);

    // The glow the voices light inside the glass.
    float glowStrength = u.glow.x, glowReach = max(u.glow.y, 1.0);
    if (glowStrength > 0.004 && r < glowReach) {
      float gt = r / glowReach;
      float3 glowMid = mix(u.tintTop.rgb, u.agentColor.rgb, 0.35 + 0.3 * clamp(u.levels.w, 0.0, 1.0));
      rhoComposite(res, glowMid, glowStrength * (1.0 - gt) * (1.0 - gt) * shape * dim);
    }

    // The waveform ring: the agent's arc over the top, yours below, each
    // stepping out with its trace.
    float ringR = radius * u.ring.x;
    float reach = u.ring.y, ringW = u.ring.z;
    int bins = int(u.ring.w);
    float theta = atan2(pt.y, pt.x);             // y down: top half is negative
    float gap = 0.16;
    bool top = theta < 0.0;
    float start = top ? (-M_PI_F + gap) : gap;
    float span = M_PI_F - 2.0 * gap;
    float arcShare = (theta - start) / span;
    if (arcShare >= 0.0 && arcShare <= 1.0) {
      float v = rhoTrace(traces, arcShare, bins, top);
      float level = top ? u.levels.y : u.levels.x;
      float arcColor_gate = top ? 1.0 : (1.0 - muted);
      float3 arcColor = top ? u.agentColor.rgb : mix(u.userColor.rgb, float3(0.45, 0.46, 0.52), 0.85 * muted);
      float wave = v * reach * 22.0;
      float band = ringR + wave * 0.5;
      float w = ringW * (0.55 + 0.9 * v);
      float d = abs(r - band) - w * 0.5;
      float lit = rhoCoverage(d, aa) * arcColor_gate * dim;
      float presence = 0.16 + 0.84 * clamp(v * 2.2 + level * 0.5, 0.0, 1.0);
      if (lit > 0.0) rhoComposite(res, arcColor, lit * presence * 0.85);
    }

    // The phase's signal on the ring.
    float connect = u.weightsA.y, think = u.weightsA.z, confirm = u.weightsA.w;
    if (connect > 1e-3) {
      // A winding arc, brightest at its head.
      float head = -M_PI_F / 2.0 - u.clock.z;    // runs clockwise from 12 o'clock
      float behind = fmod(head - theta + 4.0 * M_PI_F, 2.0 * M_PI_F);
      float arcLen = 1.9;
      float on = rhoCoverage(behind - arcLen, 0.08) * step(0.02, behind);
      float headGlow = exp(-behind * 2.6);
      float a = (0.25 * on + 0.75 * on * headGlow) * connect;
      float d = abs(r - ringR) - ringW * 0.5;
      rhoComposite(res, mix(u.agentColor.rgb, float3(1.0), 0.4 * headGlow), a * rhoCoverage(d, aa) * dim);
    }
    if (think > 1e-3) {
      // A slow sweep, plus the running tool's accent.
      float sweep = pow(0.5 + 0.5 * cos(theta + u.clock.y), 6.0);
      float d = abs(r - ringR) - ringW * 0.6;
      rhoComposite(res, u.agentColor.rgb, sweep * think * 0.5 * rhoCoverage(d, aa) * dim);
      int accent = int(u.weightsB.w + 0.5);
      if (accent == 1) {
        // Scan: a band crossing the sphere.
        float bandY = radius * 0.55 * sin(u.clock.y * 0.8);
        float bd = abs(pt.y - bandY) - 1.3;
        rhoComposite(res, mix(u.agentColor.rgb, float3(1.0), 0.3), think * 0.28 * rhoCoverage(bd, aa) * shape * dim);
      } else if (accent == 2) {
        // Sparks: three motes chasing the ring.
        for (int k = 0; k < 3; k++) {
          float phi = -u.clock.y * 1.4 + float(k) * 2.0 * M_PI_F / 3.0;
          float2 sp = float2(cos(phi), sin(phi)) * ringR;
          float sd = length(pt - sp) - (1.4 + 0.5 * sin(u.clock.x * 6.0 + float(k) * 2.1));
          rhoComposite(res, mix(u.agentColor.rgb, float3(1.0), 0.55), think * 0.8 * rhoCoverage(sd, aa) * dim);
        }
      }
    }
    if (confirm > 1e-3) {
      // A slow double beat on the ring while a request waits.
      float pulse = pow(0.5 + 0.5 * sin(u.clock.w * 5.6549), 2.0);
      float d = abs(r - ringR) - (ringW * 0.5 + pulse * 1.2);
      rhoComposite(res, mix(u.agentColor.rgb, float3(1.0), 0.25), confirm * pulse * 0.55 * rhoCoverage(d, aa) * dim);
    }
    float toolPulse = u.tintTop.w;
    if (toolPulse > 1e-3) {
      // A new tool flashes one ring outward.
      float pr = radius * (0.88 + 0.30 * (1.0 - toolPulse));
      float d = abs(r - pr) - 0.9;
      rhoComposite(res, u.agentColor.rgb, toolPulse * 0.6 * rhoCoverage(d, aa) * dim);
    }
  }

  // A grown orb feathers into the glass around it and fades above its bottom.
  if (u.clipShape.x >= 0.0) {
    float inside = -rhoBox(position.xy, u.clipRect, u.clipShape.x);
    res *= clamp(inside / max(u.clipShape.y, 1e-3), 0.0, 1.0);
  }
  res *= clamp((u.clipShape.z - position.y) / max(u.clipShape.w, 1e-3), 0.0, 1.0);

  float alpha = clamp(res.a, 0.0, 1.0);
  if (alpha <= 1e-4) return float4(0.0);
  // A whisper of dither, in premultiplied space.
  float2 px = floor(position.xy);
  float n1 = fract(45.1131 * fract(px.x * 0.05871 + px.y * 0.00493));
  float n2 = fract(45.1131 * fract((px.x + 13.0) * 0.05871 + (px.y + 29.0) * 0.00493));
  float3 rgb = clamp(res.rgb + (n1 - n2) / 255.0 * alpha, 0.0, alpha);
  return float4(rgb, alpha);
}
