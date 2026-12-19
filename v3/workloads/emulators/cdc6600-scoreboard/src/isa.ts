// CDC 6600 30-bit Instruction Set Architecture & Benchmark Kernels
// Instruction layout (30 bits, 2 parcels per 60-bit CM word):
//   [29..24] fm (6-bit opcode)
//   [23..21] i  (3-bit register index)
//   [20..18] j  (3-bit register index)
//   [17..0]  K  (18-bit immediate / displacement, with k = K & 7 for 3-reg ops)

import { MASK_60, MASK_18 } from "./state";

// Opcodes (6-bit fm)
export const OP_HLT: i32  = 0x00; // Halt CPU
export const OP_NOP: i32  = 0x01; // Pass / No-op

// Branch Unit (UNIT_BRANCH)
export const OP_ZR: i32   = 0x02; // if (X[j] == 0) jump parcel K
export const OP_NZ: i32   = 0x03; // if (X[j] != 0) jump parcel K
export const OP_PL: i32   = 0x04; // if (X[j] >= 0, bit59==0) jump parcel K
export const OP_NG: i32   = 0x05; // if (X[j] < 0,  bit59==1) jump parcel K
export const OP_EQB: i32  = 0x06; // if (B[i] == B[j]) jump parcel K
export const OP_NEB: i32  = 0x07; // if (B[i] != B[j]) jump parcel K
export const OP_JP: i32   = 0x08; // Unconditional jump to (B[i] + K)

// Boolean Unit (UNIT_BOOL)
export const OP_BXI: i32  = 0x10; // X[i] = X[j]
export const OP_BXN: i32  = 0x11; // X[i] = ~X[k] & MASK_60
export const OP_BXA: i32  = 0x12; // X[i] = X[j] & X[k]
export const OP_BXO: i32  = 0x13; // X[i] = X[j] | X[k]
export const OP_BXX: i32  = 0x14; // X[i] = X[j] ^ X[k]

// Shift Unit (UNIT_SHIFT)
export const OP_LX: i32   = 0x18; // X[i] = rotl60(X[j], K & 63)
export const OP_AX: i32   = 0x19; // X[i] = ashr60(X[j], K & 63)
export const OP_MX: i32   = 0x1A; // X[i] = leftMask60(K & 63)

// Long Add Unit (UNIT_LADD)
export const OP_IX: i32   = 0x20; // X[i] = add60(X[j], X[k])
export const OP_IXD: i32  = 0x21; // X[i] = sub60(X[j], X[k])

// Floating/Scaled Add Unit (UNIT_FADD)
export const OP_FX: i32   = 0x24; // X[i] = scaledAdd60(X[j], X[k])
export const OP_FXD: i32  = 0x25; // X[i] = scaledSub60(X[j], X[k])

// Multiply Units (UNIT_MUL1 / UNIT_MUL2)
export const OP_DX: i32   = 0x28; // X[i] = mul60(X[j], X[k])
export const OP_UX: i32   = 0x29; // X[i] = mulScaled60(X[j], X[k])

// Divide Unit (UNIT_DIV)
export const OP_FXQ: i32  = 0x2C; // X[i] = div60(X[j], X[k])
export const OP_REM: i32  = 0x2D; // X[i] = rem60(X[j], X[k])

// Increment Units (UNIT_INC1 / UNIT_INC2)
export const OP_SA_K: i32 = 0x30; // A[i] = A[j] + sext18(K) (+ CM read/write if i=1..7)
export const OP_SA_B: i32 = 0x31; // A[i] = B[j] + sext18(K) (+ CM read/write if i=1..7)
export const OP_SA_X: i32 = 0x32; // A[i] = X[j] + B[k]      (+ CM read/write if i=1..7)
export const OP_SB_K: i32 = 0x34; // B[i] = B[j] + sext18(K)
export const OP_SB_A: i32 = 0x35; // B[i] = A[j] + sext18(K)
export const OP_SX_B: i32 = 0x36; // X[i] = sext18to60(B[j] + sext18(K))

@inline
export function encodeInstr(fm: i32, i: i32, j: i32, K: i32): u32 {
  return (<u32>(fm & 0x3F) << 24) |
         (<u32>(i & 7) << 21) |
         (<u32>(j & 7) << 18) |
         (<u32>K & MASK_18);
}

@inline
export function encode3Reg(fm: i32, i: i32, j: i32, k: i32): u32 {
  return encodeInstr(fm, i, j, k & 7);
}

// Helper to emit 30-bit parcels into CM (2 parcels per 60-bit CM word)
class ProgramEmitter {
  cmPtr: usize;
  parcelCount: i32;

  constructor(cmPtr: usize) {
    this.cmPtr = cmPtr;
    this.parcelCount = 0;
  }

