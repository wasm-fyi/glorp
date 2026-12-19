// Cleanroom RV32IM + RVV 1.0 Machine-Code Assembler & Guest Benchmark Programs
import {
  progPtr,
  ramStore8,
  ramStore16,
  ramStore32,
  setX,
  setPc,
  setHalted,
} from "./state";
import {
  F6_VADD,
  F6_VSUB,
  F6_VAND,
  F6_VMUL,
  F6_VMACC,
  F6_VRGATHER,
  F6_VMERGE,
  F6_VMSLT,
  F6_VNSRL,
  F6_VNCLIP,
  F6_VREDSUM,
  F6_VREDMAX,
  F6_VCPOP,
  F6_VFIRST,
  F6_VWMUL,
} from "./rvv_isa";

class RvvAsm {
  len: u32 = 0;

  emit(w: u32): void {
    store<u32>(progPtr + (<usize>this.len << 2), w);
    this.len++;
  }

  // Scalar RV32I
  addi(rd: u32, rs1: u32, imm: i32): void {
    this.emit(((<u32>imm & 0xFFF) << 20) | (rs1 << 15) | (0 << 12) | (rd << 7) | 0x13);
  }
  slli(rd: u32, rs1: u32, sh: u32): void {
    this.emit(((sh & 31) << 20) | (rs1 << 15) | (1 << 12) | (rd << 7) | 0x13);
  }
  add(rd: u32, rs1: u32, rs2: u32): void {
    this.emit((0x00 << 25) | (rs2 << 20) | (rs1 << 15) | (0 << 12) | (rd << 7) | 0x33);
  }
  sub(rd: u32, rs1: u32, rs2: u32): void {
    this.emit((0x20 << 25) | (rs2 << 20) | (rs1 << 15) | (0 << 12) | (rd << 7) | 0x33);
  }
  lui(rd: u32, imm20: u32): void {
    this.emit((imm20 << 12) | (rd << 7) | 0x37);
  }
  li(rd: u32, val: i32): void {
    let hi: u32 = <u32>((val + 0x800) >> 12) & 0xFFFFF;
    let lo: i32 = val - (<i32>(hi << 12));
    if (hi != 0) {
      this.lui(rd, hi);
      if (lo != 0) this.addi(rd, rd, lo);
    } else {
      this.addi(rd, 0, lo);
    }
  }
  bne(rs1: u32, rs2: u32, targetPcBytes: u32): void {
    let off = <i32>targetPcBytes - <i32>(this.len << 2);
    let u = <u32>off;
    let w = (((u >> 12) & 1) << 31) | (((u >> 5) & 0x3F) << 25) | (rs2 << 20) | (rs1 << 15) | (1 << 12) | (((u >> 1) & 0xF) << 8) | (((u >> 11) & 1) << 7) | 0x63;
    this.emit(w);
  }
  ebreak(): void {
    this.emit(0x00100073);
  }

  // RVV 1.0 config: vtype = (vma<<7) | (vta<<6) | (sewEnc<<3) | lmulEnc
  vsetvli(rd: u32, rs1: u32, vtypei: u32): void {
    this.emit(((vtypei & 0x7FF) << 20) | (rs1 << 15) | (7 << 12) | (rd << 7) | 0x57);
  }
  vsetivli(rd: u32, avl5: u32, vtypei: u32): void {
    this.emit((3 << 30) | ((vtypei & 0x3FF) << 20) | ((avl5 & 31) << 15) | (7 << 12) | (rd << 7) | 0x57);
  }

  // RVV unit-stride & strided & indexed loads/stores
  vle(width: u32, vd: u32, rs1: u32, vm: u32 = 1): void {
    this.emit((0 << 26) | (vm << 25) | (0 << 20) | (rs1 << 15) | (width << 12) | (vd << 7) | 0x07);
  }
  vlse(width: u32, vd: u32, rs1: u32, rs2: u32, vm: u32 = 1): void {
    this.emit((2 << 26) | (vm << 25) | (rs2 << 20) | (rs1 << 15) | (width << 12) | (vd << 7) | 0x07);
  }
  vluxei(width: u32, vd: u32, rs1: u32, vs2: u32, vm: u32 = 1): void {
    this.emit((1 << 26) | (vm << 25) | (vs2 << 20) | (rs1 << 15) | (width << 12) | (vd << 7) | 0x07);
  }
  vse(width: u32, vs3: u32, rs1: u32, vm: u32 = 1): void {
    this.emit((0 << 26) | (vm << 25) | (0 << 20) | (rs1 << 15) | (width << 12) | (vs3 << 7) | 0x27);
  }
  vsse(width: u32, vs3: u32, rs1: u32, rs2: u32, vm: u32 = 1): void {
    this.emit((2 << 26) | (vm << 25) | (rs2 << 20) | (rs1 << 15) | (width << 12) | (vs3 << 7) | 0x27);
  }

