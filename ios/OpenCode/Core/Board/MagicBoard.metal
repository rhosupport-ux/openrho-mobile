// The Magic Board on the phone: the web board's sky, rings, falling and bursting dots
// (rho-backdrop, MIT, © 2026 Sun Sponge, LLC), in one pass.
#include <metal_stdlib>
using namespace metal;

static float boardHash(float3 p) {
  p = fract(p * 0.3183099 + 0.1);
  p *= 17.0;
  return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

static float boardNoise(float3 x) {
  float3 i = floor(x), f = fract(x);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(mix(boardHash(i), boardHash(i + float3(1, 0, 0)), f.x),
                 mix(boardHash(i + float3(0, 1, 0)), boardHash(i + float3(1, 1, 0)), f.x), f.y),
             mix(mix(boardHash(i + float3(0, 0, 1)), boardHash(i + float3(1, 0, 1)), f.x),
                 mix(boardHash(i + float3(0, 1, 1)), boardHash(i + float3(1, 1, 1)), f.x), f.y), f.z);
}

static float boardCloud(float3 p) {
  return 0.66 * boardNoise(p) + 0.34 * boardNoise(p * 2.03 + 7.1);
}

static float3 boardCrest(device const half4 *ink, float k) {
  float3 c = mix(float3(ink[0].rgb), float3(ink[1].rgb), smoothstep(0.15, 0.6, k));
  return mix(c, float3(ink[2].rgb), smoothstep(0.6, 1.0, k));
}

[[ stitchable ]] half4 magicBoard(float2 c, half4 color, float2 size, float t,
                                  device const half4 *sky, int skyCount,
                                  float2 veils,
                                  device const half4 *ink, int inkCount,
                                  float4 dotK, // strength, size, shape, over a picture
                                  device const half4 *fall, int fallCount,
                                  float4 fallK, // on, share that does not fall, speed, size
                                  float sway,
                                  device const half4 *fire, int fireCount,
                                  float2 fireK) { // on, size
  float2 uv = c / size.x * 4.0;
  float3 col = float3(0);
  float alpha = 0;
  if (dotK.w < 0.5) {
    float a = boardCloud(float3(uv * float2(1.6, 1.3) + float2(t * 0.02, -t * 0.03), t * 0.05));
    float b = boardCloud(float3(uv.yx * 1.9 + a * 1.3, t * 0.06 + 4.0));
    float y = c.y / size.y;
    col = mix(float3(sky[0].rgb), float3(sky[1].rgb), saturate(1.2 - y * 1.5 + (a - 0.5) * 1.2));
    col = mix(col, float3(sky[2].rgb), smoothstep(0.32, 0.72, b + y * 0.25) * veils.x);
    col = mix(col, float3(sky[3].rgb), smoothstep(0.46, 0.82, a * 0.8 + y * 0.4) * veils.y);
    alpha = 1;
  }

  float3 dotColor = float3(1);
  float dot_ = 0;
  if (dotK.z < 0.5) { // dots on rings round a clean middle, a slow ripple going out
    float2 mid = size * 0.5, p = c - mid;
    float side = min(size.x, size.y);
    float gap = clamp(side / 36.0, 11.0, 24.0), halo = side * 0.22;
    float ring = floor(length(p) / gap + 0.5) * gap;
    if (ring > halo) {
      float turn = 6.28318 / floor(6.28318 * ring / gap), angle = floor(atan2(p.y, p.x) / turn + 0.5) * turn;
      float2 at = mid + ring * float2(cos(angle), sin(angle));
      float wave = 0.5 + 0.5 * sin(ring / (gap * 1.4) - t * 1.1);
      float shown = smoothstep(halo, halo + gap * 5.0, ring) * (1.0 - 0.55 * smoothstep(0.62, 1.0, ring / length(mid)));
      float3 hue = boardCrest(ink, saturate(0.5 + 0.5 * sin(at.x * 0.0042 + t * 0.22) * cos(at.y * 0.005 - t * 0.17)));
      float r = gap * dotK.y * 0.2 * (0.72 + 0.46 * wave);
      dot_ = smoothstep(r + 0.4, r - 0.4, length(c - at)) * saturate(shown * (0.4 + 0.6 * wave));
      dotColor = mix(float3(1), hue, saturate(dotK.x));
    }
  } else { // a grid of dots; braille keeps a quiet cloud of them
    float cell = 7.0;
    float2 k = floor(c / cell), at = (k + 0.5) * cell;
    float wave = boardCloud(float3(at * 0.0052, 3.0 + t * 0.06));
    float lit = dotK.z > 1.5 ? step(0.07 + 0.93 * boardHash(float3(k, 7.0)), smoothstep(0.46, 0.74, wave))
                             : smoothstep(0.42, 0.8, wave) * 0.8;
    float r = cell * 0.18 * dotK.y * 1.2;
    dot_ = smoothstep(r + 0.4, r - 0.4, length(c - at)) * lit * (dotK.z > 1.5 ? 0.45 : 1.0);
    dotColor = mix(float3(1), boardCrest(ink, saturate(0.5 + 0.5 * sin(at.x * 0.0042) * cos(at.y * 0.005))), dotK.x);
  }
  col = mix(col, dotColor, dot_);
  alpha = max(alpha, dot_);

  if (fallK.x > 0.5) {
    for (int i = 0; i < 3; i++) {
      float f = float(i), s = 74.0 + 34.0 * f, down = t * (26.0 + 17.0 * f) * fallK.z;
      float2 p = c + float2(sin(t * 0.35 + c.y * 0.006 + f * 2.0) * sway, -down);
      float2 id = floor(p / s);
      float h = boardHash(float3(id, f + 3.0)), g = boardHash(float3(id, f + 9.0));
      if (h < fallK.y) continue;
      float2 q = p - (id + 0.28 + 0.44 * float2(g, fract(h * 7.3))) * s;
      float flake = exp(-dot(q, q) / ((30.0 + 34.0 * f) * fallK.w * 0.25)) * (0.55 + 0.2 * f);
      float pick = fract(h * 91.7);
      float3 tone = float3(fall[pick < 0.334 ? 0 : pick < 0.667 ? 1 : 2].rgb);
      col = mix(col, tone, saturate(flake * 1.4));
      alpha = max(alpha, saturate(flake * 1.4));
    }
  }

  if (fireK.x > 0.5) {
    for (int i = 0; i < 3; i++) {
      float f = float(i), period = 3.4 + 0.9 * f, when = t + f * 1.7;
      float round_ = floor(when / period), age = fract(when / period) * period;
      float2 from = size * float2(0.12 + 0.76 * boardHash(float3(round_, f, 1.0)), 0.12 + 0.36 * boardHash(float3(round_, f, 2.0)));
      float2 q = c - from - float2(0, 34.0 * age * age);
      float d = length(q), angle = atan2(q.y, q.x), reach = 190.0 * fireK.y * (1.0 - exp(-age * 2.1));
      float ray = pow(0.5 + 0.5 * cos(angle * 18.0 + f * 9.0), 1.8);
      float head = exp(-(d - reach) * (d - reach) / 260.0), tail = exp(-max(0.0, reach - d) / 70.0) * step(d, reach) * 0.85;
      float glow = saturate(ray * (head * 1.5 + tail) * exp(-age * 1.35));
      col = mix(col, float3(fire[i].rgb), glow);
      alpha = max(alpha, glow);
    }
  }

  col += (fract(52.9829189 * fract(dot(c, float2(0.06711056, 0.00583715)))) - 0.5) / 160.0;
  return half4(half3(col * alpha), half(alpha));
}