  emit(instr: u32): i32 {
    const p = this.parcelCount;
    const wordIdx = p >> 1;
    const off: usize = <usize>wordIdx << 3;
    const cur = load<u64>(this.cmPtr + off);
    const val = <u64>(instr & 0x3FFFFFFF);
    if ((p & 1) == 0) {
      store<u64>(this.cmPtr + off, (cur & 0x3FFFFFFF) | (val << 30));
    } else {
      store<u64>(this.cmPtr + off, (cur & (<u64>0x3FFFFFFF << 30)) | val);
    }
    this.parcelCount = p + 1;
    return p;
  }

  patchTarget(parcelIdx: i32, targetParcel: i32): void {
    const wordIdx = parcelIdx >> 1;
    const off: usize = <usize>wordIdx << 3;
    let cur = load<u64>(this.cmPtr + off);
    const shift = ((parcelIdx & 1) == 0) ? 30 : 0;
    let instr = <u32>((cur >> shift) & 0x3FFFFFFF);
    instr = (instr & ~MASK_18) | (<u32>targetParcel & MASK_18);
    const mask = ~(<u64>0x3FFFFFFF << shift);
    cur = (cur & mask) | (<u64>instr << shift);
    store<u64>(this.cmPtr + off, cur & MASK_60);
  }
}

// Kernel 0: Livermore-style Scientific Vector Inner Product & Polynomial Kernel
// Computes Y[n] = (A[n] * B[n]) + (A[n] scaled+ C[n]) and accumulates inner product in X0.
// Exercises dual MUL1/MUL2, INC1/INC2 (A1/A2/A3 loads & A6 store), LADD, FADD, and B-reg loops.
export function loadKernelLivermore(cmPtr: usize): void {
  const N: i32 = 48;
  const BASE_A: i32 = 512;
  const BASE_B: i32 = 640;
  const BASE_C: i32 = 768;
  const BASE_Y: i32 = 896;

  // Populate input vectors in Central Memory
  for (let n: i32 = 0; n < N; n++) {
    const a: u64 = <u64>((n * 17 + 13) & 0xFFFF);
    const b: u64 = <u64>(((N - n) * 11 + 7) & 0xFFFF);
    const c: u64 = <u64>((n * 29 + 5) & 0xFFFF);
    store<u64>(cmPtr + (<usize>(BASE_A + n) << 3), a);
    store<u64>(cmPtr + (<usize>(BASE_B + n) << 3), b);
    store<u64>(cmPtr + (<usize>(BASE_C + n) << 3), c);
  }

  const pe = new ProgramEmitter(cmPtr);
  // B1 = 0 (index), B2 = N (limit), X0 = 0 (accumulator)
  pe.emit(encodeInstr(OP_SB_K, 1, 0, 0));
  pe.emit(encodeInstr(OP_SB_K, 2, 0, N));
  pe.emit(encodeInstr(OP_SX_B, 0, 0, 0));
  // B3 = 1 (stride)
  pe.emit(encodeInstr(OP_SB_K, 3, 0, 1));

  const loopParcel = pe.parcelCount;
  // Trigger parallel CM reads via A1, A2, A3 -> X1, X2, X3
  pe.emit(encodeInstr(OP_SA_B, 1, 1, BASE_A)); // A1 = B1 + BASE_A -> X1 = CM[A1]
  pe.emit(encodeInstr(OP_SA_B, 2, 1, BASE_B)); // A2 = B1 + BASE_B -> X2 = CM[A2]
  pe.emit(encodeInstr(OP_SA_B, 3, 1, BASE_C)); // A3 = B1 + BASE_C -> X3 = CM[A3]
  // Dual multiply + scaled add while A1..A3 complete:
  pe.emit(encode3Reg(OP_DX, 4, 1, 2));        // X4 = X1 * X2 (MUL1)
  pe.emit(encode3Reg(OP_DX, 5, 1, 3));        // X5 = X1 * X3 (MUL2!)
  pe.emit(encode3Reg(OP_FX, 6, 4, 5));        // X6 = scaledAdd(X4, X5)
  pe.emit(encode3Reg(OP_IX, 0, 0, 6));        // X0 = X0 + X6
  // Store Y[B1] via A6 side effect: A6 = B1 + BASE_Y -> CM[A6] = X6
  pe.emit(encodeInstr(OP_SA_B, 6, 1, BASE_Y));
  // B1 = B1 + 1; if (B1 != B2) loop
  pe.emit(encodeInstr(OP_SB_K, 1, 1, 1));
  pe.emit(encodeInstr(OP_NEB, 1, 2, loopParcel));

  // Save final accumulator X0 into CM[BASE_Y + N] via A7
  pe.emit(encode3Reg(OP_BXI, 7, 0, 0));       // X7 = X0
  pe.emit(encodeInstr(OP_SA_B, 7, 0, BASE_Y + N));
  pe.emit(encodeInstr(OP_HLT, 0, 0, 0));
}

