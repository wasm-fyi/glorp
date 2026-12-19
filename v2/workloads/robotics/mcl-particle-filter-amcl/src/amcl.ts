import {
  INV_RES,
  LOG_LIKELIHOOD,
  MAP_H,
  MAP_RES,
  MAP_W,
  MAX_RANGE,
  NUM_BEAMS,
  OCC_GRID,
  SCAN_ANGLES,
  SCAN_RANGES,
} from "./floorplan";

export const MAX_PARTICLES: i32 = 2000;
export const MIN_PARTICLES: i32 = 120;

// Static 2000-particle SoA pose pool + double-buffered resample buffers
export const PX: usize = memory.data(2000 * 4);
export const PY: usize = memory.data(2000 * 4);
export const PTH: usize = memory.data(2000 * 4);
export const PW: usize = memory.data(2000 * 4);
export const PLOGW: usize = memory.data(2000 * 4);

const TMP_X: usize = memory.data(2000 * 4);
const TMP_Y: usize = memory.data(2000 * 4);
const TMP_TH: usize = memory.data(2000 * 4);
const CDF: usize = memory.data(2000 * 4);

// KLD 3D spatial-angular histogram bitset: 32 x 32 x 16 = 16384 bits = 2048 bytes
const KLD_BINS_BYTES: usize = 2048;
const KLD_BINS: usize = memory.data(2048);

const PI: f32 = 3.1415926535897932;
const TWO_PI: f32 = 6.2831853071795865;

@inline
function nextU32(seed: u64): u64 {
  return seed * 6364136223846793005 + 1442695040888963407;
}

@inline
function wrapAngle(a: f32): f32 {
  while (a > PI) a -= TWO_PI;
  while (a < -PI) a += TWO_PI;
  return a;
}

// Fast deterministic triangular noise ~[-amp, +amp]
class FastRng {
  state: u64;
  constructor(seed: u64) {
    this.state = seed;
  }
  unit(): f32 {
    this.state = nextU32(this.state);
    return <f32>(<u32>(this.state >> 32) & 0xFFFFFF) / <f32>16777216.0;
  }
  normalApprox(std: f32): f32 {
    // Sum of 6 uniforms - 3 gives unit variance Gaussian approximation
    let s: f32 = 0.0;
    for (let i: i32 = 0; i < 6; i++) s += this.unit();
    return (s - <f32>3.0) * <f32>1.41421356 * std;
  }
}

export function initGlobalParticles(seed: u64): i32 {
  const rng = new FastRng(seed);
  const maxCoord = <f32>MAP_W * MAP_RES;
  const invN = <f32>1.0 / <f32>MAX_PARTICLES;

  let i: i32 = 0;
  while (i < MAX_PARTICLES) {
    const x = <f32>0.5 + rng.unit() * (maxCoord - <f32>1.0);
    const y = <f32>0.5 + rng.unit() * (maxCoord - <f32>1.0);
    const gx = <i32>(x * INV_RES);
    const gy = <i32>(y * INV_RES);
    if (gx >= 1 && gx < MAP_W - 1 && gy >= 1 && gy < MAP_H - 1) {
      if (load<u8>(OCC_GRID + <usize>(gy * MAP_W + gx)) == 0) {
        const off = <usize>i << 2;
        store<f32>(PX + off, x);
        store<f32>(PY + off, y);
        store<f32>(PTH + off, (rng.unit() * <f32>2.0 - <f32>1.0) * PI);
        store<f32>(PW + off, invN);
        i++;
      }
    }
  }
  return MAX_PARTICLES;
}

// Applies odometry motion model (rot1, trans, rot2) + noise over active particle pool
export function motionUpdate(
  count: i32,
  dRot1: f32,
  dTrans: f32,
  dRot2: f32,
  rng: FastRng
): void {
  const sRot1 = <f32>0.035 + <f32>0.12 * Mathf.abs(dRot1) + <f32>0.03 * Mathf.abs(dTrans);
  const sTrans = <f32>0.035 + <f32>0.10 * Mathf.abs(dTrans);
  const sRot2 = <f32>0.030 + <f32>0.10 * Mathf.abs(dRot2) + <f32>0.02 * Mathf.abs(dTrans);

  for (let i: i32 = 0; i < count; i++) {
    const off = <usize>i << 2;
    const r1 = dRot1 + rng.normalApprox(sRot1);
    const tr = dTrans + rng.normalApprox(sTrans);
    const r2 = dRot2 + rng.normalApprox(sRot2);

    const th = load<f32>(PTH + off);
    const h = th + r1;
    store<f32>(PX + off, load<f32>(PX + off) + tr * Mathf.cos(h));
    store<f32>(PY + off, load<f32>(PY + off) + tr * Mathf.sin(h));
    store<f32>(PTH + off, wrapAngle(th + r1 + r2));
  }
}

