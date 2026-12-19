export const VPIN_WINDOW: i32 = 50;
export const RING_STRIDE: i32 = 52; // padded to multiple of 4 for SIMD128 f32x4
const VOL_HIST_LEN: i32 = 32;

// Static zero-allocation buffers
const BUCKET_BUY: usize = memory.data(RING_STRIDE * 4);
const BUCKET_SELL: usize = memory.data(RING_STRIDE * 4);
const DP_HIST: usize = memory.data(VOL_HIST_LEN * 4);

let gHead: i32 = 0;
let gFilled: i32 = 0;
let gCurBuy: f32 = 0.0;
let gCurSell: f32 = 0.0;
let gCurFill: f32 = 0.0;
let gBucketSize: f32 = 2500.0;
let gPrevPrice: f32 = 0.0;
let gDpIdx: i32 = 0;
let gDpCount: i32 = 0;
let gAlerts: u32 = 0;
let gSevereAlerts: u32 = 0;
let gLastVpin: f32 = 0.0;
let gMaxVpin: f32 = 0.0;

export function vpinReset(bucketSize: f32, initPrice: f32): void {
  gHead = 0;
  gFilled = 0;
  gCurBuy = 0.0;
  gCurSell = 0.0;
  gCurFill = 0.0;
  gBucketSize = bucketSize;
  gPrevPrice = initPrice;
  gDpIdx = 0;
  gDpCount = 0;
  gAlerts = 0;
  gSevereAlerts = 0;
  gLastVpin = 0.0;
  gMaxVpin = 0.0;
  memory.fill(BUCKET_BUY, 0, RING_STRIDE * 4);
  memory.fill(BUCKET_SELL, 0, RING_STRIDE * 4);
  memory.fill(DP_HIST, 0, VOL_HIST_LEN * 4);
}

@inline
function expApprox(xIn: f32): f32 {
  let x = xIn;
  if (x > 40.0) return <f32>2.35e17;
  if (x < -40.0) return 0.0;
  const INV_LN2: f32 = 1.4426950408889634;
  const LN2: f32 = 0.6931471805599453;
  const k = <i32>Mathf.round(x * INV_LN2);
  const r = x - <f32>k * LN2;
  let poly: f32 = 1.0 + r * (1.0 + r * (0.5 + r * (<f32>0.16666667 + r * (<f32>0.041666667 + r * <f32>0.008333333))));
  if (k > 0) {
    for (let i = 0; i < k; i++) poly *= 2.0;
  } else if (k < 0) {
    for (let i = 0; i < -k; i++) poly *= 0.5;
  }
  return poly;
}

/**
 * Standard normal CDF Phi(z) using Abramowitz & Stegun 26.2.17 rational polynomial.
 * Max error < 7.5e-8.
 */
@inline
export function normCdf(zIn: f32): f32 {
  const neg = zIn < 0.0;
  const z = neg ? -zIn : zIn;
  if (z > 6.5) return neg ? <f32>0.0 : <f32>1.0;

  const p: f32 = 0.2316419;
  const b1: f32 = 0.319381530;
  const b2: f32 = -0.356563782;
  const b3: f32 = 1.781477937;
  const b4: f32 = -1.821255978;
  const b5: f32 = 1.330274429;
  const INV_SQRT_2PI: f32 = 0.3989422804014327;

  const t = <f32>1.0 / (<f32>1.0 + p * z);
  const poly = t * (b1 + t * (b2 + t * (b3 + t * (b4 + t * b5))));
  const pdf = INV_SQRT_2PI * expApprox(<f32>-0.5 * z * z);
  const cdf = <f32>1.0 - pdf * poly;
  return neg ? <f32>1.0 - cdf : cdf;
}

/**
 * SIMD128 rolling VPIN across the 50-bucket volume clock ring.
 */
