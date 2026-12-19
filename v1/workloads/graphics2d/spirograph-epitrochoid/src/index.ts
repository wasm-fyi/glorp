import "./abort";
import { evalFresnel, gFresnel } from "./fresnel";
import {
  curveX,
  curveY,
  gMetrics,
  sampleEpitrochoid,
  sampleHypotrochoid,
  sampleLissajous,
  sampleEulerSpiral,
} from "./curves";

@inline
function fnv1aU64(h: u64, v: u64): u64 {
  for (let s: u32 = 0; s < 64; s += 8) {
    h ^= (v >> s) & 0xff;
    h *= 1099511628211;
  }
  return h;
}

@inline
function fabs(v: f64): f64 {
  return v < 0.0 ? -v : v;
}

function verifyGoldenMath(): bool {
  // 1. Fresnel C(0)=S(0)=0, odd symmetry, and asymptotic limit C(8)~0.5, S(8)~0.5
  evalFresnel(0.0);
  if (gFresnel.c != 0.0 || gFresnel.s != 0.0) return false;

  evalFresnel(1.0);
  const c1 = gFresnel.c;
  const s1 = gFresnel.s;
  // Known values: C(1) ~ 0.7798934, S(1) ~ 0.4382591
  if (fabs(c1 - 0.7798934003768228) > 1e-10) return false;
  if (fabs(s1 - 0.43825914739035476) > 1e-10) return false;

  // Continuity across series/quadrature boundary (1.8) and quadrature/asymptotic boundary (5.0)
  evalFresnel(1.799999);
  const cl = gFresnel.c;
  evalFresnel(1.800001);
  const cr = gFresnel.c;
  if (fabs(cl - cr) > 1e-5) return false;

  evalFresnel(4.999999);
  const cl5 = gFresnel.c;
  evalFresnel(5.000001);
  const cr5 = gFresnel.c;
  if (fabs(cl5 - cr5) > 1e-5) return false;

  // Asymptotic convergence toward (0.5, 0.5)
  evalFresnel(25.0);
  if (fabs(gFresnel.c - 0.5) > 0.02 || fabs(gFresnel.s - 0.5) > 0.02) return false;

  // 2. Hypotrochoid with R=2r and d=r degenerates to a straight line segment (Tusi couple)
  sampleHypotrochoid(40, 20, 20.0, 0.0, 0.0, 128);
  if (fabs(gMetrics.maxY - gMetrics.minY) > 1e-9) return false;
  if (fabs((gMetrics.maxX - gMetrics.minX) - 80.0) > 1e-9) return false;

  return true;
}

function hashCurveBuffer(h: u64): u64 {
  h = fnv1aU64(h, <u64>gMetrics.count);
  h = fnv1aU64(h, <u64><i64>Math.round(gMetrics.arcLength * 1024.0));
  h = fnv1aU64(h, <u64><i64>Math.round(gMetrics.turningSum * 1024.0));
  const step: i32 = gMetrics.count > 256 ? 4 : 1;
  for (let i: i32 = 0; i < gMetrics.count; i += step) {
    const qx = <u64><i64>Math.round(unchecked(curveX[i]) * 256.0);
    const qy = <u64><i64>Math.round(unchecked(curveY[i]) * 256.0);
    h = fnv1aU64(h, (qx << 32) ^ (qy & 0xffffffff));
  }
  return h;
}

export function benchmark(): u64 {
  if (!verifyGoldenMath()) {
    return 0xDEAD0001;
  }

  let h: u64 = 14695981039346656037;

  // Epitrochoid gears
  sampleEpitrochoid(52, 16, 22.0, 250.0, 250.0, 96);
  h = hashCurveBuffer(h);
  sampleEpitrochoid(75, 25, 38.0, 250.0, 250.0, 128);
  h = hashCurveBuffer(h);
  sampleEpitrochoid(63, 28, 19.5, 250.0, 250.0, 72);
  h = hashCurveBuffer(h);

  // Hypotrochoid gears (spirograph rosettes & astroid)
  sampleHypotrochoid(84, 24, 34.0, 250.0, 250.0, 96);
  h = hashCurveBuffer(h);
  sampleHypotrochoid(96, 36, 48.0, 250.0, 250.0, 96);
  h = hashCurveBuffer(h);
  sampleHypotrochoid(100, 25, 25.0, 250.0, 250.0, 128);
  h = hashCurveBuffer(h);

  // Lissajous figures
  sampleLissajous(180.0, 140.0, 3, 4, Math.PI / 4.0, 250.0, 250.0, 512);
  h = hashCurveBuffer(h);
  sampleLissajous(160.0, 160.0, 5, 7, Math.PI / 3.0, 250.0, 250.0, 768);
  h = hashCurveBuffer(h);

  // Euler Cornu spirals across all Fresnel regimes ([-6.5, +6.5] and [-2.2, +2.2])
  sampleEulerSpiral(-6.5, 6.5, 220.0, 250.0, 250.0, 768);
  h = hashCurveBuffer(h);
  sampleEulerSpiral(-2.2, 2.2, 300.0, 250.0, 250.0, 384);
  h = hashCurveBuffer(h);

  return h;
}