// Evaluates LiDAR likelihood field over 4 particles at a time using SIMD128 f32x4 + i32x4_trunc_sat
export function measurementUpdateSimd(count: i32, temper: f32): void {
  const vInvRes = f32x4.splat(INV_RES);
  const vZero = i32x4.splat(0);
  const vMaxX = i32x4.splat(MAP_W - 1);
  const vMaxY = i32x4.splat(MAP_H - 1);
  const oobPenalty: f32 = -6.5;

  let maxLogW: f32 = -1e30;

  let i: i32 = 0;
  for (; i + 4 <= count; i += 4) {
    const off = <usize>i << 2;
    const vx = v128.load(PX + off);
    const vy = v128.load(PY + off);
    const vth = v128.load(PTH + off);

    let sumLog = f32x4.splat(0.0);

    for (let b: i32 = 0; b < NUM_BEAMS; b++) {
      const r = load<f32>(SCAN_RANGES + (<usize>b << 2));
      if (r >= MAX_RANGE - <f32>0.15) continue;
      const bAng = load<f32>(SCAN_ANGLES + (<usize>b << 2));
      const vr = f32x4.splat(r);
      const vang = f32x4.add(vth, f32x4.splat(bAng));

      // Compute cos/sin for 4 lanes
      const a0 = f32x4.extract_lane(vang, 0);
      const a1 = f32x4.extract_lane(vang, 1);
      const a2 = f32x4.extract_lane(vang, 2);
      const a3 = f32x4.extract_lane(vang, 3);

      let vcos = f32x4.splat(Mathf.cos(a0));
      vcos = f32x4.replace_lane(vcos, 1, Mathf.cos(a1));
      vcos = f32x4.replace_lane(vcos, 2, Mathf.cos(a2));
      vcos = f32x4.replace_lane(vcos, 3, Mathf.cos(a3));

      let vsin = f32x4.splat(Mathf.sin(a0));
      vsin = f32x4.replace_lane(vsin, 1, Mathf.sin(a1));
      vsin = f32x4.replace_lane(vsin, 2, Mathf.sin(a2));
      vsin = f32x4.replace_lane(vsin, 3, Mathf.sin(a3));

      const hx = f32x4.add(vx, f32x4.mul(vr, vcos));
      const hy = f32x4.add(vy, f32x4.mul(vr, vsin));

      const gx = i32x4.trunc_sat_f32x4_s(f32x4.mul(hx, vInvRes));
      const gy = i32x4.trunc_sat_f32x4_s(f32x4.mul(hy, vInvRes));

      const inX = v128.and(i32x4.ge_s(gx, vZero), i32x4.le_s(gx, vMaxX));
      const inY = v128.and(i32x4.ge_s(gy, vZero), i32x4.le_s(gy, vMaxY));
      const mask = i32x4.bitmask(v128.and(inX, inY));

      let l0 = oobPenalty, l1 = oobPenalty, l2 = oobPenalty, l3 = oobPenalty;
      if ((mask & 1) != 0) {
        const idx = i32x4.extract_lane(gy, 0) * MAP_W + i32x4.extract_lane(gx, 0);
        l0 = load<f32>(LOG_LIKELIHOOD + (<usize>idx << 2));
      }
      if ((mask & 2) != 0) {
        const idx = i32x4.extract_lane(gy, 1) * MAP_W + i32x4.extract_lane(gx, 1);
        l1 = load<f32>(LOG_LIKELIHOOD + (<usize>idx << 2));
      }
      if ((mask & 4) != 0) {
        const idx = i32x4.extract_lane(gy, 2) * MAP_W + i32x4.extract_lane(gx, 2);
        l2 = load<f32>(LOG_LIKELIHOOD + (<usize>idx << 2));
      }
      if ((mask & 8) != 0) {
        const idx = i32x4.extract_lane(gy, 3) * MAP_W + i32x4.extract_lane(gx, 3);
        l3 = load<f32>(LOG_LIKELIHOOD + (<usize>idx << 2));
      }

      let vll = f32x4.splat(l0);
      vll = f32x4.replace_lane(vll, 1, l1);
      vll = f32x4.replace_lane(vll, 2, l2);
      vll = f32x4.replace_lane(vll, 3, l3);
      sumLog = f32x4.add(sumLog, vll);
    }

    // Penalize particles inside occupied cells
    for (let k: i32 = 0; k < 4; k++) {
      const idxP = i + k;
      const pOff = <usize>idxP << 2;
      const px = load<f32>(PX + pOff);
      const py = load<f32>(PY + pOff);
      const gx = <i32>(px * INV_RES);
      const gy = <i32>(py * INV_RES);
      let lw: f32 = 0.0;
      if (k == 0) lw = f32x4.extract_lane(sumLog, 0);
      else if (k == 1) lw = f32x4.extract_lane(sumLog, 1);
      else if (k == 2) lw = f32x4.extract_lane(sumLog, 2);
      else lw = f32x4.extract_lane(sumLog, 3);

      if (gx < 0 || gx >= MAP_W || gy < 0 || gy >= MAP_H || load<u8>(OCC_GRID + <usize>(gy * MAP_W + gx)) != 0) {
        lw -= <f32>25.0;
      }
      lw *= temper;
      store<f32>(PLOGW + pOff, lw);
      if (lw > maxLogW) maxLogW = lw;
    }
  }

  for (; i < count; i++) {
    const pOff = <usize>i << 2;
    const px = load<f32>(PX + pOff);
    const py = load<f32>(PY + pOff);
    const pth = load<f32>(PTH + pOff);
    let lw: f32 = 0.0;
    for (let b: i32 = 0; b < NUM_BEAMS; b++) {
      const r = load<f32>(SCAN_RANGES + (<usize>b << 2));
      if (r >= MAX_RANGE - <f32>0.15) continue;
      const ang = pth + load<f32>(SCAN_ANGLES + (<usize>b << 2));
      const gx = <i32>((px + r * Mathf.cos(ang)) * INV_RES);
      const gy = <i32>((py + r * Mathf.sin(ang)) * INV_RES);
      if (gx >= 0 && gx < MAP_W && gy >= 0 && gy < MAP_H) {
        lw += load<f32>(LOG_LIKELIHOOD + (<usize>(gy * MAP_W + gx) << 2));
      } else {
        lw += oobPenalty;
      }
    }
    const cx = <i32>(px * INV_RES);
    const cy = <i32>(py * INV_RES);
    if (cx < 0 || cx >= MAP_W || cy < 0 || cy >= MAP_H || load<u8>(OCC_GRID + <usize>(cy * MAP_W + cx)) != 0) {
      lw -= <f32>25.0;
    }
    lw *= temper;
    store<f32>(PLOGW + pOff, lw);
    if (lw > maxLogW) maxLogW = lw;
  }

  // Normalize weights via softmax
  let sumW: f32 = 0.0;
  for (let j: i32 = 0; j < count; j++) {
    const off = <usize>j << 2;
    const w = Mathf.exp(load<f32>(PLOGW + off) - maxLogW);
    store<f32>(PW + off, w);
    sumW += w;
  }
  const invSum = sumW > <f32>1e-30 ? (<f32>1.0 / sumW) : (<f32>1.0 / <f32>count);
  for (let j: i32 = 0; j < count; j++) {
    const off = <usize>j << 2;
    store<f32>(PW + off, load<f32>(PW + off) * invSum);
  }
}

