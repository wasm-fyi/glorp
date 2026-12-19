// ISO 11172-3 Psychoacoustic Model II tables for 44.1 kHz, 1024-point FFT.
// All buffers are statically allocated via memory.data so runtime=stub has zero leaks.

export const FFT_N: i32 = 1024;
export const HALF_N: i32 = 512;
export const HOP_N: i32 = 576;
export const NUM_PART: i32 = 63;
export const PART_STRIDE: i32 = 64; // 16-lane aligned for v128
export const NUM_SFB: i32 = 22;     // MPEG-1 Layer III long-block scalefactor bands
export const SAMPLE_RATE: f32 = 44100.0;

// Static aligned linear memory buffers
export const HANN_PTR: usize = memory.data(FFT_N * 4);
export const TWIDDLE_COS_PTR: usize = memory.data(HALF_N * 4);
export const TWIDDLE_SIN_PTR: usize = memory.data(HALF_N * 4);

// Partition table: start bin, width, center Bark, ATH linear energy floor, normalization
export const PART_START_PTR: usize = memory.data(PART_STRIDE * 4);
export const PART_WIDTH_PTR: usize = memory.data(PART_STRIDE * 4);
export const PART_BVAL_PTR: usize = memory.data(PART_STRIDE * 4);
export const PART_ATH_PTR: usize = memory.data(PART_STRIDE * 4);
export const PART_NORM_PTR: usize = memory.data(PART_STRIDE * 4);
export const PART_TMN_PTR: usize = memory.data(PART_STRIDE * 4);

// 64 x 64 spreading-function matrix: sprd[j * 64 + i]
export const SPRD_PTR: usize = memory.data(PART_STRIDE * PART_STRIDE * 4);

// Layer-III 22 scalefactor band bin boundaries (start bin, end bin exclusive)
export const SFB_BOUNDS_PTR: usize = memory.data((NUM_SFB + 1) * 4);

// Deterministic pure-Wasm math approximations (bit-exact across V8 and Wasmtime)
@inline
export function clampF32(x: f32, lo: f32, hi: f32): f32 {
  return x < lo ? lo : (x > hi ? hi : x);
}

export function sinF32(x: f32): f32 {
  const TWO_PI: f64 = 6.283185307179586;
  const PI: f64 = 3.141592653589793;
  let d: f64 = <f64>x % TWO_PI;
  if (d > PI) d -= TWO_PI;
  if (d < -PI) d += TWO_PI;
  if (d > PI * 0.5) d = PI - d;
  else if (d < -PI * 0.5) d = -PI - d;
  const d2 = d * d;
  let term = d;
  let sum = d;
  for (let k = 1; k <= 8; k++) {
    term *= -d2 / <f64>((2 * k) * (2 * k + 1));
    sum += term;
  }
  return <f32>sum;
}

@inline
export function cosF32(x: f32): f32 {
  return sinF32(x + 1.5707963267948966);
}

export function lnF32(x: f32): f32 {
  if (x <= 0.0) return -30.0;
  let v: f64 = <f64>x;
  let e: i32 = 0;
  while (v >= 1.4142135623730951) {
    v *= 0.5;
    e++;
  }
  while (v < 0.7071067811865476) {
    v *= 2.0;
    e--;
  }
  const t = (v - 1.0) / (v + 1.0);
  const t2 = t * t;
  let term = t;
  let sum = t;
  for (let k = 1; k <= 10; k++) {
    term *= t2;
    sum += term / <f64>(2 * k + 1);
  }
  return <f32>(2.0 * sum + <f64>e * 0.6931471805599453);
}

@inline
export function log10F32(x: f32): f32 {
  return lnF32(x) * 0.4342944819032518;
}

export function expF32(x: f32): f32 {
  const c = clampF32(x, -80.0, 80.0);
  const LN2: f64 = 0.6931471805599453;
  let k: i32 = <i32>Math.floor(<f64>c / LN2 + 0.5);
  const r: f64 = <f64>c - <f64>k * LN2;
  let term: f64 = 1.0;
  let sum: f64 = 1.0;
  for (let i = 1; i <= 14; i++) {
    term *= r / <f64>i;
    sum += term;
  }
  while (k > 0) { sum *= 2.0; k--; }
  while (k < 0) { sum *= 0.5; k++; }
  return <f32>sum;
}

@inline
export function pow10F32(x: f32): f32 {
  return expF32(x * 2.302585092994046);
}

export function atan2F32(y: f32, x: f32): f32 {
  const PI: f32 = 3.141592653589793;
  if (x == 0.0 && y == 0.0) return 0.0;
  const ax = x < 0.0 ? -x : x;
  const ay = y < 0.0 ? -y : y;
  const mn = ax < ay ? ax : ay;
  const mx = ax > ay ? ax : ay;
  const a = mn / mx;
  const s = a * a;
  let r: f32 = ((-0.0464964749 * s + 0.15931422) * s - 0.327622764) * s * a + a;
  if (ay > ax) r = 1.57079637 - r;
  if (x < 0.0) r = PI - r;
  if (y < 0.0) r = -r;
  return r;
}

// Zwicker Bark frequency scale: Bark(f) = 13*atan(0.00076*f) + 3.5*atan((f/7500)^2)
function hzToBark(f: f32): f32 {
  const t1 = atan2F32(0.00076 * f, 1.0);
  const r = f / 7500.0;
  const t2 = atan2F32(r * r, 1.0);
  return 13.0 * t1 + 3.5 * t2;
}