// Kernel 1: A-Register Side-Effect 3-Point Stencil & Checksum
// Tests interleaved A1/A2/A3 reads and A6/A7 writes across 2 iterations.
export function loadKernelStencilAreg(cmPtr: usize): void {
  const N: i32 = 40;
  const BUF_IN: i32  = 1100;
  const BUF_OUT: i32 = 1200;

  for (let n: i32 = 0; n < N + 2; n++) {
    store<u64>(cmPtr + (<usize>(BUF_IN + n) << 3), <u64>((n * 31 + 101) & 0xFFFFF));
  }

  const pe = new ProgramEmitter(cmPtr);
  // B1 = 0, B2 = N, X7 = 0 (running checksum)
  pe.emit(encodeInstr(OP_SB_K, 1, 0, 0));
  pe.emit(encodeInstr(OP_SB_K, 2, 0, N));
  pe.emit(encodeInstr(OP_SX_B, 7, 0, 0));
  pe.emit(encodeInstr(OP_SX_B, 5, 0, 2)); // weight = 2

  const loopParcel = pe.parcelCount;
  // Load 3-point stencil window into X1, X2, X3 via A1, A2, A3
  pe.emit(encodeInstr(OP_SA_B, 1, 1, BUF_IN));
  pe.emit(encodeInstr(OP_SA_B, 2, 1, BUF_IN + 1));
  pe.emit(encodeInstr(OP_SA_B, 3, 1, BUF_IN + 2));
  // Compute X4 = (X1 + 2*X2 + X3) ^ (X2 << 3)
  pe.emit(encode3Reg(OP_DX, 4, 2, 5));        // X4 = 2 * X2
  pe.emit(encode3Reg(OP_IX, 4, 4, 1));        // X4 += X1
  pe.emit(encode3Reg(OP_IX, 4, 4, 3));        // X4 += X3
  pe.emit(encodeInstr(OP_LX, 1, 2, 3));       // X1 = rotl(X2, 3) (reuses X1!)
  pe.emit(encode3Reg(OP_BXX, 6, 4, 1));       // X6 = X4 ^ X1
  pe.emit(encodeInstr(OP_SA_B, 6, 1, BUF_OUT)); // CM[BUF_OUT + B1] = X6
  pe.emit(encode3Reg(OP_IX, 7, 7, 6));        // X7 += X6
  pe.emit(encodeInstr(OP_SB_K, 1, 1, 1));     // B1++
  pe.emit(encodeInstr(OP_NEB, 1, 2, loopParcel));

  // Store X7 checksum via A7
  pe.emit(encodeInstr(OP_SA_B, 7, 0, BUF_OUT + N));
  pe.emit(encodeInstr(OP_HLT, 0, 0, 0));
}

// Kernel 2: WAR-Hazard & Long-Latency DIVIDE Dependency Stress Chain
// Explicitly triggers Thornton WAR stalls, WAW stalls, and 29-cycle DIVIDE stalls!
export function loadKernelWarDivide(cmPtr: usize): void {
  const OUT_BASE: i32 = 1500;
  const pe = new ProgramEmitter(cmPtr);

  // Initialize X1..X6 with non-zero seeds
  pe.emit(encodeInstr(OP_SX_B, 1, 0, 42));
  pe.emit(encodeInstr(OP_SX_B, 2, 0, 7));
  pe.emit(encodeInstr(OP_SX_B, 3, 0, 19));
  pe.emit(encodeInstr(OP_SX_B, 4, 0, 5));
  pe.emit(encodeInstr(OP_SX_B, 5, 0, 12000));
  pe.emit(encodeInstr(OP_SX_B, 6, 0, 13));
  pe.emit(encodeInstr(OP_SB_K, 1, 0, 0));
  pe.emit(encodeInstr(OP_SB_K, 2, 0, 14)); // 14 iterations

  const loopParcel = pe.parcelCount;
  // 1) Long-latency DIVIDE (29 cycles) producing X0 = X5 / X6
  pe.emit(encode3Reg(OP_FXQ, 0, 5, 6));
  // 2) Dependent MUL1 waiting on X0 (RAW on X0), ALSO reading X2 (Fj=X2, Rj=1 READY!):
  pe.emit(encode3Reg(OP_DX, 1, 0, 2));
  // 3) Independent LADD writing X2 IMMEDIATELY (only 3 cycles!):
  //    X2 is still needed by MUL1 (which has Rj=1 unread while waiting on X0 from DIVIDE!)
  //    -> LADD finishes execution in 3 cycles and MUST STALL in Write Result due to WAR on X2!
  pe.emit(encode3Reg(OP_IX, 2, 3, 4));
  // 4) Another WAR setup: SHIFT waiting on X0 (RAW) while reading X3 (Rk=1 READY!),
  //    followed by quick BOOL overwriting X3!
  pe.emit(encode3Reg(OP_LX, 4, 0, 2)); // waits on X0? wait: LX reads Xj=X0, let's also do IX on X4, X3:
  pe.emit(encode3Reg(OP_IX, 4, 4, 3)); // waits on X4 (from LX), reads X3 (Rk=1 READY!)
  pe.emit(encode3Reg(OP_BXX, 3, 5, 6)); // fast BOOL writing X3 -> WAR stall on X3!
  // 5) WAW hazard test: two back-to-back writes to X5 (MUL2 then LADD)
  pe.emit(encode3Reg(OP_DX, 5, 2, 6));
  pe.emit(encode3Reg(OP_IX, 5, 5, 1));
  pe.emit(encode3Reg(OP_FXQ, 6, 5, 3)); // another DIVIDE!
  pe.emit(encode3Reg(OP_IX, 6, 6, 4)); // WAW/RAW chain on X6

  // Store X1 and X5 to CM[OUT_BASE + B1]
  pe.emit(encode3Reg(OP_BXI, 7, 1, 0));
  pe.emit(encodeInstr(OP_SA_B, 7, 1, OUT_BASE));
  pe.emit(encodeInstr(OP_SB_K, 1, 1, 1));
  pe.emit(encodeInstr(OP_NEB, 1, 2, loopParcel));

  // Final check store
  pe.emit(encode3Reg(OP_BXI, 6, 5, 0));
  pe.emit(encodeInstr(OP_SA_B, 6, 0, OUT_BASE + 20));
  pe.emit(encodeInstr(OP_HLT, 0, 0, 0));
}