export function computeRollingVpin(): f32 {
  const active = gFilled < VPIN_WINDOW ? gFilled : VPIN_WINDOW;
  if (active == 0) return 0.0;

  let acc = f32x4.splat(0.0);
  // RING_STRIDE == 52 (13 * 4 lanes); unused tail slots are zeroed
  for (let i = 0; i < RING_STRIDE; i += 4) {
    const off = <usize>i << 2;
    const vb = v128.load(BUCKET_BUY + off);
    const vs = v128.load(BUCKET_SELL + off);
    acc = f32x4.add(acc, f32x4.abs(f32x4.sub(vb, vs)));
  }

  const absImbalanceSum =
    f32x4.extract_lane(acc, 0) +
    f32x4.extract_lane(acc, 1) +
    f32x4.extract_lane(acc, 2) +
    f32x4.extract_lane(acc, 3);

  return absImbalanceSum / (<f32>active * gBucketSize);
}

@inline
function updateSigma(dp: f32): f32 {
  store<f32>(DP_HIST + (<usize>gDpIdx << 2), dp);
  gDpIdx = (gDpIdx + 1) & (VOL_HIST_LEN - 1);
  if (gDpCount < VOL_HIST_LEN) gDpCount++;

  let sumVec = f32x4.splat(0.0);
  let sqVec = f32x4.splat(0.0);
  for (let i = 0; i < VOL_HIST_LEN; i += 4) {
    const v = v128.load(DP_HIST + (<usize>i << 2));
    sumVec = f32x4.add(sumVec, v);
    sqVec = f32x4.add(sqVec, f32x4.mul(v, v));
  }
  const sum =
    f32x4.extract_lane(sumVec, 0) +
    f32x4.extract_lane(sumVec, 1) +
    f32x4.extract_lane(sumVec, 2) +
    f32x4.extract_lane(sumVec, 3);
  const sq =
    f32x4.extract_lane(sqVec, 0) +
    f32x4.extract_lane(sqVec, 1) +
    f32x4.extract_lane(sqVec, 2) +
    f32x4.extract_lane(sqVec, 3);

  const n = <f32>gDpCount;
  const mean = sum / n;
  const variance = sq / n - mean * mean;
  return variance > <f32>1.0e-8 ? Mathf.sqrt(variance) : <f32>0.01;
}

export function vpinProcessBar(price: f32, volume: f32): f32 {
  const dp = price - gPrevPrice;
  gPrevPrice = price;
  const sigma = updateSigma(dp);
  const z = dp / sigma;
  const buyFrac = normCdf(z);

  let remVol = volume;
  while (remVol > <f32>1.0e-4) {
    const room = gBucketSize - gCurFill;
    const take = remVol < room ? remVol : room;
    gCurBuy += take * buyFrac;
    gCurSell += take * (<f32>1.0 - buyFrac);
    gCurFill += take;
    remVol -= take;

    if (gCurFill >= gBucketSize - <f32>1.0e-3) {
      const slotOff = <usize>gHead << 2;
      store<f32>(BUCKET_BUY + slotOff, gCurBuy);
      store<f32>(BUCKET_SELL + slotOff, gCurSell);
      gHead += 1;
      if (gHead >= VPIN_WINDOW) gHead = 0;
      if (gFilled < VPIN_WINDOW) gFilled += 1;

      gCurBuy = 0.0;
      gCurSell = 0.0;
      gCurFill = 0.0;

      const vpin = computeRollingVpin();
      gLastVpin = vpin;
      if (vpin > gMaxVpin) gMaxVpin = vpin;
      if (gFilled >= VPIN_WINDOW) {
        if (vpin >= <f32>0.55) gAlerts++;
        if (vpin >= <f32>0.72) gSevereAlerts++;
      }
    }
  }
  return gLastVpin;
}

export function getAlerts(): u32 { return gAlerts; }
export function getSevereAlerts(): u32 { return gSevereAlerts; }
export function getMaxVpin(): f32 { return gMaxVpin; }
export function getFilledBuckets(): i32 { return gFilled; }
