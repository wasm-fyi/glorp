export const SEQ_LEN: i32 = 128;
export const N_HEADS: i32 = 8;
export const HEAD_DIM: i32 = 64;
export const HALF_DIM: i32 = 32;

const TABLE_ELEMS: i32 = SEQ_LEN * HALF_DIM;
const TENSOR_ELEMS: i32 = SEQ_LEN * N_HEADS * HEAD_DIM;

// Static memory.data buffers (zero heap allocations, 100% idempotent)
export const COS_HALF_PTR: usize = memory.data(TABLE_ELEMS * 4);
export const SIN_HALF_PTR: usize = memory.data(TABLE_ELEMS * 4);
export const COS_INTER_PTR: usize = memory.data(SEQ_LEN * HEAD_DIM * 4);
export const SIN_INTER_PTR: usize = memory.data(SEQ_LEN * HEAD_DIM * 4);
export const Q_PTR: usize = memory.data(TENSOR_ELEMS * 4);
export const K_PTR: usize = memory.data(TENSOR_ELEMS * 4);

@inline
function cosPoly(xIn: f32): f32 {
  const PI: f32 = 3.14159265358979323846;
  const TWO_PI: f32 = 6.28318530717958647692;
  const INV_TWO_PI: f32 = 0.15915494309189533577;
  let x = xIn - Mathf.floor(xIn * INV_TWO_PI + 0.5) * TWO_PI;
  if (x > PI) x -= TWO_PI;
  if (x < -PI) x += TWO_PI;
  let sign: f32 = 1.0;
  if (x > PI * 0.5) {
    x = PI - x;
    sign = -1.0;
  } else if (x < -PI * 0.5) {
    x = -PI - x;
    sign = -1.0;
  }
  const x2 = x * x;
  return sign * (1.0 + x2 * (-0.5 + x2 * (0.041666667 + x2 * (-0.0013888889 + x2 * 0.000024801587))));
}

@inline
function sinPoly(xIn: f32): f32 {
  return cosPoly(xIn - 1.5707963267948966);
}

/**
 * Builds precomputed cos/sin frequency tables for both half-split NeoX and interleaved
 * complex pair layouts, supporting NTK-aware base scaling and YaRN wavelength ramp blending.
 */
export function buildRopeTables(
  thetaBase: f32,
  ntkAlpha: f32,
  yarnScale: f32,
  origMaxPos: f32
): f32 {
  const TWO_PI: f32 = 6.28318530717958647692;
  const dF: f32 = <f32>HEAD_DIM;

  // NTK-aware base scaling: base' = base * alpha^(d / (d - 2))
  const ntkExp: f32 = dF / (dF - 2.0);
  const scaledBase: f32 = thetaBase * Mathf.pow(ntkAlpha, ntkExp);

  // YaRN frequency-band boundaries (beta_fast=32, beta_slow=1)
  const lowFreqWavelen: f32 = origMaxPos / 32.0;
  const highFreqWavelen: f32 = origMaxPos / 1.0;
  const yarnMscale: f32 = 0.1 * Mathf.log(yarnScale) + 1.0;

  for (let i: i32 = 0; i < HALF_DIM; i++) {
    const exponent: f32 = (<f32>i * 2.0) / dF;
    const baseInvFreq: f32 = 1.0 / Mathf.pow(scaledBase, exponent);
    const wavelen: f32 = TWO_PI / baseInvFreq;

    let invFreq: f32;
    if (wavelen < lowFreqWavelen) {
      invFreq = baseInvFreq;
    } else if (wavelen > highFreqWavelen) {
      invFreq = baseInvFreq / yarnScale;
    } else {
      let smooth: f32 = (origMaxPos / wavelen - 1.0) / 31.0;
      if (smooth < 0.0) smooth = 0.0;
      if (smooth > 1.0) smooth = 1.0;
      invFreq = (1.0 - smooth) * (baseInvFreq / yarnScale) + smooth * baseInvFreq;
    }

    for (let pos: i32 = 0; pos < SEQ_LEN; pos++) {
      const angle: f32 = <f32>pos * invFreq;
      const c: f32 = cosPoly(angle) * yarnMscale;
      const s: f32 = sinPoly(angle) * yarnMscale;

      const halfOff: usize = <usize>(pos * HALF_DIM + i) << 2;
      store<f32>(COS_HALF_PTR + halfOff, c);
      store<f32>(SIN_HALF_PTR + halfOff, s);

      // Duplicate each pair's (c, s) for interleaved [c0, c0, c1, c1] SIMD loads
      const interOff: usize = <usize>(pos * HEAD_DIM + i * 2) << 2;
      store<f32>(COS_INTER_PTR + interOff, c);
      store<f32>(COS_INTER_PTR + interOff + 4, c);
      store<f32>(SIN_INTER_PTR + interOff, s);
      store<f32>(SIN_INTER_PTR + interOff + 4, s);
    }
  }
  return yarnMscale;
}

