// Native Wasm SIMD128 + Scalar IR Interpreter for dual-oracle verification
// of original scalar IR vs SLP-vectorized simd128 IR.

import {
  MAX_INSTS,
  OP_ABS_F32,
  OP_ADD_F32,
  OP_ADD_I32,
  OP_AND_I32,
  OP_CONST_F32,
  OP_CONST_I32,
  OP_DIV_F32,
  OP_FTOI_SAT,
  OP_ITOF,
  OP_LOAD_F32,
  OP_LOAD_I32,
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
  OP_STORE_F32,
  OP_STORE_I32,
  OP_SUB_F32,
  OP_SUB_I32,
  OP_VABS_F32X4,
  OP_VADD_F32X4,
  OP_VADD_I32X4,
  OP_VAND_I32X4,
  OP_VBUILD_F32X4,
  OP_VBUILD_I32X4,
  OP_VCONST_F32X4,
  OP_VCONST_I32X4,
  OP_VDIV_F32X4,
  OP_VEXTRACT_F32,
  OP_VEXTRACT_I32,
  OP_VFTOI_SAT_4,
  OP_VITOF_4,
  OP_VLOAD_F32X4,
  OP_VLOAD_I32X4,
  OP_VMAX_F32X4,
  OP_VMAX_I32X4,
  OP_VMIN_F32X4,
  OP_VMIN_I32X4,
  OP_VMUL_F32X4,
  OP_VMUL_I32X4,
  OP_VNEG_F32X4,
  OP_VOR_I32X4,
  OP_VSHL_I32X4,
  OP_VSHR_I32X4,
  OP_VSHUFFLE_ALT,
  OP_VSHUFFLE_REV,
  OP_VSPLAT_F32X4,
  OP_VSPLAT_I32X4,
  OP_VSTORE_F32X4,
  OP_VSTORE_I32X4,
  OP_VSUB_F32X4,
  OP_VSUB_I32X4,
  OP_VXOR_I32X4,
  OP_XOR_I32,
  VCONST_POOL,
  getArg0,
  getArg1,
  getArg2,
  getArg3,
  getImm0,
  getImm1,
  getOp,
  irLen,
} from "./ir";

export const NUM_BASES: i32 = 8;
export const BASE_BYTES: i32 = 256;
export const MEM_TOTAL_BYTES: i32 = NUM_BASES * BASE_BYTES;

const MEM_SCALAR_RAW: usize = memory.data(MEM_TOTAL_BYTES + 16);
const MEM_VECTOR_RAW: usize = memory.data(MEM_TOTAL_BYTES + 16);
export const MEM_SCALAR: usize = (MEM_SCALAR_RAW + 15) & ~15;
export const MEM_VECTOR: usize = (MEM_VECTOR_RAW + 15) & ~15;

// 16 bytes per SSA value (scalar stored in lane 0, vector stored as full v128)
const REGS_RAW: usize = memory.data(MAX_INSTS * 16 + 16);
const REGS: usize = (REGS_RAW + 15) & ~15;

@inline function regPtr(id: i32): usize { return REGS + (<usize>id << 4); }
@inline function regI32(id: i32): i32 { return load<i32>(regPtr(id)); }
@inline function regF32(id: i32): f32 { return load<f32>(regPtr(id)); }
@inline function regV128(id: i32): v128 { return v128.load(regPtr(id)); }

@inline function setRegI32(id: i32, v: i32): void { store<i32>(regPtr(id), v); }
@inline function setRegF32(id: i32, v: f32): void { store<f32>(regPtr(id), v); }
@inline function setRegV128(id: i32, v: v128): void { v128.store(regPtr(id), v); }

@inline function memAddr(memBase: usize, baseId: i32, byteOffset: i32): usize {
  return memBase + <usize>(baseId * BASE_BYTES + byteOffset);
}

/**
 * Deterministic PRNG initialization of both guest memories (identical before each run).
 */