  // RVV arithmetic encodings
  opvv(f6: u32, vd: u32, vs2: u32, vs1: u32, vm: u32 = 1): void {
    this.emit((f6 << 26) | (vm << 25) | (vs2 << 20) | (vs1 << 15) | (0 << 12) | (vd << 7) | 0x57);
  }
  opvx(f6: u32, vd: u32, vs2: u32, rs1: u32, vm: u32 = 1): void {
    this.emit((f6 << 26) | (vm << 25) | (vs2 << 20) | (rs1 << 15) | (4 << 12) | (vd << 7) | 0x57);
  }
  opvi(f6: u32, vd: u32, vs2: u32, imm5: i32, vm: u32 = 1): void {
    this.emit((f6 << 26) | (vm << 25) | (vs2 << 20) | ((<u32>imm5 & 31) << 15) | (3 << 12) | (vd << 7) | 0x57);
  }
  opmvv(f6: u32, vd: u32, vs2: u32, vs1: u32, vm: u32 = 1): void {
    this.emit((f6 << 26) | (vm << 25) | (vs2 << 20) | (vs1 << 15) | (2 << 12) | (vd << 7) | 0x57);
  }
  opmvx(f6: u32, vd: u32, vs2: u32, rs1: u32, vm: u32 = 1): void {
    this.emit((f6 << 26) | (vm << 25) | (vs2 << 20) | (rs1 << 15) | (6 << 12) | (vd << 7) | 0x57);
  }
}

@inline
function vtypeVal(sewEnc: u32, lmulEnc: u32, vta: u32 = 1, vma: u32 = 1): u32 {
  return (vma << 7) | (vta << 6) | (sewEnc << 3) | lmulEnc;
}

// Program 1: Vector-Length-Agnostic LMUL=4 Int32 Dot-Product + AXPY Strip-Mining Loop
export function loadDotProductProgram(): i32 {
  let N: u32 = 128;
  let aBase: u32 = 0x1000;
  let bBase: u32 = 0x1400;
  let cBase: u32 = 0x1800;
  let outBase: u32 = 0x1C00;

  let expectedDot: i32 = 0;
  for (let i: u32 = 0; i < N; i++) {
    let a: i32 = <i32>((i * 7 + 3) & 31) - 12;
    let b: i32 = <i32>((i * 11 + 5) & 15) - 6;
    ramStore32(aBase + i * 4, <u32>a);
    ramStore32(bBase + i * 4, <u32>b);
    expectedDot += a * b;
  }

  let a = new RvvAsm();
  // x10 = remaining N, x11 = &A, x12 = &B, x13 = &C, x14 = scalar alpha=3
  a.li(10, <i32>N);
  a.li(11, <i32>aBase);
  a.li(12, <i32>bBase);
  a.li(13, <i32>cBase);
  a.li(14, 3);
  // Zero accumulator vector v24..v27 (LMUL=4, vl=VLMAX=32)
  a.vsetvli(5, 0, vtypeVal(2, 2, 1, 1)); // SEW=32, LMUL=4, vta=1, vma=1 -> x5 = 32
  a.opvi(F6_VAND, 24, 24, 0);            // v24..v27 = 0

  let loopPc = a.len << 2;
  a.vsetvli(5, 10, vtypeVal(2, 2, 1, 1)); // x5 = vl = min(x10, 32)
  a.vle(6, 4, 11);                        // v4..v7 = A[i..i+vl]
  a.vle(6, 8, 12);                        // v8..v11 = B[i..i+vl]
  // Accumulate products into v24..v27 (partial vector dot)
  a.opmvv(F6_VMACC, 24, 4, 8);            // v24 += v4 * v8
  // Also compute C[i] = 3 * A[i] + B[i]
  a.opmvx(F6_VMUL, 12, 4, 14);            // v12 = 3 * A
  a.opvv(F6_VADD, 12, 12, 8);             // v12 += B
  a.vse(6, 12, 13);                       // store C

  // Advance pointers: x6 = vl << 2
  a.slli(6, 5, 2);
  a.add(11, 11, 6);
  a.add(12, 12, 6);
  a.add(13, 13, 6);
  a.sub(10, 10, 5);
  a.bne(10, 0, loopPc);

  // Reduce v24..v27 -> v28[0] using vredsum.vs (LMUL=4, vl=VLMAX=32)
  a.vsetvli(5, 0, vtypeVal(2, 2, 1, 1));
  a.opvi(F6_VAND, 28, 28, 0);
  a.opmvv(F6_VREDSUM, 28, 24, 28);
  // Store reduced scalar via vse32 with vl=1
  a.vsetivli(0, 1, vtypeVal(2, 0, 1, 1));
  a.li(15, <i32>outBase);
  a.vse(6, 28, 15);
  a.ebreak();

  setPc(0);
  setHalted(false);
  return expectedDot;
}