// Kernel 3: 10-PPU Barrel-and-Slot Producer-Consumer Central Memory Exchange
// PPU 0..4 write 40 words to CM[2200..2239] and set mailboxes CM[3000..3004] = 1.
// CPU polls mailbox CM[3004] via SA1 + ZR, then processes all 40 words and writes
// transformed results to CM[2300..2339], then signals CM[3005] = 1 via SA6.
// PPU 5..9 wait on CM[3005], read CM[2300..2339] via CRD, and compute final digests!
export function loadKernelPpuExchange(cmPtr: usize): void {
  const IN_CM: i32  = 2200;
  const OUT_CM: i32 = 2300;
  const MB_PPU4: i32 = 3004;
  const MB_CPU_DONE: i32 = 3005;

  const pe = new ProgramEmitter(cmPtr);
  // Wait for all 5 producer PPUs (specifically check CM[3000..3004])
  for (let m: i32 = 0; m < 5; m++) {
    const pollParcel = pe.parcelCount;
    pe.emit(encodeInstr(OP_SA_B, 1, 0, 3000 + m)); // A1 = 3000+m -> X1 = CM[3000+m]
    pe.emit(encodeInstr(OP_ZR, 0, 1, pollParcel)); // if (X1 == 0) poll again
  }

  // Process 40 words: CM[2300 + n] = (CM[2200 + n] * 7 + 13) ^ rotl(CM[2200 + n], 5)
  pe.emit(encodeInstr(OP_SB_K, 1, 0, 0));
  pe.emit(encodeInstr(OP_SB_K, 2, 0, 40));
  pe.emit(encodeInstr(OP_SX_B, 3, 0, 7));
  pe.emit(encodeInstr(OP_SX_B, 4, 0, 13));

  const loopParcel = pe.parcelCount;
  pe.emit(encodeInstr(OP_SA_B, 1, 1, IN_CM));  // X1 = CM[IN_CM + B1]
  pe.emit(encode3Reg(OP_DX, 2, 1, 3));         // X2 = X1 * 7
  pe.emit(encode3Reg(OP_IX, 2, 2, 4));         // X2 += 13
  pe.emit(encodeInstr(OP_LX, 5, 1, 5));        // X5 = rotl(X1, 5)
  pe.emit(encode3Reg(OP_BXX, 6, 2, 5));        // X6 = X2 ^ X5
  pe.emit(encodeInstr(OP_SA_B, 6, 1, OUT_CM)); // CM[OUT_CM + B1] = X6
  pe.emit(encodeInstr(OP_SB_K, 1, 1, 1));
  pe.emit(encodeInstr(OP_NEB, 1, 2, loopParcel));

  // Signal completion mailbox CM[3005] = 1 via SA6
  pe.emit(encodeInstr(OP_SX_B, 6, 0, 1));
  pe.emit(encodeInstr(OP_SA_B, 6, 0, MB_CPU_DONE));
  // Reference MB_PPU4 cleanly (suppress unused warning if any)
  pe.emit(encodeInstr(OP_SA_B, 1, 0, MB_PPU4));
  pe.emit(encodeInstr(OP_HLT, 0, 0, 0));
}