export function initMemories(seed: u32, floatMode: bool): void {
  let s: u32 = seed ^ 0x9e3779b9;
  for (let b: i32 = 0; b < NUM_BASES; b++) {
    for (let off: i32 = 0; off < BASE_BYTES; off += 4) {
      s ^= s << 13;
      s ^= s >> 17;
      s ^= s << 5;
      const addrS = memAddr(MEM_SCALAR, b, off);
      const addrV = memAddr(MEM_VECTOR, b, off);
      if (floatMode && b < 6) {
        // Well-conditioned finite float values in [-16.0, +16.0] avoiding NaN/Inf/subnormals
        const q: i32 = <i32>(s & 0x3ff) - 512;
        const fv: f32 = <f32>q * 0.03125 + (q == 0 ? 0.25 : 0.0);
        store<f32>(addrS, fv);
        store<f32>(addrV, fv);
      } else {
        const iv: i32 = <i32>(s & 0xffff) - 32768;
        store<i32>(addrS, iv);
        store<i32>(addrV, iv);
      }
    }
  }
}

export function executeIR(bank: i32, memBase: usize): void {
  const n = irLen(bank);
  for (let i: i32 = 0; i < n; i++) {
    const op = getOp(bank, i);
    const a0 = getArg0(bank, i);
    const a1 = getArg1(bank, i);
    const imm0 = getImm0(bank, i);
    const imm1 = getImm1(bank, i);

    if (op == OP_CONST_I32) {
      setRegI32(i, imm0);
    } else if (op == OP_CONST_F32) {
      setRegI32(i, imm0);
    } else if (op == OP_LOAD_I32) {
      setRegI32(i, load<i32>(memAddr(memBase, imm0, imm1)));
    } else if (op == OP_LOAD_F32) {
      setRegF32(i, load<f32>(memAddr(memBase, imm0, imm1)));
    } else if (op == OP_STORE_I32) {
      store<i32>(memAddr(memBase, imm0, imm1), regI32(a0));
    } else if (op == OP_STORE_F32) {
      store<f32>(memAddr(memBase, imm0, imm1), regF32(a0));
    } else if (op == OP_ADD_I32) {
      setRegI32(i, regI32(a0) + regI32(a1));
    } else if (op == OP_SUB_I32) {
      setRegI32(i, regI32(a0) - regI32(a1));
    } else if (op == OP_MUL_I32) {
      setRegI32(i, regI32(a0) * regI32(a1));
    } else if (op == OP_AND_I32) {
      setRegI32(i, regI32(a0) & regI32(a1));
    } else if (op == OP_OR_I32) {
      setRegI32(i, regI32(a0) | regI32(a1));
    } else if (op == OP_XOR_I32) {
      setRegI32(i, regI32(a0) ^ regI32(a1));
    } else if (op == OP_SHL_I32) {
      setRegI32(i, regI32(a0) << (regI32(a1) & 31));
    } else if (op == OP_SHR_I32) {
      setRegI32(i, <i32>(<u32>regI32(a0) >> (<u32>regI32(a1) & 31)));
    } else if (op == OP_MIN_I32) {
      const x = regI32(a0); const y = regI32(a1);
      setRegI32(i, x < y ? x : y);
    } else if (op == OP_MAX_I32) {
      const x = regI32(a0); const y = regI32(a1);
      setRegI32(i, x > y ? x : y);
    } else if (op == OP_ADD_F32) {
      setRegF32(i, regF32(a0) + regF32(a1));
    } else if (op == OP_SUB_F32) {
      setRegF32(i, regF32(a0) - regF32(a1));
    } else if (op == OP_MUL_F32) {
      setRegF32(i, regF32(a0) * regF32(a1));
    } else if (op == OP_DIV_F32) {
      setRegF32(i, regF32(a0) / regF32(a1));
    } else if (op == OP_MIN_F32) {
      setRegF32(i, Mathf.min(regF32(a0), regF32(a1)));
    } else if (op == OP_MAX_F32) {
      setRegF32(i, Mathf.max(regF32(a0), regF32(a1)));
    } else if (op == OP_ABS_F32) {
      setRegF32(i, Mathf.abs(regF32(a0)));
    } else if (op == OP_NEG_F32) {
      setRegF32(i, -regF32(a0));
    } else if (op == OP_ITOF) {
      setRegF32(i, <f32>regI32(a0));
    } else if (op == OP_FTOI_SAT) {
      // Uses Wasm saturating float-to-int conversion via i32x4.trunc_sat_f32x4_s for exact parity
      const v = i32x4.trunc_sat_f32x4_s(f32x4.splat(regF32(a0)));
      setRegI32(i, i32x4.extract_lane(v, 0));
    }
    // --- Native Wasm SIMD128 instructions ---
    else if (op == OP_VCONST_I32X4 || op == OP_VCONST_F32X4) {
      setRegV128(i, v128.load(VCONST_POOL + (<usize>imm0 << 4)));
    } else if (op == OP_VLOAD_I32X4 || op == OP_VLOAD_F32X4) {
      setRegV128(i, v128.load(memAddr(memBase, imm0, imm1)));
    } else if (op == OP_VSTORE_I32X4 || op == OP_VSTORE_F32X4) {
      v128.store(memAddr(memBase, imm0, imm1), regV128(a0));
    } else if (op == OP_VSPLAT_I32X4) {
      setRegV128(i, i32x4.splat(regI32(a0)));
    } else if (op == OP_VSPLAT_F32X4) {
      setRegV128(i, f32x4.splat(regF32(a0)));
    } else if (op == OP_VBUILD_I32X4) {
      const a2 = getArg2(bank, i);
      const a3 = getArg3(bank, i);
      setRegV128(i, i32x4(regI32(a0), regI32(a1), regI32(a2), regI32(a3)));
    } else if (op == OP_VBUILD_F32X4) {
      const a2 = getArg2(bank, i);
      const a3 = getArg3(bank, i);
      setRegV128(i, f32x4(regF32(a0), regF32(a1), regF32(a2), regF32(a3)));
    } else if (op == OP_VEXTRACT_I32 || op == OP_VEXTRACT_F32) {
      const v = regV128(a0);
      let laneVal: i32 = 0;
      if (imm0 == 0) laneVal = i32x4.extract_lane(v, 0);
      else if (imm0 == 1) laneVal = i32x4.extract_lane(v, 1);
      else if (imm0 == 2) laneVal = i32x4.extract_lane(v, 2);
      else laneVal = i32x4.extract_lane(v, 3);
      setRegI32(i, laneVal);
    } else if (op == OP_VSHUFFLE_REV) {
      const v = regV128(a0);
      setRegV128(i, i32x4.shuffle(v, v, 3, 2, 1, 0));
    } else if (op == OP_VSHUFFLE_ALT) {
      const va = regV128(a0);
      const vb = regV128(a1);
      if (imm0 == 10) {
        // 0b1010: [add0, sub1, add2, sub3]
        setRegV128(i, i32x4.shuffle(va, vb, 0, 5, 2, 7));
      } else {
        // 0b0101: [sub0, add1, sub2, add3]
        setRegV128(i, i32x4.shuffle(va, vb, 4, 1, 6, 3));
      }
    } else if (op == OP_VADD_I32X4) {
      setRegV128(i, i32x4.add(regV128(a0), regV128(a1)));
    } else if (op == OP_VSUB_I32X4) {
      setRegV128(i, i32x4.sub(regV128(a0), regV128(a1)));
    } else if (op == OP_VMUL_I32X4) {
      setRegV128(i, i32x4.mul(regV128(a0), regV128(a1)));
    } else if (op == OP_VAND_I32X4) {
      setRegV128(i, v128.and(regV128(a0), regV128(a1)));
    } else if (op == OP_VOR_I32X4) {
      setRegV128(i, v128.or(regV128(a0), regV128(a1)));
    } else if (op == OP_VXOR_I32X4) {
      setRegV128(i, v128.xor(regV128(a0), regV128(a1)));
    } else if (op == OP_VSHL_I32X4) {
      const lhs = regV128(a0);
      const rhs = regV128(a1);
      const s0 = i32x4.extract_lane(rhs, 0) & 31;
      const s1 = i32x4.extract_lane(rhs, 1) & 31;
      const s2 = i32x4.extract_lane(rhs, 2) & 31;
      const s3 = i32x4.extract_lane(rhs, 3) & 31;
      if (s0 == s1 && s1 == s2 && s2 == s3) {
        setRegV128(i, i32x4.shl(lhs, s0));
      } else {
        setRegV128(
          i,
          i32x4(
            i32x4.extract_lane(lhs, 0) << s0,
            i32x4.extract_lane(lhs, 1) << s1,
            i32x4.extract_lane(lhs, 2) << s2,
            i32x4.extract_lane(lhs, 3) << s3
          )
        );
      }
    } else if (op == OP_VSHR_I32X4) {
      const lhs = regV128(a0);
      const rhs = regV128(a1);
      const s0 = i32x4.extract_lane(rhs, 0) & 31;
      const s1 = i32x4.extract_lane(rhs, 1) & 31;
      const s2 = i32x4.extract_lane(rhs, 2) & 31;
      const s3 = i32x4.extract_lane(rhs, 3) & 31;
      if (s0 == s1 && s1 == s2 && s2 == s3) {
        setRegV128(i, i32x4.shr_u(lhs, s0));
      } else {
        setRegV128(
          i,
          i32x4(
            <i32>(<u32>i32x4.extract_lane(lhs, 0) >> (<u32>s0)),
            <i32>(<u32>i32x4.extract_lane(lhs, 1) >> (<u32>s1)),
            <i32>(<u32>i32x4.extract_lane(lhs, 2) >> (<u32>s2)),
            <i32>(<u32>i32x4.extract_lane(lhs, 3) >> (<u32>s3))
          )
        );
      }
    } else if (op == OP_VMIN_I32X4) {
      setRegV128(i, i32x4.min_s(regV128(a0), regV128(a1)));
    } else if (op == OP_VMAX_I32X4) {
      setRegV128(i, i32x4.max_s(regV128(a0), regV128(a1)));
    } else if (op == OP_VADD_F32X4) {
      setRegV128(i, f32x4.add(regV128(a0), regV128(a1)));
    } else if (op == OP_VSUB_F32X4) {
      setRegV128(i, f32x4.sub(regV128(a0), regV128(a1)));
    } else if (op == OP_VMUL_F32X4) {
      setRegV128(i, f32x4.mul(regV128(a0), regV128(a1)));
    } else if (op == OP_VDIV_F32X4) {
      setRegV128(i, f32x4.div(regV128(a0), regV128(a1)));
    } else if (op == OP_VMIN_F32X4) {
      setRegV128(i, f32x4.min(regV128(a0), regV128(a1)));
    } else if (op == OP_VMAX_F32X4) {
      setRegV128(i, f32x4.max(regV128(a0), regV128(a1)));
    } else if (op == OP_VABS_F32X4) {
      setRegV128(i, f32x4.abs(regV128(a0)));
    } else if (op == OP_VNEG_F32X4) {
      setRegV128(i, f32x4.neg(regV128(a0)));
    } else if (op == OP_VITOF_4) {
      setRegV128(i, f32x4.convert_i32x4_s(regV128(a0)));
    } else if (op == OP_VFTOI_SAT_4) {
      setRegV128(i, i32x4.trunc_sat_f32x4_s(regV128(a0)));
    }
  }
}

/**
 * Compares MEM_SCALAR and MEM_VECTOR bit-for-bit using v128 SIMD128 equality checks
 * and computes an FNV-1a checksum over all verified memory words.
 * Traps if scalar and SIMD128 execution diverge on even a single bit!
 */
export function verifyAndHashMemory(): u64 {
  let h: u64 = 14695981039346656037;
  for (let off: i32 = 0; off < MEM_TOTAL_BYTES; off += 16) {
    const vs = v128.load(MEM_SCALAR + <usize>off);
    const vv = v128.load(MEM_VECTOR + <usize>off);
    const diff = v128.xor(vs, vv);
    if (v128.any_true(diff)) {
      unreachable();
    }
    const w0 = <u64><u32>i32x4.extract_lane(vv, 0);
    const w1 = <u64><u32>i32x4.extract_lane(vv, 1);
    const w2 = <u64><u32>i32x4.extract_lane(vv, 2);
    const w3 = <u64><u32>i32x4.extract_lane(vv, 3);
    h = (h ^ (w0 | (w1 << 32))) * 1099511628211;
    h = (h ^ (w2 | (w3 << 32))) * 1099511628211;
  }
  return h;
}