/**
 * Applies GPT-NeoX half-split rotary rotation in-place using SIMD128 f32x4:
 *   x'[i]      = x[i] * cos[i] - x[i + D/2] * sin[i]
 *   x'[i+D/2]  = x[i + D/2] * cos[i] + x[i] * sin[i]
 */
export function applyRopeNeoX(tensorPtr: usize): void {
  const headStrideBytes: usize = <usize>HEAD_DIM << 2;
  const halfStrideBytes: usize = <usize>HALF_DIM << 2;

  for (let pos: i32 = 0; pos < SEQ_LEN; pos++) {
    const tblBase: usize = <usize>(pos * HALF_DIM) << 2;
    const posBase: usize = tensorPtr + (<usize>(pos * N_HEADS * HEAD_DIM) << 2);

    for (let h: i32 = 0; h < N_HEADS; h++) {
      const xLoBase: usize = posBase + <usize>h * headStrideBytes;
      const xHiBase: usize = xLoBase + halfStrideBytes;

      for (let i: i32 = 0; i < HALF_DIM; i += 4) {
        const off: usize = <usize>i << 2;
        const x0 = v128.load(xLoBase + off);
        const x1 = v128.load(xHiBase + off);
        const c = v128.load(COS_HALF_PTR + tblBase + off);
        const s = v128.load(SIN_HALF_PTR + tblBase + off);

        const out0 = f32x4.sub(f32x4.mul(x0, c), f32x4.mul(x1, s));
        const out1 = f32x4.add(f32x4.mul(x1, c), f32x4.mul(x0, s));
        v128.store(xLoBase + off, out0);
        v128.store(xHiBase + off, out1);
      }
    }
  }
}

/**
 * Applies interleaved LLaMA/GPT-J rotary rotation in-place using SIMD128 f32x4:
 *   x'[2i]   = x[2i]*c[i] - x[2i+1]*s[i]
 *   x'[2i+1] = x[2i+1]*c[i] + x[2i]*s[i]
 */
export function applyRopeInterleaved(tensorPtr: usize): void {
  const headStrideBytes: usize = <usize>HEAD_DIM << 2;
  const signFlip = f32x4(-1.0, 1.0, -1.0, 1.0);

  for (let pos: i32 = 0; pos < SEQ_LEN; pos++) {
    const tblBase: usize = <usize>(pos * HEAD_DIM) << 2;
    const posBase: usize = tensorPtr + (<usize>(pos * N_HEADS * HEAD_DIM) << 2);

    for (let h: i32 = 0; h < N_HEADS; h++) {
      const xBase: usize = posBase + <usize>h * headStrideBytes;

      for (let i: i32 = 0; i < HEAD_DIM; i += 4) {
        const off: usize = <usize>i << 2;
        const x = v128.load(xBase + off);
        // Swap complex pairs [x0, x1, x2, x3] -> [x1, x0, x3, x2]
        const xSwap = i32x4.shuffle(x, x, 1, 0, 3, 2);
        const c = v128.load(COS_INTER_PTR + tblBase + off);
        const s = v128.load(SIN_INTER_PTR + tblBase + off);

        const xRot = f32x4.mul(xSwap, signFlip);
        const out = f32x4.add(f32x4.mul(x, c), f32x4.mul(xRot, s));
        v128.store(xBase + off, out);
      }
    }
  }
}