// Program 2: SEW=8, LMUL=2 Byte Permutation (vrgather.vv) + Masked Merge + vcpop/vfirst
export function loadByteGatherAndMaskProgram(): u32 {
  let srcBase: u32 = 0x2000;
  let idxBase: u32 = 0x2100;
  let dstBase: u32 = 0x2200;

  for (let i: u32 = 0; i < 16; i++) {
    ramStore8(srcBase + i, <u8>((i * 13 + 7) & 0xFF));
    ramStore8(idxBase + i, <u8>((i * 5 + 3) & 15));
  }
  for (let i: u32 = 0; i < 16; i++) {
    ramStore32(0x2300 + i * 4, <u32>(<i32>i - 6)); // values [-6..9]
    ramStore32(0x2400 + i * 4, 100 + i * 10);
  }

  let a = new RvvAsm();
  // Part A: SEW=8, LMUL=1, vl=16 vrgather.vv (hits relaxed_swizzle fast path)
  a.vsetivli(0, 13, vtypeVal(0, 0, 1, 1)); // vl=13, SEW=8, LMUL=1, vta=1 (tail 13..31 filled 0xFF!)
  a.li(11, <i32>srcBase);
  a.li(12, <i32>idxBase);
  a.li(13, <i32>dstBase);
  a.vle(0, 2, 11);
  a.vle(0, 3, 12);
  a.opvv(F6_VRGATHER, 4, 2, 3);
  a.vse(0, 4, 13);

  // Part B: SEW=32, LMUL=2, vl=16 comparison -> mask v0 -> masked vmerge.vvm & vadd (vma=0 undisturbed)
  a.vsetivli(0, 16, vtypeVal(2, 1, 1, 0)); // SEW=32, LMUL=2, vta=1, vma=0
  a.li(14, 0x2300);
  a.li(15, 0x2400);
  a.vle(6, 6, 14);                        // v6..v7 = [-6..9]
  a.vle(6, 8, 15);                        // v8..v9 = [100..250]
  a.opvi(F6_VMSLT, 0, 6, 0);              // v0 mask = (v6 < 0) -> elements 0..5 true
  a.opvv(F6_VMERGE, 10, 6, 8, 0);         // v10..v11 = merge(v6, v8, mask=v0)
  // Masked vadd on v10..v11 with vma=0 (preserves elements 6..15)
  a.opvi(F6_VADD, 10, 10, 7, 0);
  // Count set mask bits and find first set bit
  a.opmvv(F6_VCPOP, 20, 0, 16);           // x20 = vcpop(v0) = 6
  a.opmvv(F6_VFIRST, 21, 0, 17);          // x21 = vfirst(v0) = 0
  // Also find vredmax of v10..v11
  a.opvi(F6_VAND, 18, 18, 0);
  a.opmvv(F6_VREDMAX, 18, 10, 18);
  a.li(16, 0x2500);
  a.vse(6, 10, 16);
  a.ebreak();

  setPc(0);
  setHalted(false);
  return 6;
}

// Program 3: Fractional LMUL=1/2 (SEW=16) -> Widening vwmul -> Narrowing vnclip + Strided Gather/Scatter
export function loadFractionalWideningProgram(): void {
  for (let i: u32 = 0; i < 16; i++) {
    ramStore16(0x3000 + i * 2, <u16>(<i16>(i * 17 - 80)));
    ramStore16(0x3100 + i * 2, <u16>(<i16>(i * 5 + 3)));
    ramStore32(0x3300 + i * 8, i * 100 + 17); // stride-8 array
    ramStore32(0x3500 + i * 4, ((i * 3) & 15) * 8); // indexed offsets
  }

  let a = new RvvAsm();
  // SEW=16, LMUL=1/2 (enc=7 -> mf2 -> VLMAX = (256/16)/2 = 8 elements)
  a.vsetivli(0, 8, vtypeVal(1, 7, 1, 1));
  a.li(10, 0x3000);
  a.li(11, 0x3100);
  a.vle(5, 2, 10);                        // v2 (16b x 8)
  a.vle(5, 3, 11);                        // v3 (16b x 8)
  a.opmvv(F6_VWMUL, 4, 2, 3);             // v4 (32b x 8) = v2 * v3 (widening)

  // Narrowing clip: SEW=16, LMUL=1/2 reads 32b from v4, shifts right by 2 and saturates to 16b in v6
  a.opvi(F6_VNCLIP, 6, 4, 2);
  a.opvi(F6_VNSRL, 7, 4, 4);
  a.li(12, 0x3200);
  a.vse(5, 6, 12);
  a.li(13, 0x3240);
  a.vse(5, 7, 13);

  // Strided load/store + indexed load (SEW=32, LMUL=1, vl=8)
  a.vsetivli(0, 8, vtypeVal(2, 0, 1, 1));
  a.li(14, 0x3300);
  a.li(15, 8);                            // stride = 8 bytes
  a.vlse(6, 10, 14, 15);
  a.li(16, 0x3500);
  a.vle(6, 11, 16);                       // indices
  a.vluxei(6, 12, 14, 11);                // indexed gather
  a.opvv(F6_VADD, 13, 10, 12);
  a.li(17, 0x3600);
  a.vsse(6, 13, 17, 15);
  a.ebreak();

  setPc(0);
  setHalted(false);
}
