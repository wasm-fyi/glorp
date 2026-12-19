import "./abort";
import {
  D_MODEL,
  PROJ_OUT_BUF,
  SEQ_LEN,
  X_BUF,
  initMhsaModel,
  runMhsaForward,
} from "./mhsa";

const QUANT_BUF: usize = memory.data(SEQ_LEN * D_MODEL * 4);

export function benchmark(): u64 {
  initMhsaModel(0x4D485341_31323838);

  // Full MHSA causal pass on sequence length 128 x 8 heads
  runMhsaForward(X_BUF, PROJ_OUT_BUF);

  // Save token t=63 activation before perturbing future token t=96
  const CHECK_TOK: i32 = 63;
  const checkOff = <usize>(CHECK_TOK * D_MODEL) << 2;
  let prefixSumBefore: f32 = 0.0;
  for (let d: i32 = 0; d < D_MODEL; d++) {
    prefixSumBefore += load<f32>(PROJ_OUT_BUF + checkOff + (<usize>d << 2));
  }

  // Perturb future token t=96 and verify causal masking keeps t=63 unchanged
  const futOff = <usize>(96 * D_MODEL) << 2;
  for (let d: i32 = 0; d < D_MODEL; d++) {
    const p = X_BUF + futOff + (<usize>d << 2);
    store<f32>(p, load<f32>(p) + <f32>2.5);
  }
  runMhsaForward(X_BUF, PROJ_OUT_BUF);

  let prefixSumAfter: f32 = 0.0;
  for (let d: i32 = 0; d < D_MODEL; d++) {
    prefixSumAfter += load<f32>(PROJ_OUT_BUF + checkOff + (<usize>d << 2));
  }
  if (Mathf.abs(prefixSumAfter - prefixSumBefore) > <f32>1e-5) {
    return 0xDEAD0001;
  }

  // Quantize output tensor via SIMD128 saturating float-to-int and hash
  const totalElems = SEQ_LEN * D_MODEL;
  const scale = f32x4.splat(100000.0);
  const lo = f32x4.splat(-1000000000.0);
  const hi = f32x4.splat(1000000000.0);
  for (let i: i32 = 0; i < totalElems; i += 4) {
    const off = <usize>i << 2;
    const v = f32x4.mul(v128.load(PROJ_OUT_BUF + off), scale);
    const clamped = f32x4.min(f32x4.max(v, lo), hi);
    v128.store(QUANT_BUF + off, i32x4.trunc_sat_f32x4_s(clamped));
  }

  let h: u64 = 14695981039346656037;
  for (let i: i32 = 0; i < totalElems; i++) {
    const q = load<u32>(QUANT_BUF + (<usize>i << 2));
    h ^= <u64>q;
    h *= 1099511628211;
  }
  return h;
}