// KLD-sampling adaptive bound (Fox 2001, Wilson-Hilferty chi-square quantile approximation)
function kldSampleBound(kBins: i32): i32 {
  if (kBins <= 1) return MIN_PARTICLES;
  const eps: f32 = 0.035;
  const z: f32 = 2.3263; // 99% quantile
  const km1 = <f32>(kBins - 1);
  const twoOver9k = <f32>2.0 / (<f32>9.0 * km1);
  const term = <f32>1.0 - twoOver9k + Mathf.sqrt(twoOver9k) * z;
  const n = <i32>Mathf.ceil((km1 / (<f32>2.0 * eps)) * term * term * term);
  if (n < MIN_PARTICLES) return MIN_PARTICLES;
  if (n > MAX_PARTICLES) return MAX_PARTICLES;
  return n;
}

// Performs KLD-adaptive low-variance systematic resampling
export function kldResample(count: i32, rng: FastRng): i32 {
  // Build cumulative distribution
  let acc: f32 = 0.0;
  for (let i: i32 = 0; i < count; i++) {
    acc += load<f32>(PW + (<usize>i << 2));
    store<f32>(CDF + (<usize>i << 2), acc);
  }
  store<f32>(CDF + (<usize>(count - 1) << 2), <f32>1.0);

  // Clear 3D spatial-angular KLD histogram bitset with bulk-memory fill
  memory.fill(KLD_BINS, 0, KLD_BINS_BYTES);

  // Determine adaptive target particle count by drawing stratified samples and counting bins
  // First pass: draw up to MAX_PARTICLES using low-variance golden-ratio stratified pointer
  let kBins: i32 = 0;
  let newCount: i32 = 0;
  let targetN: i32 = MAX_PARTICLES;
  let u: f32 = rng.unit();
  const phiInv: f32 = 0.61803398875;

  for (let m: i32 = 0; m < MAX_PARTICLES; m++) {
    u += phiInv;
    if (u >= <f32>1.0) u -= <f32>1.0;

    // Binary search CDF
    let lo: i32 = 0;
    let hi: i32 = count - 1;
    while (lo < hi) {
      const mid = (lo + hi) >> 1;
      if (load<f32>(CDF + (<usize>mid << 2)) < u) lo = mid + 1;
      else hi = mid;
    }

    const srcOff = <usize>lo << 2;
    const x = load<f32>(PX + srcOff);
    const y = load<f32>(PY + srcOff);
    const th = load<f32>(PTH + srcOff);

    const dstOff = <usize>newCount << 2;
    store<f32>(TMP_X + dstOff, x);
    store<f32>(TMP_Y + dstOff, y);
    store<f32>(TMP_TH + dstOff, th);
    newCount++;

    // Discretize into 0.8m x 0.8m x 22.5deg bin -> 32 x 32 x 16
    let bx = <i32>(x * <f32>1.25);
    let by = <i32>(y * <f32>1.25);
    if (bx < 0) bx = 0; else if (bx > 31) bx = 31;
    if (by < 0) by = 0; else if (by > 31) by = 31;
    let bth = <i32>(((th + PI) / TWO_PI) * <f32>16.0) & 15;

    const binId = ((bth << 10) | (by << 5) | bx);
    const bytePtr = KLD_BINS + <usize>(binId >> 3);
    const bitIdx: i32 = binId & 7;
    const bitMask: u8 = <u8>(<i32>1 << bitIdx);
    const prev = load<u8>(bytePtr);
    if ((prev & bitMask) == 0) {
      store<u8>(bytePtr, <u8>(prev | bitMask));
      kBins++;
      targetN = kldSampleBound(kBins);
    }

    if (newCount >= targetN && newCount >= MIN_PARTICLES) {
      break;
    }
  }

  // Copy back using bulk-memory copy and assign uniform weights
  const copyBytes = <usize>newCount << 2;
  memory.copy(PX, TMP_X, copyBytes);
  memory.copy(PY, TMP_Y, copyBytes);
  memory.copy(PTH, TMP_TH, copyBytes);

  const wUniform = <f32>1.0 / <f32>newCount;
  for (let i: i32 = 0; i < newCount; i++) {
    store<f32>(PW + (<usize>i << 2), wUniform);
  }
  return newCount;
}

export class PoseEstimate {
  x: f32 = 0.0;
  y: f32 = 0.0;
  th: f32 = 0.0;
}

export function estimateWeightedPose(count: i32): PoseEstimate {
  let sx: f32 = 0.0;
  let sy: f32 = 0.0;
  let sc: f32 = 0.0;
  let ss: f32 = 0.0;

  for (let i: i32 = 0; i < count; i++) {
    const off = <usize>i << 2;
    const w = load<f32>(PW + off);
    sx += w * load<f32>(PX + off);
    sy += w * load<f32>(PY + off);
    const th = load<f32>(PTH + off);
    sc += w * Mathf.cos(th);
    ss += w * Mathf.sin(th);
  }

  const out = new PoseEstimate();
  out.x = sx;
  out.y = sy;
  out.th = Mathf.atan2(ss, sc);
  return out;
}

export { FastRng, wrapAngle };