// Terhardt Absolute Threshold of Hearing (dB SPL)
function athDb(f: f32): f32 {
  const fk = clampF32(f * <f32>0.001, <f32>0.02, <f32>20.0);
  const term1: f32 = <f32>3.64 * expF32(<f32>-0.8 * lnF32(fk));
  const diff: f32 = fk - <f32>3.3;
  const term2: f32 = <f32>-6.5 * expF32(<f32>-0.6 * diff * diff);
  const fk2: f32 = fk * fk;
  const term3: f32 = <f32>0.001 * fk2 * fk2;
  return term1 + term2 + term3;
}

// ISO 11172-3 Schroeder spreading function in Bark domain
function spreadingValue(barkJ: f32, barkI: f32): f32 {
  const dz = barkI - barkJ;
  if (dz < -6.0 || dz > 12.0) return 0.0;
  let tempx: f32;
  if (dz >= 0.0) {
    tempx = 3.0 * dz;
  } else {
    tempx = 1.5 * dz;
  }
  const tmp: f32 = tempx;
  const x: f32 = <f32>8.0 * clampF32((tmp - <f32>0.5) * (tmp - <f32>0.5) - <f32>2.0 * (tmp - <f32>0.5), <f32>-10.0, <f32>0.0);
  const tmpy: f32 = <f32>15.811389 + <f32>7.5 * (tmp + <f32>0.474) - <f32>17.5 * Mathf.sqrt(<f32>1.0 + (tmp + <f32>0.474) * (tmp + <f32>0.474));
  let db: f32;
  if (tmpy < <f32>-100.0) {
    return 0.0;
  } else {
    db = x + tmpy;
  }
  return pow10F32(db * <f32>0.1);
}

export function initTables(): void {
  const TWO_PI: f32 = 6.283185307179586;

  // 1. Hann window and FFT twiddles
  for (let n = 0; n < FFT_N; n++) {
    const w: f32 = <f32>0.5 * (<f32>1.0 - cosF32((TWO_PI * <f32>n) / <f32>(FFT_N - 1)));
    store<f32>(HANN_PTR + (<usize>n << 2), w);
  }
  for (let k = 0; k < HALF_N; k++) {
    const ang = (-TWO_PI * <f32>k) / <f32>FFT_N;
    store<f32>(TWIDDLE_COS_PTR + (<usize>k << 2), cosF32(ang));
    store<f32>(TWIDDLE_SIN_PTR + (<usize>k << 2), sinF32(ang));
  }

  // 2. Build 63 critical-band partitions covering bins 0..511 (0..22.05 kHz)
  // Low frequencies: 1 bin per partition; mid/high: progressive Bark width
  let curBin: i32 = 0;
  for (let b = 0; b < NUM_PART; b++) {
    let w: i32;
    if (b < 18) w = 1;
    else if (b < 30) w = 2;
    else if (b < 40) w = 4;
    else if (b < 50) w = 8;
    else if (b < 58) w = 16;
    else w = 32;
    if (curBin + w > HALF_N) w = HALF_N - curBin;
    if (w < 1) w = 1;

    const centerBin = <f32>curBin + 0.5 * <f32>(w - 1);
    const freqHz = (centerBin * SAMPLE_RATE) / <f32>FFT_N;
    const bark = hzToBark(freqHz);
    const ath = pow10F32((athDb(freqHz) - 96.0) * 0.1) * <f32>w * 1e6;

    store<i32>(PART_START_PTR + (<usize>b << 2), curBin);
    store<i32>(PART_WIDTH_PTR + (<usize>b << 2), w);
    store<f32>(PART_BVAL_PTR + (<usize>b << 2), bark);
    store<f32>(PART_ATH_PTR + (<usize>b << 2), ath > 1e-12 ? ath : 1e-12);
    store<f32>(PART_TMN_PTR + (<usize>b << 2), 14.5 + bark);

    curBin += w;
    if (curBin >= HALF_N) curBin = HALF_N - 1;
  }
  store<i32>(PART_WIDTH_PTR + (<usize>NUM_PART << 2), 0);

  // 3. Spreading matrix (63 x 63 stored in 64-stride row-major layout)
  memory.fill(SPRD_PTR, 0, PART_STRIDE * PART_STRIDE * 4);
  for (let i = 0; i < NUM_PART; i++) {
    const bi = load<f32>(PART_BVAL_PTR + (<usize>i << 2));
    let rowSum: f32 = 0.0;
    for (let j = 0; j < NUM_PART; j++) {
      const bj = load<f32>(PART_BVAL_PTR + (<usize>j << 2));
      const s = spreadingValue(bj, bi);
      // Store transposed so column i convolution reads contiguous j-rows or row i reads contiguous j!
      // ecb[i] = sum_j e[j] * sprd[i * 64 + j] -> contiguous v128 dot product over j!
      store<f32>(SPRD_PTR + (<usize>(i * PART_STRIDE + j) << 2), s);
      rowSum += s;
    }
    store<f32>(PART_NORM_PTR + (<usize>i << 2), rowSum > 1e-9 ? 1.0 / rowSum : 1.0);
  }

  // 4. MPEG-1 Layer III 44.1 kHz 22 scalefactor band bin boundaries (mapped to 512 FFT bins)
  const bounds: StaticArray<i32> = [
    0, 4, 8, 12, 16, 20, 24, 30, 36, 44, 52, 62,
    74, 90, 110, 134, 162, 196, 238, 288, 342, 418, 512
  ];
  for (let s = 0; s <= NUM_SFB; s++) {
    store<i32>(SFB_BOUNDS_PTR + (<usize>s << 2), unchecked(bounds[s]));
  }
}
