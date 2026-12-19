// Procedural real-world scalar kernel corpus for SLP SIMD128 vectorization.

import {
  OP_ABS_F32,
  OP_ADD_F32,
  OP_ADD_I32,
  OP_AND_I32,
  OP_DIV_F32,
  OP_FTOI_SAT,
  OP_ITOF,
  OP_MAX_F32,
  OP_MAX_I32,
  OP_MIN_F32,
  OP_MIN_I32,
  OP_MUL_F32,
  OP_MUL_I32,
  OP_NEG_F32,
  OP_OR_I32,
  OP_SHL_I32,
  OP_SHR_I32,
  OP_SUB_F32,
  OP_SUB_I32,
  OP_XOR_I32,
  TY_F32,
  TY_I32,
  emitBinary,
  emitConstF32,
  emitConstI32,
  emitLoadF32,
  emitLoadI32,
  emitStoreF32,
  emitStoreI32,
  emitUnary,
  irReset,
} from "./ir";

export const NUM_KERNELS: i32 = 10;

export function kernelIsFloat(k: i32): bool {
  return k != 4 && k != 6 && k != 8;
}

/**
 * Populates IR bank 0 with one of 10 realistic unrolled scalar computational kernels.
 */
export function buildKernel(k: i32): void {
  irReset(0);

  if (k == 0) {
    // Kernel 0: 4x4 Matrix-Vector multiply (unrolled 4 rows, splatted vector elements + consecutive matrix cols)
    const vx = emitLoadF32(0, 1, 0);
    const vy = emitLoadF32(0, 1, 4);
    const vz = emitLoadF32(0, 1, 8);
    const vw = emitLoadF32(0, 1, 12);
    for (let block: i32 = 0; block < 4; block++) {
      const boff = block * 16;
      for (let lane: i32 = 0; lane < 4; lane++) {
        const off = boff + lane * 4;
        const m0 = emitLoadF32(0, 0, off);
        const m1 = emitLoadF32(0, 2, off);
        const m2 = emitLoadF32(0, 3, off);
        const m3 = emitLoadF32(0, 4, off);
        const p0 = emitBinary(0, OP_MUL_F32, TY_F32, m0, vx);
        const p1 = emitBinary(0, OP_MUL_F32, TY_F32, m1, vy);
        const p2 = emitBinary(0, OP_MUL_F32, TY_F32, m2, vz);
        const p3 = emitBinary(0, OP_MUL_F32, TY_F32, m3, vw);
        const s01 = emitBinary(0, OP_ADD_F32, TY_F32, p0, p1);
        const s23 = emitBinary(0, OP_ADD_F32, TY_F32, p2, p3);
        const sum = emitBinary(0, OP_ADD_F32, TY_F32, s01, s23);
        emitStoreF32(0, sum, 6, off);
      }
    }
  } else if (k == 1) {
    // Kernel 1: RGBA premultiplied alpha + gamma clamp (abs, min, max, mul, add, splat alpha)
    const zero = emitConstF32(0, 0.0);
    const one = emitConstF32(0, 1.0);
    const bias = emitConstF32(0, 0.125);
    for (let px: i32 = 0; px < 6; px++) {
      const off = px * 16;
      const alpha = emitLoadF32(0, 2, px * 4);
      for (let c: i32 = 0; c < 4; c++) {
        const src = emitLoadF32(0, 0, off + c * 4);
        const dst = emitLoadF32(0, 1, off + c * 4);
        const aAbs = emitUnary(0, OP_ABS_F32, TY_F32, src);
        const premul = emitBinary(0, OP_MUL_F32, TY_F32, aAbs, alpha);
        const blend = emitBinary(0, OP_ADD_F32, TY_F32, premul, dst);
        const biased = emitBinary(0, OP_ADD_F32, TY_F32, blend, bias);
        const hi = emitBinary(0, OP_MIN_F32, TY_F32, biased, one);
        const lo = emitBinary(0, OP_MAX_F32, TY_F32, hi, zero);
        emitStoreF32(0, lo, 6, off + c * 4);
      }
    }
  } else if (k == 2) {
    // Kernel 2: 4-tap FIR audio filter with reversed tap kernel loads (exercises REVERSE_LOAD!)
    const c0 = emitLoadF32(0, 2, 0);
    const c1 = emitLoadF32(0, 2, 4);
    const c2 = emitLoadF32(0, 2, 8);
    const c3 = emitLoadF32(0, 2, 12);
    for (let blk: i32 = 0; blk < 5; blk++) {
      const baseOff = blk * 16;
      for (let lane: i32 = 0; lane < 4; lane++) {
        const revLane = 3 - lane;
        const x0 = emitLoadF32(0, 0, baseOff + revLane * 4);
        const x1 = emitLoadF32(0, 0, baseOff + revLane * 4 + 4);
        const x2 = emitLoadF32(0, 0, baseOff + revLane * 4 + 8);
        const x3 = emitLoadF32(0, 0, baseOff + revLane * 4 + 12);
        const t0 = emitBinary(0, OP_MUL_F32, TY_F32, x0, c0);
        const t1 = emitBinary(0, OP_MUL_F32, TY_F32, x1, c1);
        const t2 = emitBinary(0, OP_MUL_F32, TY_F32, x2, c2);
        const t3 = emitBinary(0, OP_MUL_F32, TY_F32, x3, c3);
        const y = emitBinary(0, OP_ADD_F32, TY_F32,
          emitBinary(0, OP_ADD_F32, TY_F32, t0, t1),
          emitBinary(0, OP_ADD_F32, TY_F32, t2, t3)
        );
        emitStoreF32(0, y, 6, baseOff + lane * 4);
      }
    }
  } else if (k == 3) {
    // Kernel 3: Complex radix-2 FFT butterfly (+,-,+,- alternating add/sub pattern!)
    for (let blk: i32 = 0; blk < 6; blk++) {
      const off = blk * 16;
      for (let lane: i32 = 0; lane < 4; lane++) {
        const a = emitLoadF32(0, 0, off + lane * 4);
        const b = emitLoadF32(0, 1, off + lane * 4);
        const w = emitLoadF32(0, 2, off + lane * 4);
        const bw = emitBinary(0, OP_MUL_F32, TY_F32, b, w);
        const op = (lane & 1) == 0 ? OP_ADD_F32 : OP_SUB_F32;
        const res = emitBinary(0, op, TY_F32, a, bw);
        emitStoreF32(0, res, 6, off + lane * 4);
      }
    }
  } else if (k == 4) {
    // Kernel 4: Integer ARX Feistel bit-mix block (add, xor, shl, shr, and, or, mul)
    const sh1 = emitConstI32(0, 5);
    const sh2 = emitConstI32(0, 3);
    const mask = emitConstI32(0, 0x0fff0fff);
    const kMul = emitConstI32(0, 0x45d9f3b);
    for (let blk: i32 = 0; blk < 6; blk++) {
      const off = blk * 16;
      for (let lane: i32 = 0; lane < 4; lane++) {
        const x = emitLoadI32(0, 0, off + lane * 4);
        const y = emitLoadI32(0, 1, off + lane * 4);
        const s1 = emitBinary(0, OP_ADD_I32, TY_I32, x, y);
        const s2 = emitBinary(0, OP_SHL_I32, TY_I32, s1, sh1);
        const s3 = emitBinary(0, OP_SHR_I32, TY_I32, s1, sh2);
        const s4 = emitBinary(0, OP_XOR_I32, TY_I32, s2, s3);
        const s5 = emitBinary(0, OP_MUL_I32, TY_I32, s4, kMul);
        const s6 = emitBinary(0, OP_AND_I32, TY_I32, s5, mask);
        const s7 = emitBinary(0, OP_OR_I32, TY_I32, s6, x);
        emitStoreI32(0, s7, 6, off + lane * 4);
      }
    }
  } else if (k == 5) {
    // Kernel 5: Commutative-scrambled ALU chains (LHS/RHS swapped on odd lanes -> tests commutative reordering!)
    const scale = emitLoadF32(0, 3, 0);
    for (let blk: i32 = 0; blk < 6; blk++) {
      const off = blk * 16;
      for (let lane: i32 = 0; lane < 4; lane++) {
        const a = emitLoadF32(0, 0, off + lane * 4);
        const b = emitLoadF32(0, 1, off + lane * 4);
        const c = emitLoadF32(0, 2, off + lane * 4);
        // Scramble operand order across lanes on commutative ops
        const p = (lane & 1) == 0
          ? emitBinary(0, OP_MUL_F32, TY_F32, a, scale)
          : emitBinary(0, OP_MUL_F32, TY_F32, scale, a);
        const q = (lane == 1 || lane == 2)
          ? emitBinary(0, OP_ADD_F32, TY_F32, b, p)
          : emitBinary(0, OP_ADD_F32, TY_F32, p, b);
        const r = (lane == 0 || lane == 3)
          ? emitBinary(0, OP_MAX_F32, TY_F32, q, c)
          : emitBinary(0, OP_MAX_F32, TY_F32, c, q);
        emitStoreF32(0, r, 6, off + lane * 4);
      }
    }
  } else if (k == 6) {
    // Kernel 6: Integer alternating add/sub + clamp (tests integer TK_ALT_ADDSUB + min/max)
    const lo = emitConstI32(0, -10000);
    const hi = emitConstI32(0, 10000);
    for (let blk: i32 = 0; blk < 6; blk++) {
      const off = blk * 16;
      for (let lane: i32 = 0; lane < 4; lane++) {
        const a = emitLoadI32(0, 0, off + lane * 4);
        const b = emitLoadI32(0, 1, off + lane * 4);
        const c = emitLoadI32(0, 2, off + lane * 4);
        const op = (lane & 1) == 0 ? OP_SUB_I32 : OP_ADD_I32;
        const d = emitBinary(0, op, TY_I32, a, b);
        const e = emitBinary(0, OP_ADD_I32, TY_I32, d, c);
        const cl1 = emitBinary(0, OP_MAX_I32, TY_I32, e, lo);
        const cl2 = emitBinary(0, OP_MIN_I32, TY_I32, cl1, hi);
        emitStoreI32(0, cl2, 6, off + lane * 4);
      }
    }
  } else if (k == 7) {
    // Kernel 7: Mixed int/float conversion & saturating quantization (ITOF -> scale/bias -> FTOI_SAT)
    const scale = emitConstF32(0, 12.5);
    const offset = emitConstF32(0, -4.25);
    for (let blk: i32 = 0; blk < 5; blk++) {
      const off = blk * 16;
      for (let lane: i32 = 0; lane < 4; lane++) {
        const raw = emitLoadI32(0, 7, off + lane * 4);
        const flt = emitUnary(0, OP_ITOF, TY_F32, raw);
        const adj = emitBinary(0, OP_ADD_F32, TY_F32, flt, offset);
        const neg = emitUnary(0, OP_NEG_F32, TY_F32, adj);
        const sc = emitBinary(0, OP_MUL_F32, TY_F32, neg, scale);
        const q = emitUnary(0, OP_FTOI_SAT, TY_I32, sc);
        emitStoreI32(0, q, 6, off + lane * 4);
      }
    }
  } else if (k == 8) {
    // Kernel 8: Strided gather + constant vector mix (tests TK_GATHER + TK_CONST_VEC + cost model)
    for (let blk: i32 = 0; blk < 5; blk++) {
      const off = blk * 16;
      for (let lane: i32 = 0; lane < 4; lane++) {
        // Non-consecutive stride-8 loads force gather on one branch, consecutive on the other
        const g = emitLoadI32(0, 0, blk * 32 + lane * 8);
        const c = emitLoadI32(0, 1, off + lane * 4);
        const kC = emitConstI32(0, (lane + 1) * 17 + blk);
        const t1 = emitBinary(0, OP_MUL_I32, TY_I32, g, kC);
        const t2 = emitBinary(0, OP_ADD_I32, TY_I32, t1, c);
        const t3 = emitBinary(0, OP_XOR_I32, TY_I32, t2, c);
        emitStoreI32(0, t3, 6, off + lane * 4);
      }
    }
  } else {
    // Kernel 9: Rational shading / division & bilinear lerp with shared subexpressions (DAG reuse!)
    const one = emitConstF32(0, 1.0);
    const eps = emitConstF32(0, 2.0);
    const t = emitLoadF32(0, 3, 4);
    const omt = emitBinary(0, OP_SUB_F32, TY_F32, one, t);
    for (let blk: i32 = 0; blk < 5; blk++) {
      const off = blk * 16;
      for (let lane: i32 = 0; lane < 4; lane++) {
        const a = emitLoadF32(0, 0, off + lane * 4);
        const b = emitLoadF32(0, 1, off + lane * 4);
        const d0 = emitUnary(0, OP_ABS_F32, TY_F32, emitLoadF32(0, 2, off + lane * 4));
        const denom = emitBinary(0, OP_ADD_F32, TY_F32, d0, eps);
        const lerp = emitBinary(
          0,
          OP_ADD_F32,
          TY_F32,
          emitBinary(0, OP_MUL_F32, TY_F32, a, omt),
          emitBinary(0, OP_MUL_F32, TY_F32, b, t)
        );
        const norm = emitBinary(0, OP_DIV_F32, TY_F32, lerp, denom);
        emitStoreF32(0, norm, 6, off + lane * 4);
      }
    }
  }
}
