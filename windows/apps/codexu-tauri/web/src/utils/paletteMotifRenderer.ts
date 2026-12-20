import type { PaletteArtworkMotif, PaletteDescriptor } from './paletteCatalog';

export interface MotifSeed {
  flowAngle: number;
  spinDir: number;
  phase1: number;
  phase2: number;
  focusX: number;
  focusY: number;
  scaleMod: number;
  speedMod: number;
}

export interface MotifFrameState {
  time: number;
  energy: number;
  pulse: number;
  entryX: number;
  entryY: number;
  mouseX: number;
  mouseY: number;
  driftX: number;
  driftY: number;
  seed: MotifSeed;
}

export function restingSeedForPalette(id: string): MotifSeed {
  let h = 2166136261;
  for (let i = 0; i < id.length; i++) {
    h ^= id.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  const f = (shift: number) => ((h >>> shift) & 255) / 255;
  return {
    flowAngle: f(0) * Math.PI * 2,
    spinDir: f(4) > 0.5 ? 1 : -1,
    phase1: f(8) * Math.PI * 2,
    phase2: f(12) * Math.PI * 2,
    focusX: 0.25 + f(16) * 0.5,
    focusY: 0.25 + f(20) * 0.5,
    scaleMod: 0.95 + f(24) * 0.16,
    speedMod: 1.0,
  };
}

export function createRandomMotifSeed(current: MotifSeed): MotifSeed {
  return {
    flowAngle: Math.random() * Math.PI * 2,
    spinDir: Math.random() < 0.5 ? 1 : -1,
    phase1: current.phase1,
    phase2: current.phase2,
    focusX: 0.18 + Math.random() * 0.64,
    focusY: 0.18 + Math.random() * 0.64,
    scaleMod: 0.86 + Math.random() * 0.34,
    speedMod: 0.88 + Math.random() * 0.54,
  };
}

function hexToVec3(hex: string): [number, number, number] {
  const clean = hex.replace('#', '');
  return [
    parseInt(clean.slice(0, 2), 16) / 255,
    parseInt(clean.slice(2, 4), 16) / 255,
    parseInt(clean.slice(4, 6), 16) / 255,
  ];
}

const VS_SRC = `
attribute vec2 aPos;
varying vec2 vUv;
void main() {
  vUv = aPos * 0.5 + 0.5;
  gl_Position = vec4(aPos, 0.0, 1.0);
}
`;

const FS_COMMON = `
precision highp float;
varying vec2 vUv;

uniform vec2 uRes;
uniform float uTime;
uniform float uEnergy;
uniform float uPulse;
uniform vec2 uEntry;
uniform vec2 uMouse;
uniform vec2 uDrift;
uniform vec4 uSeedA;
uniform vec4 uSeedB;

uniform vec3 uLPrimary, uLPrimaryStrong, uLPrimaryLight, uLSecondary, uLSecondaryStrong, uLHighlight, uLMetal;
uniform vec3 uDPrimary, uDPrimaryStrong, uDPrimaryLight, uDSecondary, uDSecondaryStrong, uDHighlight, uDMetal;

float sq(float x) { return x * x; }

float hash11(float p) {
  p = fract(p * 0.1031);
  p *= p + 33.33;
  p *= p + p;
  return fract(p);
}

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

vec2 hash22(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.xx + p3.yz) * p3.zy);
}

mat2 rot(float a) {
  float s = sin(a), c = cos(a);
  return mat2(c, -s, s, c);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  return mix(
    mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
    mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
    u.y
  );
}

float fbm(vec2 p) {
  float v = 0.0;
  float a = 0.52;
  mat2 m = mat2(0.80, 0.60, -0.60, 0.80);
  for (int i = 0; i < 4; i++) {
    v += a * noise(p);
    p = m * p * 2.02 + vec2(1.7, 9.2);
    a *= 0.50;
  }
  return v;
}

vec3 finishCard(vec3 col, vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrimL, vec3 cMetal) {
  vec2 ePos = (uEntry - 0.5) * vec2(aspect, 1.0);
  float eDist = length(p - ePos);
  float waveR = uPulse * 2.35;
  float waveBand = exp(-sq((eDist - waveR) * 5.2)) * (1.0 - smoothstep(0.55, 1.0, uPulse)) * uEnergy;
  col += mix(cMetal, vec3(1.0), 0.55) * waveBand * (isDark ? 0.48 : 0.34);

  vec2 mPos = (uMouse - 0.5) * vec2(aspect, 1.0);
  float mDist = length(p - mPos);
  float spot = exp(-mDist * mDist * 6.0) * uEnergy;
  col += (isDark ? mix(cPrimL, vec3(1.0), 0.45) : vec3(1.0)) * spot * (isDark ? 0.16 : 0.22);

  col = mix(col, vec3(1.0), smoothstep(0.50, 0.0, uv.y) * (isDark ? 0.08 : 0.18));
  col *= (1.0 - smoothstep(0.60, 1.0, uv.y) * (isDark ? 0.16 : 0.04));

  float seamLine = exp(-sq((uv.x - 0.5) * uRes.x * 0.65));
  col = mix(col, vec3(1.0), seamLine * (0.28 + 0.18 * uEnergy));

  col = col / (1.0 + max(vec3(0.0), col - 0.93) * 0.45);
  return clamp(col, 0.0, 1.0);
}
`;

const MOTIF_BODIES: Record<PaletteArtworkMotif, string> = {
  prism: `
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      vec2 dir = vec2(cos(uSeedA.x), sin(uSeedA.x));
      vec2 qCoord = p * 1.45 - uDrift * 0.9;
      vec2 q = vec2(fbm(qCoord + dir * t * 0.28 + uSeedA.z), fbm(qCoord + vec2(5.2, 1.3) - dir.yx * t * 0.30 + uSeedA.w));
      vec2 r = vec2(fbm(qCoord + (2.4 + 1.6 * uEnergy) * q + vec2(1.7, 9.2) + 0.35 * t * dir), fbm(qCoord + (2.2 + 1.5 * uEnergy) * q + vec2(8.3, 2.8) - 0.32 * t * dir.yx));
      float f = fbm(qCoord + (2.0 + 1.2 * uEnergy) * r);
      float caustic = pow(max(0.0001, 1.0 - abs(sin((f * 4.4 + r.x * 2.6 - r.y * 2.2 + t * 0.6 * uSeedA.y) * 3.14159))), 6.0);
      float prism = pow(max(0.0001, 1.0 - abs(sin((q.x * 5.0 - r.y * 4.0 + t * 0.8) * 3.14159))), 10.0);
      vec3 col;
      if (!isDark) {
        vec3 base = mix(vec3(0.97, 0.98, 1.0), cPrimL, 0.35);
        col = mix(base, cPrimL, smoothstep(0.18, 0.72, f));
        col = mix(col, cSec, smoothstep(0.30, 0.80, r.x) * 0.85);
        col = mix(col, cPrim, smoothstep(0.42, 0.86, r.y) * 0.88);
        col = mix(col, mix(vec3(1.0), cHigh, 0.55), caustic * (0.35 + 0.45 * uEnergy));
        col = mix(col, vec3(1.0), prism * (0.28 + 0.52 * uEnergy));
      } else {
        vec3 base = mix(vec3(0.03, 0.04, 0.08), cPrimS * 0.32, 0.7);
        col = mix(base, cPrimS * 0.85, smoothstep(0.16, 0.72, f));
        col = mix(col, cSecS * 0.95, smoothstep(0.28, 0.82, r.x) * 0.9);
        col = mix(col, cPrim, smoothstep(0.44, 0.88, r.y) * 0.9);
        col += cHigh * caustic * (0.24 + 0.42 * uEnergy);
        col += mix(cPrimL, vec3(1.0), 0.5) * prism * (0.25 + 0.55 * uEnergy);
      }
      return col;
    }
  `,
  porcelain: `
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      vec2 dir = vec2(cos(uSeedA.x), sin(uSeedA.x));
      vec2 gp = p * 1.4 - uDrift * 0.65;
      vec2 q = vec2(fbm(gp + uSeedA.z), fbm(gp + vec2(4.1, 2.7) + uSeedA.w));
      float glaze = fbm(gp + 2.2 * q + dir * t * 0.22);
      float lotusWave = 0.5 + 0.5 * sin(glaze * 7.5 + q.x * 3.0 - t * 0.5 * uSeedA.y);
      vec2 vp = p * 4.2 + q * (0.35 + 0.18 * uEnergy) - uDrift * 0.14;
      vec2 n = floor(vp);
      vec2 f = fract(vp);
      float d1 = 8.0, d2 = 8.0;
      vec2 bestId = vec2(0.0);
      for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
          vec2 g = vec2(float(i), float(j));
          vec2 o = 0.5 + 0.42 * sin(uSeedA.z + 6.2831 * hash22(n + g) + t * 0.25 * uEnergy);
          vec2 r = g + o - f;
          float d = dot(r, r);
          if (d < d1) { d2 = d1; d1 = d; bestId = n + g; }
          else if (d < d2) { d2 = d; }
        }
      }
      float edgeDist = sqrt(d2) - sqrt(d1);
      float crack = smoothstep(0.068, 0.012, edgeDist);
      float fineCrack = smoothstep(0.028, 0.004, edgeDist);
      float goldPulse = pow(max(0.0001, 0.5 + 0.5 * sin(dot(p, dir) * 2.2 - t * 1.35 + fbm(p * 2.0) * 1.1)), 4.0) * (0.28 + 0.95 * uEnergy);
      float cellTint = hash21(bestId) * 0.10;
      vec3 col;
      if (!isDark) {
        vec3 white = vec3(0.955, 0.972, 0.985) - cellTint * 0.08;
        col = mix(white, cPrimL, smoothstep(0.28, 0.78, glaze) * 0.85);
        col = mix(col, cPrim, smoothstep(0.45, 0.88, lotusWave * glaze * 1.25) * 0.92);
        col = mix(col, cSec, smoothstep(0.55, 0.92, q.y) * 0.52);
        col = mix(col, cSecS * 0.85, crack * 0.32);
        col = mix(col, cMetal, fineCrack * (0.28 + 0.72 * goldPulse));
        col += vec3(1.0, 0.96, 0.86) * fineCrack * goldPulse * 0.45 * uEnergy;
      } else {
        vec3 kiln = mix(vec3(0.032, 0.052, 0.085), cPrimS * 0.35, 0.65) + cellTint * 0.05;
        col = mix(kiln, cPrimS, smoothstep(0.22, 0.76, glaze) * 0.90);
        col = mix(col, cPrim, smoothstep(0.46, 0.88, lotusWave * glaze * 1.30) * 0.85);
        col = mix(col, cSecS, smoothstep(0.50, 0.90, q.x) * 0.62);
        col = mix(col, cPrimL * 0.7, crack * 0.25);
        col += cMetal * fineCrack * (0.35 + 1.05 * goldPulse);
        col += vec3(1.0, 0.95, 0.82) * fineCrack * goldPulse * 0.45 * uEnergy;
      }
      return col;
    }
  `,
  dunhuang: `
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      float wash = fbm(p * 1.8 - uDrift * 0.4 + uSeedA.z);
      vec3 col = isDark
        ? mix(vec3(0.055, 0.045, 0.042), mix(cPrimS, cSecS, wash) * 0.42, 0.78)
        : mix(vec3(0.965, 0.935, 0.875), mix(cPrimL, cMetal, wash * 0.6) * 0.55 + vec3(0.42), 0.55);
      vec2 rp = rot(sin(uSeedA.x) * 0.28) * p;
      for (int i = 0; i < 3; i++) {
        float fi = float(i);
        float flow = t * (0.95 + fi * 0.28) * uSeedA.y * (mod(fi, 2.0) < 0.5 ? 1.0 : -1.0);
        float wave = sin(rp.x * (2.3 + fi * 0.55) - flow + uSeedA.z + fi * 2.2) * (0.20 + 0.08 * uEnergy) + cos(rp.x * 1.15 + flow * 0.65 + uSeedA.w + fi) * 0.10;
        float dist = abs(rp.y - (-0.18 + fi * 0.18 + wave));
        float halfW = (0.075 + 0.022 * uEnergy) * (0.28 + 0.72 * abs(sin(rp.x * 1.75 - flow * 0.75 + fi * 1.8)));
        float body = smoothstep(halfW + 0.018, halfW * 0.35, dist);
        float hem = exp(-sq((dist - halfW * 0.85) * 48.0)) * (0.45 + 0.75 * uEnergy);
        float silkSheen = exp(-sq((dist / max(halfW, 0.015)) * 2.1));
        vec3 rCol = (i == 0) ? cPrim : ((i == 1) ? cSec : mix(cPrim, cMetal, 0.52));
        vec3 rEdge = mix(cMetal, vec3(1.0, 0.94, 0.76), 0.45);
        if (!isDark) {
          col = mix(col, mix(rCol, cPrimL, silkSheen * 0.32), body * 0.84);
          col = mix(col, rEdge, clamp(hem * 0.88, 0.0, 0.95));
        } else {
          col = mix(col, mix(rCol, rEdge, silkSheen * 0.30), body * 0.86);
          col += rEdge * hem * (0.55 + 0.55 * uEnergy);
        }
      }
      for (int k = 0; k < 2; k++) {
        float fk = float(k);
        vec2 sp = p * (11.0 + fk * 7.0) - uDrift * (3.2 + fk * 1.8) - vec2(0.0, t * (0.8 + fk * 0.5));
        sp.y += sin(sp.x * 0.6 + t * 1.4) * 0.45;
        vec2 cell = floor(sp);
        vec2 loc = fract(sp) - 0.5;
        float rnd = hash21(cell + fk * 41.0);
        if (rnd > 0.62) {
          float d = length(loc - (hash22(cell + 17.3) - 0.5) * 0.62);
          float spark = smoothstep(0.14, 0.0, d) * (0.45 + 0.55 * sin(t * (4.5 + fk * 2.0) + rnd * 50.0)) * (0.30 + 0.95 * uEnergy);
          col += mix(cMetal, vec3(1.0, 0.96, 0.80), 0.48) * spark * (isDark ? 1.05 : 0.75);
        }
      }
      return col;
    }
  `,
  palace: `
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      float beamAngle = -0.58 + sin(uSeedA.x) * 0.22;
      vec2 bp = rot(beamAngle) * p;
      float plaster = fbm(p * 3.2 + vec2(uSeedA.z, uSeedA.w) - uDrift * 0.25);
      float cloudScroll = fbm(p * 1.6 + vec2(plaster * 1.4, -t * 0.18));
      vec3 col;
      if (!isDark) {
        vec3 wall = mix(vec3(0.95, 0.89, 0.83), cPrimL, 0.42 + 0.35 * plaster);
        col = mix(wall, cPrim, smoothstep(0.28, 0.82, cloudScroll) * 0.82);
        col = mix(col, cPrimS, smoothstep(0.55, 0.96, uv.y + plaster * 0.25) * 0.52);
      } else {
        vec3 wall = mix(vec3(0.08, 0.03, 0.03), cPrimS * 0.65, 0.55 + 0.45 * plaster);
        col = mix(wall, cPrim * 0.78, smoothstep(0.32, 0.85, cloudScroll) * 0.72);
      }
      float beamSum = 0.0;
      for (int i = 0; i < 5; i++) {
        float fi = float(i);
        float xPos = -0.95 + fi * 0.46 + sin(t * (0.45 + fi * 0.11) * uSeedA.y + uSeedA.z + fi * 1.4) * (0.12 + 0.16 * uEnergy);
        float width = 0.13 + 0.04 * sin(t * 0.7 + fi * 2.1);
        beamSum += exp(-sq((bp.x - xPos) / width)) * smoothstep(0.75, -0.55, bp.y) * (0.65 + 0.35 * sin(t * 1.6 + fi * 2.5)) * (0.42 + 0.58 * (mod(fi, 2.0) < 0.5 ? 1.0 : 0.7));
      }
      beamSum = clamp(beamSum, 0.0, 1.45);
      vec3 sunGold = mix(cSec, cMetal, 0.62);
      if (!isDark) {
        col = mix(col, mix(sunGold, vec3(1.0, 0.96, 0.84), 0.52), beamSum * (0.30 + 0.36 * uEnergy));
      } else {
        col += sunGold * beamSum * (0.34 + 0.46 * uEnergy) + vec3(1.0, 0.92, 0.72) * sq(beamSum) * (0.14 + 0.22 * uEnergy);
      }
      vec2 dp = p * 12.0 - vec2(cos(beamAngle), sin(beamAngle)) * t * 0.9 - vec2(0.0, t * 0.55);
      vec2 cell = floor(dp);
      float rnd = hash21(cell + 7.1);
      if (rnd > 0.64) {
        float mote = smoothstep(0.14, 0.0, length(fract(dp) - 0.5 - (hash22(cell + 19.3) - 0.5) * 0.6)) * (0.4 + 0.6 * sin(t * 4.2 + rnd * 30.0));
        col += vec3(1.0, 0.93, 0.72) * mote * (0.25 + beamSum * 0.95) * (0.25 + 0.95 * uEnergy);
      }
      return col;
    }
  `,
  monterey: `
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      vec2 wp = rot(-0.18 + sin(uSeedA.x) * 0.12) * p;
      vec3 col = isDark
        ? mix(vec3(0.05, 0.03, 0.10), cPrimS * 0.55, smoothstep(-0.5, 0.5, wp.y))
        : mix(vec3(0.98, 0.94, 0.98), cPrimL * 0.62 + vec3(0.38), smoothstep(-0.5, 0.5, wp.y));
      for (int i = 0; i < 5; i++) {
        float fi = float(i);
        float speed = (0.45 + fi * 0.16) * uSeedA.y;
        float wave = sin(wp.x * (1.7 + fi * 0.28) + t * speed + uSeedA.z + fi * 1.15) * (0.11 + 0.05 * uEnergy) + cos(wp.x * (0.95 + fi * 0.2) - t * speed * 0.75 + uSeedA.w) * (0.06 + 0.03 * uEnergy);
        float edge = wp.y - (-0.34 + fi * 0.17 + wave);
        float mask = smoothstep(-0.025, 0.015, edge);
        float rim = exp(-sq(edge * 26.0));
        vec3 layerTop, layerBot;
        if (i == 0) { layerTop = cPrimL; layerBot = cPrim; }
        else if (i == 1) { layerTop = cPrim; layerBot = cPrimS; }
        else if (i == 2) { layerTop = cSec; layerBot = cPrimS; }
        else if (i == 3) { layerTop = mix(cSec, cHigh, 0.45); layerBot = cSecS; }
        else { layerTop = cHigh; layerBot = cSec; }
        vec3 layerCol = mix(layerTop, layerBot, clamp(edge * 2.2, 0.0, 1.0) * (isDark ? 0.78 : 0.62));
        if (isDark) layerCol *= (0.72 + fi * 0.07);
        col = mix(col, layerCol, mask);
        col += mix(layerTop, vec3(1.0, 0.94, 0.96), isDark ? 0.35 : 0.58) * rim * (0.28 + 0.42 * uEnergy) * (isDark ? 0.85 : 0.55);
      }
      return col;
    }
  `,
  landscape: `
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      float wind = (uSeedA.y >= 0.0 ? 1.0 : -1.0);
      vec3 col = isDark
        ? mix(vec3(0.035, 0.065, 0.088), cPrimS * 0.48, smoothstep(-0.5, 0.4, p.y))
        : mix(vec3(0.95, 0.935, 0.875), mix(cPrimL, vec3(0.94, 0.92, 0.85), 0.65), smoothstep(-0.5, 0.4, p.y));
      for (int i = 0; i < 4; i++) {
        float fi = float(i);
        float px = p.x * (1.8 + fi * 0.45) + fi * 2.7 + uSeedA.z * 0.35 - uDrift.x * (0.12 + fi * 0.08);
        float ridgeH = -0.26 + fi * 0.16 - ((1.0 - abs(sin(px * 1.15 + fi * 1.4))) * 0.17 + (1.0 - abs(sin(px * 2.35 - fi * 0.9 + 1.2))) * 0.075) * (1.0 - fi * 0.08);
        float d = p.y - ridgeH;
        vec3 mTop = (mod(fi, 2.0) < 0.5) ? cPrim : cSec;
        vec3 mBot = (mod(fi, 2.0) < 0.5) ? cPrimS : cSecS;
        if (!isDark) mTop = mix(mTop, vec3(0.92, 0.93, 0.88), (3.0 - fi) * 0.12);
        else { mTop *= (0.68 + fi * 0.10); mBot *= (0.48 + fi * 0.10); }
        col = mix(col, mix(mTop, mBot, clamp(d * 3.0, 0.0, 1.0) * 0.72), smoothstep(-0.012, 0.012, d));
        col = mix(col, cMetal, exp(-sq(d * 42.0)) * (0.35 + 0.50 * uEnergy));
        vec2 mistCoord = vec2(p.x * (2.0 + fi * 0.5) - t * wind * (0.28 + fi * 0.11) - uDrift.x * 0.45, p.y * 3.8 + fi * 2.3);
        float mistBand = exp(-sq((p.y - (ridgeH + 0.14)) * 5.2)) * smoothstep(0.32, 0.78, fbm(mistCoord + vec2(fbm(mistCoord * 1.3 + t * 0.12), 0.0)));
        col = mix(col, isDark ? mix(cPrimL, cMetal, 0.25) : vec3(0.975, 0.962, 0.92), mistBand * (0.42 + 0.34 * uEnergy) * (isDark ? 0.52 : 0.82));
      }
      return col;
    }
  `,
  ink: `
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      float grain = (noise(p * 42.0) * 0.6 + noise(p * vec2(18.0, 95.0)) * 0.4) - 0.5;
      vec2 drop1 = (uEntry - 0.5) * vec2(aspect, 1.0);
      vec2 drop2 = (uSeedB.xy - 0.5) * vec2(aspect * 0.7, 0.7);
      vec2 warp = vec2(fbm(p * 2.2 - uDrift * 0.45 + uSeedA.z), fbm(p * 2.2 + vec2(6.4, 2.1) + uDrift.yx * 0.38 + uSeedA.w));
      vec2 wp = p + (warp - 0.5) * (0.48 + 0.32 * uEnergy);
      float tendril = fbm(wp * 3.2 - uDrift * 0.55);
      float spread1 = 0.38 + 0.62 * smoothstep(0.0, 1.0, uPulse) * uEnergy + 0.25 * uEnergy;
      float bloom1 = smoothstep(spread1 + 0.35, 0.04, length(wp - drop1) - tendril * 0.38);
      float bloom2 = smoothstep(0.72, 0.08, length(wp - drop2) - tendril * 0.42);
      float inkDensity = clamp(max(bloom1 * (0.45 + 0.75 * uEnergy), bloom2 * 0.85) + (tendril - 0.45) * 0.45, 0.0, 1.0);
      float inkRing = pow(max(0.0001, 1.0 - abs(sin((inkDensity * 3.8 + warp.x * 2.2 + t * 0.35) * 3.14159))), 9.0);
      vec3 col;
      if (!isDark) {
        vec3 paper = vec3(0.962, 0.956, 0.940) + grain * 0.032;
        col = mix(paper, cPrimL, smoothstep(0.10, 0.48, inkDensity) * 0.72);
        col = mix(col, cSec, smoothstep(0.32, 0.68, inkDensity) * 0.80);
        col = mix(col, cPrim, smoothstep(0.50, 0.84, inkDensity) * 0.90);
        col = mix(col, cPrimS, smoothstep(0.72, 0.96, inkDensity) * 0.92);
        col = mix(col, cMetal, inkRing * (0.30 + 0.58 * uEnergy) * smoothstep(0.25, 0.7, inkDensity));
      } else {
        vec3 stone = vec3(0.038, 0.044, 0.056) + grain * 0.022;
        col = mix(stone, cSecS, smoothstep(0.12, 0.50, inkDensity) * 0.85);
        col = mix(col, cPrimS, smoothstep(0.35, 0.72, inkDensity) * 0.88);
        col = mix(col, cPrim, smoothstep(0.58, 0.92, inkDensity) * 0.82);
        col += cPrimL * smoothstep(0.78, 0.98, inkDensity) * 0.25 + cMetal * inkRing * (0.35 + 0.72 * uEnergy) * smoothstep(0.2, 0.8, inkDensity);
      }
      return col;
    }
  `,
  ginkgo: `
    float ginkgoLeaf(vec2 q, float R, float tumble) {
      q.x /= mix(0.38, 1.0, 0.5 + 0.5 * cos(tumble));
      float r = length(q);
      float ang = atan(q.x, q.y + 0.00001);
      float edgeR = R * (1.0 - 0.16 * exp(-sq(ang * 7.2)) + 0.035 * cos(ang * 10.0));
      float fan = smoothstep(edgeR + 0.008, edgeR - 0.008, r) * smoothstep(1.02, 0.86, abs(ang)) * smoothstep(-0.01, 0.015, q.y);
      float stem = smoothstep(0.011, 0.003, abs(q.x - q.y * q.y * 1.1)) * smoothstep(-R * 0.55, -R * 0.45, q.y) * smoothstep(0.01, -0.01, q.y);
      return clamp(max(fan, stem), 0.0, 1.0);
    }
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      float windDir = (uSeedA.y >= 0.0 ? 1.0 : -1.0);
      vec2 bp = p * 1.4 - uDrift * 0.45;
      float f = fbm(bp + vec2(fbm(bp + uSeedA.z), fbm(bp + uSeedA.w)));
      vec3 col = !isDark
        ? mix(mix(vec3(0.985, 0.955, 0.89), cPrimL, smoothstep(0.20, 0.78, f) * 0.72), cSec, smoothstep(0.45, 0.90, fbm(bp * 1.5 + 3.1)) * 0.52)
        : mix(mix(vec3(0.065, 0.038, 0.042), cSecS * 0.65, smoothstep(0.18, 0.75, f) * 0.85), cPrimS * 0.85, smoothstep(0.42, 0.88, fbm(bp * 1.4 + 2.2)) * 0.75);
      for (int b = 0; b < 5; b++) {
        float fb = float(b);
        vec2 orb = vec2(sin(fb * 2.3 + uSeedA.z + t * 0.25 * windDir) * aspect * 0.45, cos(fb * 1.9 + uSeedA.w + t * 0.20) * 0.42);
        col += mix(cMetal, cPrimL, 0.4) * smoothstep(0.32, 0.02, length(p - orb)) * (0.20 + 0.18 * uEnergy) * (isDark ? 0.55 : 0.45);
      }
      for (int i = 0; i < 11; i++) {
        float fi = float(i);
        float r1 = hash11(fi * 17.3 + 1.1), r2 = hash11(fi * 31.7 + 4.7), r3 = hash11(fi * 53.1 + 9.2);
        float speed = (0.28 + r1 * 0.34) * (0.25 + 1.15 * uEnergy);
        float lx = fract(r2 + t * speed * windDir * 0.55 + sin(t * 0.9 + fi) * 0.04) * (aspect + 0.5) - (aspect * 0.5 + 0.25);
        float ly = fract(r3 + t * speed * 0.42) * 1.45 - 0.72;
        vec2 lp = rot(r1 * 6.28 + sin(t * (1.1 + r2) + fi) * (0.65 + 0.65 * uEnergy) + t * 0.4 * windDir) * (p - vec2(lx, ly));
        float tumble = t * (1.8 + r3 * 1.6) * uEnergy + fi * 2.1;
        float leaf = ginkgoLeaf(lp, 0.085 + r1 * 0.065, tumble);
        if (leaf > 0.001) {
          float vein = 0.5 + 0.5 * sin(atan(lp.x, lp.y + 0.00001) * 20.0);
          float glint = 0.5 + 0.5 * sin(tumble + 0.8);
          vec3 leafCol = mix(cPrim, cMetal, (isDark ? 0.48 : 0.35) + 0.44 * glint + 0.10 * vein);
          if (isDark) leafCol = mix(leafCol, vec3(1.0, 0.95, 0.74), 0.25 * glint);
          col = mix(col, leafCol, leaf * (0.55 + 0.42 * r1) * (0.68 + 0.32 * uEnergy));
        }
      }
      return col;
    }
  `,
  sakura: `
    float sakuraPetal(vec2 q, float R, float flutter, float softness) {
      q.x /= mix(0.36, 1.0, 0.5 + 0.5 * cos(flutter));
      vec2 s = vec2(q.x * 1.38, q.y);
      s.x /= mix(0.58, 1.15, smoothstep(-R, R, q.y));
      float tipNotch = 0.28 * R * exp(-sq(q.x / max(0.28 * R, 0.001))) * smoothstep(0.0, R, q.y);
      return smoothstep(softness, -softness * 0.5, length(s) - (R * 0.80 - tipNotch));
    }
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      float wind = (uSeedA.y >= 0.0 ? 1.0 : -1.0);
      vec2 mp = p * 1.35 - uDrift * 0.55;
      float mist1 = fbm(mp + vec2(fbm(mp + uSeedA.z), fbm(mp + uSeedA.w)));
      float mist2 = fbm(mp * 1.6 - vec2(t * 0.25 * wind, -t * 0.12));
      vec3 col;
      if (!isDark) {
        col = mix(vec3(0.992, 0.955, 0.972), cPrimL, smoothstep(0.18, 0.78, mist1) * 0.65);
        col = mix(col, cSec, smoothstep(0.38, 0.88, mist2) * 0.45);
        col = mix(col, vec3(1.0, 0.97, 0.98), smoothstep(0.55, 0.92, mist1 * mist2 * 1.8) * 0.55);
      } else {
        col = mix(vec3(0.052, 0.045, 0.095), cSecS * 0.78, smoothstep(0.15, 0.76, mist2) * 0.85);
        col = mix(col, cPrimS * 0.82, smoothstep(0.32, 0.86, mist1) * 0.78);
        col += cMetal * smoothstep(0.62, 0.95, mist1 * mist2 * 1.9) * (0.18 + 0.18 * uEnergy);
      }
      for (int i = 0; i < 14; i++) {
        float fi = float(i);
        float r1 = hash11(fi * 19.1 + 2.3), r2 = hash11(fi * 37.7 + 5.9), r3 = hash11(fi * 61.3 + 8.1);
        bool isNear = i >= 7;
        float depth = isNear ? (0.75 + 0.25 * r1) : (0.38 + 0.28 * r1);
        float speed = (0.34 + depth * 0.42) * (0.22 + 1.25 * uEnergy);
        float px = fract(r2 + t * speed * wind * 0.65 + sin(t * 1.2 + fi) * 0.05) * (aspect + 0.5) - (aspect * 0.5 + 0.25);
        float py = fract(r3 + t * speed * 0.36 + cos(t * 0.9 + fi * 1.5) * 0.04) * 1.45 - 0.72;
        vec2 pp = rot(r1 * 6.28 + t * (0.7 + r2 * 0.8) * wind + sin(t * 1.6 + fi) * 0.5) * (p - vec2(px, py));
        float petal = sakuraPetal(pp, 0.042 + depth * 0.042, t * (2.4 + r3 * 2.0) * uEnergy + fi * 1.7, isNear ? 0.005 : 0.016);
        if (petal > 0.001) {
          vec3 pCol = mix(cPrim, isDark ? vec3(1.0, 0.94, 0.97) : vec3(1.0, 0.93, 0.96), (isDark ? 0.35 : 0.52) + (isDark ? 0.35 : 0.28) * depth);
          col = mix(col, pCol, petal * (isNear ? 0.88 : 0.46) * (0.65 + 0.35 * uEnergy));
        }
      }
      return col;
    }
  `,
  aurora: `
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      float wind = (uSeedA.y >= 0.0 ? 1.0 : -1.0);
      vec3 col = isDark
        ? mix(vec3(0.016, 0.032, 0.068), cSecS * 0.36, smoothstep(0.5, -0.5, p.y))
        : mix(vec3(0.93, 0.98, 0.995), mix(cPrimL, cSec, 0.38) * 0.42 + vec3(0.58), smoothstep(0.5, -0.5, p.y));
      for (int i = 0; i < 3; i++) {
        float fi = float(i);
        float drift = t * (0.42 + fi * 0.16) * wind + uDrift.x * 0.45;
        float curveY = -0.05 + fi * 0.14 + sin(p.x * (1.8 + fi * 0.55) - drift * 1.3 + uSeedA.z + fi * 2.0) * (0.13 + 0.07 * uEnergy) + (noise(vec2(p.x * 1.5 - drift, fi * 4.1)) - 0.5) * 0.18;
        float dy = p.y - curveY;
        float rays = fbm(vec2(p.x * (7.2 + fi * 2.2) - drift * 2.1, p.y * 1.15 - t * 0.35 + fi * 3.3));
        float streak = pow(max(0.0001, rays * (0.65 + 0.35 * (0.5 + 0.5 * sin(p.x * (24.0 + fi * 7.0) - drift * 4.5 + rays * 6.0)))), 1.55);
        float lowerRim = exp(-sq(dy * 14.0));
        float curtain = (lowerRim * 0.85 + exp(-max(0.0, -dy) * (3.2 - 0.8 * uEnergy)) * smoothstep(0.08, -0.02, dy) * 0.95) * streak * (0.65 + 0.85 * uEnergy);
        vec3 auroraCol = mix(mix(cPrim, cHigh, 0.45), cSec, clamp(-dy * 2.4, 0.0, 1.0));
        if (!isDark) {
          col = mix(col, auroraCol, clamp(curtain * 0.72, 0.0, 0.86));
          col += vec3(0.92, 1.0, 1.0) * lowerRim * streak * 0.25 * uEnergy;
        } else {
          col += auroraCol * curtain * 0.88 + mix(cHigh, cMetal, 0.45) * lowerRim * streak * (0.38 + 0.55 * uEnergy);
        }
      }
      vec2 st = p * 18.0;
      vec2 cell = floor(st);
      float rnd = hash21(cell + 3.7);
      if (rnd > 0.82) {
        float star = smoothstep(0.11, 0.0, length(fract(st) - 0.5 - (hash22(cell + 11.2) - 0.5) * 0.65)) * (0.45 + 0.55 * sin(t * 4.5 + rnd * 50.0));
        col += (isDark ? vec3(0.92, 0.98, 1.0) : cPrimS) * star * (isDark ? (0.45 + 0.55 * uEnergy) : 0.22);
      }
      return col;
    }
  `,
  celestial: `
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      vec2 np = p * 1.5 - uDrift * 0.35;
      float neb = fbm(np + vec2(fbm(np + uSeedA.z), fbm(np + uSeedA.w)));
      vec3 col = !isDark
        ? mix(mix(vec3(0.935, 0.955, 0.992), cPrimL, smoothstep(0.18, 0.78, neb) * 0.78), cPrim, smoothstep(0.45, 0.90, neb) * 0.62)
        : mix(mix(vec3(0.022, 0.032, 0.078), cPrimS * 0.75, smoothstep(0.16, 0.76, neb) * 0.90), cPrim * 0.58, smoothstep(0.48, 0.92, neb) * 0.68);
      vec2 ap = p - vec2(sin(uSeedA.z) * 0.16, cos(uSeedA.w) * 0.08);
      float r = length(ap), ang = atan(ap.y, ap.x + 0.00001);
      vec3 goldCol = mix(cSec, cMetal, 0.62);
      for (int i = 0; i < 3; i++) {
        float fi = float(i);
        float rad = 0.24 + fi * 0.22;
        float ringRot = ang + t * (0.45 - fi * 0.12) * uSeedA.y * (mod(fi, 2.0) < 0.5 ? 1.0 : -1.0) * (0.25 + 1.15 * uEnergy);
        float ringLine = smoothstep(0.0085, 0.0018, abs(r - rad));
        float arcFade = 0.42 + 0.58 * smoothstep(-0.2, 0.85, sin(ringRot * (1.0 + fi) + uSeedA.z));
        float tick = smoothstep(0.022, 0.004, abs(r - rad)) * smoothstep(0.88, 0.97, sin(ringRot * 36.0)) * 0.65;
        float nodeAng = t * (0.85 - fi * 0.20) * uSeedA.y * (0.3 + 1.1 * uEnergy) + fi * 2.1 + uSeedA.z;
        vec2 nodePos = vec2(cos(nodeAng), sin(nodeAng)) * rad;
        float node = smoothstep(0.028, 0.006, length(ap - nodePos));
        float nodeHalo = exp(-length(ap - nodePos) * 20.0) * (0.4 + 0.6 * uEnergy);
        float intensity = (ringLine * arcFade + tick) * (0.45 + 0.55 * uEnergy);
        if (!isDark) {
          col = mix(col, goldCol, clamp(intensity * 0.82, 0.0, 0.92));
          col = mix(col, mix(goldCol, vec3(1.0), 0.35), clamp(node + nodeHalo * 0.4, 0.0, 1.0));
        } else {
          col += goldCol * intensity * 0.95 + mix(goldCol, vec3(1.0, 0.97, 0.86), 0.5) * (node * 0.95 + nodeHalo * 0.65);
        }
      }
      for (int m = 0; m < 2; m++) {
        float fm = float(m);
        float mAng = -0.55 + sin(uSeedA.x + fm * 1.4) * 0.35;
        vec2 mDir = vec2(cos(mAng), sin(mAng)), mNorm = vec2(-mDir.y, mDir.x);
        float cycle = fract(t * (0.62 + fm * 0.25) + fm * 0.52 + uSeedA.z * 0.1);
        vec2 rel = p - (vec2(-aspect * 0.45 + fm * 0.4, 0.35 - fm * 0.25) + mDir * (cycle * 2.6 - 0.4));
        float tail = smoothstep(-0.42, 0.0, dot(rel, mDir)) * smoothstep(0.025, 0.0, dot(rel, mDir)) * exp(-abs(dot(rel, mNorm)) * 85.0);
        col += mix(cMetal, vec3(1.0, 0.97, 0.88), 0.6) * (tail * 0.95 + exp(-length(rel) * 32.0) * 1.1) * sin(cycle * 3.14159) * uEnergy;
      }
      return col;
    }
  `,
  ocean: `
    vec3 renderMotif(vec2 uv, vec2 p, float aspect, bool isDark, vec3 cPrim, vec3 cPrimS, vec3 cPrimL, vec3 cSec, vec3 cSecS, vec3 cHigh, vec3 cMetal) {
      float t = uTime;
      float tide = (uSeedA.y >= 0.0 ? 1.0 : -1.0);
      float horizon = -0.06;
      float sunX = sin(uSeedA.x) * 0.35;
      vec3 col;
      if (p.y < horizon) {
        float skyH = clamp((horizon - p.y) / 0.55, 0.0, 1.0);
        float cloud = fbm(vec2(p.x * 2.2 - t * 0.22 * tide - uDrift.x * 0.4, p.y * 4.5 + uSeedA.z));
        float sunGlow = exp(-length(vec2((p.x - sunX) * 0.85, (p.y - horizon) * 1.6)) * 3.2);
        if (!isDark) {
          col = mix(mix(cMetal, cPrimL, 0.55), mix(cSec, vec3(0.92, 0.95, 0.98), 0.55), pow(max(0.0001, skyH), 0.75));
          col = mix(col, cPrim, smoothstep(0.35, 0.82, cloud) * (1.0 - skyH * 0.45) * 0.62);
          col += vec3(1.0, 0.92, 0.78) * sunGlow * (0.45 + 0.30 * uEnergy);
        } else {
          col = mix(cPrimS * 0.95, mix(vec3(0.03, 0.05, 0.11), cSecS * 0.55, 0.6), pow(max(0.0001, skyH), 0.72));
          col = mix(col, cPrim * 0.78, smoothstep(0.38, 0.85, cloud) * (1.0 - skyH * 0.4) * 0.65);
          col += mix(cHigh, vec3(1.0, 0.90, 0.72), 0.5) * sunGlow * (0.55 + 0.38 * uEnergy);
        }
      } else {
        float depth = max(0.015, p.y - horizon);
        float perspZ = 0.22 / depth;
        vec2 waterUv = vec2(p.x * (1.4 + perspZ * 0.55) - uDrift.x * 0.35, perspZ * 1.15 - t * (0.95 + 0.45 * uEnergy));
        float w1 = sin(waterUv.y * 3.8 + sin(waterUv.x * 2.2 + t * 0.8 * tide) * 1.2);
        float w2 = cos(waterUv.y * 7.2 - waterUv.x * 3.1 + t * 1.4 * tide + uSeedA.z);
        float waveHeight = 0.5 + 0.28 * w1 + 0.14 * w2 + 0.22 * (fbm(waterUv * vec2(1.8, 2.4) + vec2(t * 0.35 * tide, 0.0)) - 0.5);
        float horizonMix = exp(-depth * 4.5);
        if (!isDark) {
          col = mix(mix(cSec, cSecS, clamp(depth * 1.6, 0.0, 1.0)), mix(cPrimL, cMetal, 0.5), horizonMix * 0.72);
          col = mix(col, cPrimL, smoothstep(0.58, 0.92, waveHeight) * 0.35);
        } else {
          col = mix(mix(cSecS * 0.82, vec3(0.02, 0.05, 0.095), clamp(depth * 1.4, 0.0, 1.0)), cPrim * 0.75, horizonMix * 0.68);
          col = mix(col, cSec * 0.82, smoothstep(0.55, 0.92, waveHeight) * 0.42);
        }
        float sunPath = exp(-sq((p.x - sunX) / (0.28 + depth * 0.65)));
        float sparkle = pow(max(0.0001, noise(waterUv * vec2(8.5, 4.5) + vec2(t * 1.8 * tide, -t * 1.4)) * (0.55 + 0.45 * w2)), 6.0) * sunPath * (0.55 + 1.25 * uEnergy);
        col += mix(cMetal, vec3(1.0, 0.94, 0.82), 0.52) * (sparkle * 1.85 + smoothstep(0.76, 0.95, waveHeight) * sunPath * (0.35 + 0.55 * uEnergy) * 0.65);
      }
      col += mix(cHigh, vec3(1.0, 0.93, 0.82), 0.5) * exp(-abs(p.y - horizon) * 34.0) * (isDark ? 0.32 : 0.28);
      return col;
    }
  `,
};

type ProgramEntry = {
  prog: WebGLProgram;
  aPos: number;
  u: Record<string, WebGLUniformLocation | null>;
};

class SharedMotifWebGLEngine {
  private offscreen: HTMLCanvasElement;
  private gl: WebGLRenderingContext;
  private buf: WebGLBuffer;
  private programs: Partial<Record<PaletteArtworkMotif, ProgramEntry>> = {};

  private constructor(offscreen: HTMLCanvasElement, gl: WebGLRenderingContext, buf: WebGLBuffer) {
    this.offscreen = offscreen;
    this.gl = gl;
    this.buf = buf;
  }

  static create(): SharedMotifWebGLEngine | null {
    if (typeof document === 'undefined') return null;
    const offscreen = document.createElement('canvas');
    offscreen.width = 380;
    offscreen.height = 176;
    const gl = (offscreen.getContext('webgl', { antialias: true, alpha: false, preserveDrawingBuffer: true })
      || offscreen.getContext('experimental-webgl', { antialias: true, alpha: false, preserveDrawingBuffer: true })) as WebGLRenderingContext | null;
    if (!gl) return null;

    const vs = gl.createShader(gl.VERTEX_SHADER);
    if (!vs) return null;
    gl.shaderSource(vs, VS_SRC);
    gl.compileShader(vs);
    if (!gl.getShaderParameter(vs, gl.COMPILE_STATUS)) return null;

    const buf = gl.createBuffer();
    if (!buf) return null;
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, -1, 1, 1, -1, 1, 1]), gl.STATIC_DRAW);

    const engine = new SharedMotifWebGLEngine(offscreen, gl, buf);
    const uniformNames = [
      'uRes', 'uTime', 'uEnergy', 'uPulse', 'uEntry', 'uMouse', 'uDrift', 'uSeedA', 'uSeedB',
      'uLPrimary', 'uLPrimaryStrong', 'uLPrimaryLight', 'uLSecondary', 'uLSecondaryStrong', 'uLHighlight', 'uLMetal',
      'uDPrimary', 'uDPrimaryStrong', 'uDPrimaryLight', 'uDSecondary', 'uDSecondaryStrong', 'uDHighlight', 'uDMetal',
    ];

    (Object.keys(MOTIF_BODIES) as PaletteArtworkMotif[]).forEach((motif) => {
      const fs = gl.createShader(gl.FRAGMENT_SHADER);
      if (!fs) return;
      const src = `
        ${FS_COMMON}
        ${MOTIF_BODIES[motif]}
        void main() {
          vec2 uv = vec2(vUv.x, 1.0 - vUv.y);
          float aspect = uRes.x / max(uRes.y, 1.0);
          vec2 p = (uv - 0.5) * vec2(aspect, 1.0);
          bool isDark = uv.x >= 0.5;
          vec3 cPrim  = isDark ? uDPrimary         : uLPrimary;
          vec3 cPrimS = isDark ? uDPrimaryStrong   : uLPrimaryStrong;
          vec3 cPrimL = isDark ? uDPrimaryLight    : uLPrimaryLight;
          vec3 cSec   = isDark ? uDSecondary       : uLSecondary;
          vec3 cSecS  = isDark ? uDSecondaryStrong : uLSecondaryStrong;
          vec3 cHigh  = isDark ? uDHighlight       : uLHighlight;
          vec3 cMetal = isDark ? uDMetal           : uLMetal;
          vec3 col = renderMotif(uv, p, aspect, isDark, cPrim, cPrimS, cPrimL, cSec, cSecS, cHigh, cMetal);
          gl_FragColor = vec4(finishCard(col, uv, p, aspect, isDark, cPrimL, cMetal), 1.0);
        }
      `;
      gl.shaderSource(fs, src);
      gl.compileShader(fs);
      if (!gl.getShaderParameter(fs, gl.COMPILE_STATUS)) return;
      const prog = gl.createProgram();
      if (!prog) return;
      gl.attachShader(prog, vs);
      gl.attachShader(prog, fs);
      gl.linkProgram(prog);
      if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) return;
      const u: Record<string, WebGLUniformLocation | null> = {};
      uniformNames.forEach((n) => { u[n] = gl.getUniformLocation(prog, n); });
      engine.programs[motif] = { prog, aPos: gl.getAttribLocation(prog, 'aPos'), u };
    });

    return engine.programs.prism ? engine : null;
  }

  draw(target: HTMLCanvasElement, palette: PaletteDescriptor, state: MotifFrameState): boolean {
    const entry = this.programs[palette.artworkMotif] ?? this.programs.prism;
    if (!entry) return false;
    const rect = target.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) return false;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const w = Math.max(200, Math.round(rect.width * dpr));
    const h = Math.max(92, Math.round(rect.height * dpr));
    if (this.offscreen.width !== w || this.offscreen.height !== h) {
      this.offscreen.width = w;
      this.offscreen.height = h;
    }
    if (target.width !== w || target.height !== h) {
      target.width = w;
      target.height = h;
    }

    const { gl } = this;
    const { prog, aPos, u } = entry;
    gl.useProgram(prog);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.buf);
    gl.enableVertexAttribArray(aPos);
    gl.vertexAttribPointer(aPos, 2, gl.FLOAT, false, 0, 0);

    gl.viewport(0, 0, w, h);
    gl.uniform2f(u.uRes, w, h);
    gl.uniform1f(u.uTime, state.time);
    gl.uniform1f(u.uEnergy, state.energy);
    gl.uniform1f(u.uPulse, state.pulse);
    gl.uniform2f(u.uEntry, state.entryX, state.entryY);
    gl.uniform2f(u.uMouse, state.mouseX, state.mouseY);
    gl.uniform2f(u.uDrift, state.driftX, state.driftY);
    gl.uniform4f(u.uSeedA, state.seed.flowAngle, state.seed.spinDir, state.seed.phase1, state.seed.phase2);
    gl.uniform4f(u.uSeedB, state.seed.focusX, state.seed.focusY, state.seed.scaleMod, state.seed.speedMod);

    const L = palette.light;
    const D = palette.dark;
    gl.uniform3fv(u.uLPrimary, hexToVec3(L.accent.primary));
    gl.uniform3fv(u.uLPrimaryStrong, hexToVec3(L.accent.primaryStrong));
    gl.uniform3fv(u.uLPrimaryLight, hexToVec3(L.accent.primaryLight));
    gl.uniform3fv(u.uLSecondary, hexToVec3(L.accent.secondary));
    gl.uniform3fv(u.uLSecondaryStrong, hexToVec3(L.accent.secondaryStrong));
    gl.uniform3fv(u.uLHighlight, hexToVec3(L.accent.highlight));
    gl.uniform3fv(u.uLMetal, hexToVec3(L.ornament.metal));

    gl.uniform3fv(u.uDPrimary, hexToVec3(D.accent.primary));
    gl.uniform3fv(u.uDPrimaryStrong, hexToVec3(D.accent.primaryStrong));
    gl.uniform3fv(u.uDPrimaryLight, hexToVec3(D.accent.primaryLight));
    gl.uniform3fv(u.uDSecondary, hexToVec3(D.accent.secondary));
    gl.uniform3fv(u.uDSecondaryStrong, hexToVec3(D.accent.secondaryStrong));
    gl.uniform3fv(u.uDHighlight, hexToVec3(D.accent.highlight));
    gl.uniform3fv(u.uDMetal, hexToVec3(D.ornament.metal));

    gl.drawArrays(gl.TRIANGLES, 0, 6);
    const ctx2d = target.getContext('2d');
    if (!ctx2d) return false;
    ctx2d.drawImage(this.offscreen, 0, 0, w, h);
    return true;
  }
}

let cachedEngine: SharedMotifWebGLEngine | null | undefined;

export function getSharedMotifEngine(): SharedMotifWebGLEngine | null {
  if (cachedEngine === undefined) {
    cachedEngine = SharedMotifWebGLEngine.create();
  }
  return cachedEngine;
}
