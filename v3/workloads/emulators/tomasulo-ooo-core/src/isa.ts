// RISC-like 32-bit ISA for the 4-wide Superscalar Tomasulo Out-of-Order Core

export const OP_NOP: u32   = 0;
export const OP_ADD: u32   = 1;
export const OP_SUB: u32   = 2;
export const OP_MUL: u32   = 3;
export const OP_DIV: u32   = 4;
export const OP_AND: u32   = 5;
export const OP_OR: u32    = 6;
export const OP_XOR: u32   = 7;
export const OP_SLL: u32   = 8;
export const OP_SRL: u32   = 9;
export const OP_SRA: u32   = 10;
export const OP_SLT: u32   = 11;

export const OP_ADDI: u32  = 12;
export const OP_XORI: u32  = 13;
export const OP_ANDI: u32  = 14;
export const OP_SLLI: u32  = 15;
export const OP_SRLI: u32  = 16;

export const OP_LW: u32    = 20;
export const OP_SW: u32    = 21;

export const OP_BEQ: u32   = 24;
export const OP_BNE: u32   = 25;
export const OP_BLT: u32   = 26;
export const OP_BGE: u32   = 27;
export const OP_JAL: u32   = 28;
export const OP_HALT: u32  = 31;

// Functional unit classes
export const FU_ALU: i32 = 0;
export const FU_MUL: i32 = 1;
export const FU_MEM: i32 = 2;

@inline
export function encodeR(op: u32, rd: u32, rs1: u32, rs2: u32): u32 {
  return (op << 26) | ((rd & 31) << 21) | ((rs1 & 31) << 16) | ((rs2 & 31) << 11);
}

@inline
export function encodeI(op: u32, rd: u32, rs1: u32, imm: i32): u32 {
  return (op << 26) | ((rd & 31) << 21) | ((rs1 & 31) << 16) | (<u32>imm & 0x7FF);
}

@inline
export function encodeS(op: u32, rs1: u32, rs2: u32, imm: i32): u32 {
  return (op << 26) | ((rs1 & 31) << 16) | ((rs2 & 31) << 11) | (<u32>imm & 0x7FF);
}

@inline
export function encodeB(op: u32, rs1: u32, rs2: u32, rel: i32): u32 {
  return (op << 26) | ((rs1 & 31) << 16) | ((rs2 & 31) << 11) | (<u32>rel & 0x7FF);
}

@inline
export function encodeJ(op: u32, rd: u32, target: i32): u32 {
  return (op << 26) | ((rd & 31) << 21) | (<u32>target & 0x7FF);
}

@inline export function decOp(inst: u32): u32  { return inst >>> 26; }
@inline export function decRd(inst: u32): i32  { return <i32>((inst >>> 21) & 31); }
@inline export function decRs1(inst: u32): i32 { return <i32>((inst >>> 16) & 31); }
@inline export function decRs2(inst: u32): i32 { return <i32>((inst >>> 11) & 31); }
@inline export function decImm(inst: u32): i32 { return (<i32>(inst << 21)) >> 21; }

@inline
export function opHasRd(op: u32): bool {
  return (op >= OP_ADD && op <= OP_SRLI) || op == OP_LW || op == OP_JAL;
}

@inline
export function opUsesRs1(op: u32): bool {
  return (op >= OP_ADD && op <= OP_SRLI) || op == OP_LW || op == OP_SW || (op >= OP_BEQ && op <= OP_BGE);
}

@inline
export function opUsesRs2(op: u32): bool {
  return (op >= OP_ADD && op <= OP_SLT) || op == OP_SW || (op >= OP_BEQ && op <= OP_BGE);
}

@inline
export function opIsBranch(op: u32): bool {
  return (op >= OP_BEQ && op <= OP_BGE) || op == OP_JAL;
}

@inline
export function opFuClass(op: u32): i32 {
  if (op == OP_MUL || op == OP_DIV) return FU_MUL;
  if (op == OP_LW || op == OP_SW) return FU_MEM;
  return FU_ALU;
}

@inline
export function opLatency(op: u32): i32 {
  if (op == OP_DIV) return 6;
  if (op == OP_MUL) return 3;
  return 1;
}

export function evalAlu(op: u32, a: i32, b: i32, imm: i32, pc: i32): i32 {
  switch (op) {
    case OP_ADD:  return a + b;
    case OP_SUB:  return a - b;
    case OP_MUL:  return a * b;
    case OP_DIV:  return b != 0 ? (a / b) : -1;
    case OP_AND:  return a & b;
    case OP_OR:   return a | b;
    case OP_XOR:  return a ^ b;
    case OP_SLL:  return a << (b & 31);
    case OP_SRL:  return <i32>((<u32>a) >>> (b & 31));
    case OP_SRA:  return a >> (b & 31);
    case OP_SLT:  return a < b ? 1 : 0;
    case OP_ADDI: return a + imm;
    case OP_XORI: return a ^ imm;
    case OP_ANDI: return a & imm;
    case OP_SLLI: return a << (imm & 31);
    case OP_SRLI: return <i32>((<u32>a) >>> (imm & 31));
    case OP_JAL:  return pc + 1;
    default:      return 0;
  }
}

export function evalBranchTaken(op: u32, a: i32, b: i32): bool {
  switch (op) {
    case OP_BEQ: return a == b;
    case OP_BNE: return a != b;
    case OP_BLT: return a < b;
    case OP_BGE: return a >= b;
    case OP_JAL: return true;
    default:     return false;
  }
}

// ============================================================================
// Guest Benchmark Kernels (assembled into Instruction Memory)
// ============================================================================

function emit(imem: usize, idx: i32, inst: u32): i32 {
  store<u32>(imem + (<usize>idx << 2), inst);
  return idx + 1;
}

// Kernel 0: Unrolled 4-way FIR Filter & Dot-Product with heavy RAW/WAR/WAW
// Exercises 64-entry ROB ILP extraction, register renaming, and 4-wide CDB.
export function loadKernelFir(imem: usize, dmem: usize): i32 {
  // Initialize 192-word signal at dmem[0..191] and 8-tap weights at dmem[256..263]
  let rng: u32 = 0x13579BDF;
  for (let i = 0; i < 192; i++) {
    rng = rng * 1664525 + 1013904223;
    store<i32>(dmem + (<usize>i << 2), <i32>((rng >>> 22) & 0xFF) - 128);
  }
  const taps: StaticArray<i32> = [3, -5, 11, 23, 23, 11, -5, 3];
  for (let i = 0; i < 8; i++) {
    store<i32>(dmem + (<usize>(256 + i) << 2), unchecked(taps[i]));
  }

  let pc: i32 = 0;
  // r1 = i (0), r2 = N (160), r3 = out_base (512), r4 = tap_base (256)
  pc = emit(imem, pc, encodeI(OP_ADDI, 1, 0, 0));
  pc = emit(imem, pc, encodeI(OP_ADDI, 2, 0, 160));
  pc = emit(imem, pc, encodeI(OP_ADDI, 3, 0, 512));
  pc = emit(imem, pc, encodeI(OP_ADDI, 4, 0, 256));
  // Load 8 filter taps into r20..r27
  for (let t: u32 = 0; t < 8; t++) {
    pc = emit(imem, pc, encodeI(OP_LW, 20 + t, 4, <i32>t));
  }
  pc = emit(imem, pc, encodeI(OP_ADDI, 18, 0, 0)); // r18 = total checksum acc

  const loopStart = pc;
  // Reuse r5, r6, r7 aggressively across taps to stress WAW/WAR register renaming!
  pc = emit(imem, pc, encodeI(OP_ADDI, 10, 0, 0)); // acc0 = 0
  pc = emit(imem, pc, encodeI(OP_ADDI, 11, 0, 0)); // acc1 = 0
  for (let t: i32 = 0; t < 8; t += 2) {
    pc = emit(imem, pc, encodeI(OP_LW, 5, 1, t));
    pc = emit(imem, pc, encodeR(OP_MUL, 6, 5, 20 + <u32>t));
    pc = emit(imem, pc, encodeR(OP_ADD, 10, 10, 6));
    pc = emit(imem, pc, encodeI(OP_LW, 5, 1, t + 1)); // WAW+WAR on r5!
    pc = emit(imem, pc, encodeR(OP_MUL, 6, 5, 21 + <u32>t)); // WAW+WAR on r6!
    pc = emit(imem, pc, encodeR(OP_ADD, 11, 11, 6));
  }
  pc = emit(imem, pc, encodeR(OP_ADD, 12, 10, 11));
  pc = emit(imem, pc, encodeI(OP_SRLI, 13, 12, 3));
  pc = emit(imem, pc, encodeR(OP_ADD, 14, 3, 1));
  pc = emit(imem, pc, encodeS(OP_SW, 14, 12, 0));
  // Immediately reload stored value (tests Store-to-Load Forwarding in LSQ!)
  pc = emit(imem, pc, encodeI(OP_LW, 15, 14, 0));
  pc = emit(imem, pc, encodeR(OP_XOR, 15, 15, 13));
  pc = emit(imem, pc, encodeR(OP_ADD, 18, 18, 15));
  pc = emit(imem, pc, encodeI(OP_ADDI, 1, 1, 1));
  pc = emit(imem, pc, encodeB(OP_BLT, 1, 2, loopStart - pc));
  pc = emit(imem, pc, encodeI(OP_HALT, 0, 0, 0));
  return pc;
}

// Kernel 1: Branch-Heavy Insertion Sort + Store-to-Load Forwarding Stress
// Exercises speculative branch misprediction flushes, RAT snapshot restore,
// and deep LSQ store-to-load disambiguation.
export function loadKernelSort(imem: usize, dmem: usize): i32 {
  let rng: u32 = 0xCAFEBABE;
  for (let i = 0; i < 64; i++) {
    rng ^= rng << 13;
    rng ^= rng >>> 17;
    rng ^= rng << 5;
    store<i32>(dmem + (<usize>(64 + i) << 2), <i32>(rng & 0x3FFF) - 8192);
  }

  let pc: i32 = 0;
  // r1 = base (64), r2 = N (64), r3 = i (1)
  pc = emit(imem, pc, encodeI(OP_ADDI, 1, 0, 64));
  pc = emit(imem, pc, encodeI(OP_ADDI, 2, 0, 64));
  pc = emit(imem, pc, encodeI(OP_ADDI, 3, 0, 1));

  const outerLoop = pc;
  // r4 = base + i; r5 = key = mem[base + i]; r6 = j = i - 1
  pc = emit(imem, pc, encodeR(OP_ADD, 4, 1, 3));
  pc = emit(imem, pc, encodeI(OP_LW, 5, 4, 0));
  pc = emit(imem, pc, encodeI(OP_ADDI, 6, 3, -1));

  const innerLoop = pc;
  const brJNeg = pc;
  pc = emit(imem, pc, encodeB(OP_BLT, 6, 0, 0)); // placeholder -> innerEnd
  pc = emit(imem, pc, encodeR(OP_ADD, 7, 1, 6));
  pc = emit(imem, pc, encodeI(OP_LW, 8, 7, 0)); // arr[j]
  const brLeq = pc;
  pc = emit(imem, pc, encodeB(OP_BGE, 5, 8, 0)); // if key >= arr[j], break -> innerEnd
  // arr[j + 1] = arr[j]
  pc = emit(imem, pc, encodeS(OP_SW, 7, 8, 1));
  pc = emit(imem, pc, encodeI(OP_ADDI, 6, 6, -1));
  pc = emit(imem, pc, encodeB(OP_BEQ, 0, 0, innerLoop - pc));

  const innerEnd = pc;
  // Patch branches to innerEnd
  store<u32>(imem + (<usize>brJNeg << 2), encodeB(OP_BLT, 6, 0, innerEnd - brJNeg));
  store<u32>(imem + (<usize>brLeq << 2), encodeB(OP_BGE, 5, 8, innerEnd - brLeq));

  // arr[j + 1] = key
  pc = emit(imem, pc, encodeR(OP_ADD, 9, 1, 6));
  pc = emit(imem, pc, encodeS(OP_SW, 9, 5, 1));
  pc = emit(imem, pc, encodeI(OP_ADDI, 3, 3, 1));
  pc = emit(imem, pc, encodeB(OP_BLT, 3, 2, outerLoop - pc));

  // Verification pass: compute weighted sum of sorted array
  pc = emit(imem, pc, encodeI(OP_ADDI, 10, 0, 0)); // i = 0
  pc = emit(imem, pc, encodeI(OP_ADDI, 11, 0, 0)); // sum = 0
  const checkLoop = pc;
  pc = emit(imem, pc, encodeR(OP_ADD, 12, 1, 10));
  pc = emit(imem, pc, encodeI(OP_LW, 13, 12, 0));
  pc = emit(imem, pc, encodeR(OP_MUL, 14, 13, 10));
  pc = emit(imem, pc, encodeR(OP_ADD, 11, 11, 14));
  pc = emit(imem, pc, encodeI(OP_ADDI, 10, 10, 1));
  pc = emit(imem, pc, encodeB(OP_BLT, 10, 2, checkLoop - pc));
  pc = emit(imem, pc, encodeI(OP_HALT, 0, 0, 0));
  return pc;
}

// Kernel 2: Multi-Chain Dependent Latency-Hiding + Store-Forwarding Stencil
// Runs 4 interleaved dependency chains (DIV/MUL/ALU/MEM) to exercise out-of-order
// issue around long-latency divides and heavy LSQ store-forwarding.
export function loadKernelStencil(imem: usize, dmem: usize): i32 {
  let rng: u32 = 0xDEADBEEF;
  for (let i = 0; i < 112; i++) {
    rng = rng * 1103515245 + 12345;
    store<i32>(dmem + (<usize>(128 + i) << 2), <i32>((rng >>> 16) & 0x1FF) + 17);
  }

  let pc: i32 = 0;
  // r1 = iter (0), r2 = 96, r3 = base (128), r4 = scratch (256)
  pc = emit(imem, pc, encodeI(OP_ADDI, 1, 0, 0));
  pc = emit(imem, pc, encodeI(OP_ADDI, 2, 0, 96));
  pc = emit(imem, pc, encodeI(OP_ADDI, 3, 0, 128));
  pc = emit(imem, pc, encodeI(OP_ADDI, 4, 0, 256));
  pc = emit(imem, pc, encodeI(OP_ADDI, 20, 0, 7));   // divisor A
  pc = emit(imem, pc, encodeI(OP_ADDI, 21, 0, 13));  // divisor B
  pc = emit(imem, pc, encodeI(OP_ADDI, 22, 0, 101)); // hash acc A
  pc = emit(imem, pc, encodeI(OP_ADDI, 23, 0, 211)); // hash acc B

  const loop = pc;
  pc = emit(imem, pc, encodeR(OP_ADD, 5, 3, 1));
  pc = emit(imem, pc, encodeI(OP_LW, 6, 5, 0));
  pc = emit(imem, pc, encodeI(OP_LW, 7, 5, 1));
  pc = emit(imem, pc, encodeI(OP_LW, 8, 5, 2));

  // Chain A: long-latency DIV + MUL
  pc = emit(imem, pc, encodeR(OP_MUL, 9, 6, 7));
  pc = emit(imem, pc, encodeR(OP_DIV, 10, 9, 20));
  pc = emit(imem, pc, encodeS(OP_SW, 4, 10, 0)); // store to scratch[0]

  // Chain B: independent ALU + bitops (can issue OoO while Chain A divides!)
  pc = emit(imem, pc, encodeR(OP_XOR, 11, 7, 8));
  pc = emit(imem, pc, encodeI(OP_SLLI, 12, 11, 3));
  pc = emit(imem, pc, encodeR(OP_ADD, 12, 12, 6));
  pc = emit(imem, pc, encodeR(OP_DIV, 13, 12, 21));
  pc = emit(imem, pc, encodeS(OP_SW, 4, 13, 1)); // store to scratch[1]

  // Store-to-load forwarding reads right behind stores to scratch[0..1]
  pc = emit(imem, pc, encodeI(OP_LW, 14, 4, 0));
  pc = emit(imem, pc, encodeI(OP_LW, 15, 4, 1));
  pc = emit(imem, pc, encodeR(OP_ADD, 16, 14, 15));
  pc = emit(imem, pc, encodeS(OP_SW, 5, 16, 1)); // update stencil in-place!

  // Conditional branch to exercise BHT predictor
  pc = emit(imem, pc, encodeI(OP_ANDI, 17, 16, 1));
  const brEven = pc;
  pc = emit(imem, pc, encodeB(OP_BEQ, 17, 0, 3));
  pc = emit(imem, pc, encodeR(OP_XOR, 22, 22, 16));
  pc = emit(imem, pc, encodeB(OP_BEQ, 0, 0, 2));
  pc = emit(imem, pc, encodeR(OP_ADD, 23, 23, 16));

  // Verify branch target offset
  store<u32>(imem + (<usize>brEven << 2), encodeB(OP_BEQ, 17, 0, 3));

  pc = emit(imem, pc, encodeI(OP_ADDI, 1, 1, 1));
  pc = emit(imem, pc, encodeB(OP_BLT, 1, 2, loop - pc));
  pc = emit(imem, pc, encodeI(OP_HALT, 0, 0, 0));
  return pc;
}

// Kernel 3: Pointer-Chasing Linked List + Hash Table Probe
// Exercises indirect memory dependencies, JAL subroutine call/return-style jumps,
// and data-dependent branches.
export function loadKernelPtrChase(imem: usize, dmem: usize): i32 {
  // Build a 64-node cyclic permutation linked list at dmem[320..447]
  // Each node occupies 2 words: [next_addr, payload]
  for (let i = 0; i < 64; i++) {
    const nextIdx = (i * 17 + 11) & 63;
    const nodeAddr = 320 + i * 2;
    const nextAddr = 320 + nextIdx * 2;
    store<i32>(dmem + (<usize>nodeAddr << 2), nextAddr);
    store<i32>(dmem + (<usize>(nodeAddr + 1) << 2), ((i * 73 + 19) ^ (nextIdx * 31)) & 0x7FFF);
  }

  let pc: i32 = 0;
  // r1 = cur_ptr (320), r2 = steps (256), r3 = acc (0), r4 = i (0)
  pc = emit(imem, pc, encodeI(OP_ADDI, 1, 0, 320));
  pc = emit(imem, pc, encodeI(OP_ADDI, 2, 0, 256));
  pc = emit(imem, pc, encodeI(OP_ADDI, 3, 0, 0));
  pc = emit(imem, pc, encodeI(OP_ADDI, 4, 0, 0));
  pc = emit(imem, pc, encodeI(OP_ADDI, 15, 0, 37));

  const loop = pc;
  pc = emit(imem, pc, encodeI(OP_LW, 5, 1, 0));  // next_ptr = mem[cur]
  pc = emit(imem, pc, encodeI(OP_LW, 6, 1, 1));  // payload = mem[cur + 1]
  // Update payload in-place with mixed value
  pc = emit(imem, pc, encodeR(OP_MUL, 7, 6, 15));
  pc = emit(imem, pc, encodeI(OP_XORI, 7, 7, 0x3A5));
  pc = emit(imem, pc, encodeI(OP_ANDI, 7, 7, 0x7FF));
  pc = emit(imem, pc, encodeS(OP_SW, 1, 7, 1));
  // Accumulate & conditional fold
  pc = emit(imem, pc, encodeR(OP_ADD, 3, 3, 7));
  pc = emit(imem, pc, encodeI(OP_ANDI, 8, 7, 3));
  pc = emit(imem, pc, encodeB(OP_BNE, 8, 0, 2));
  pc = emit(imem, pc, encodeR(OP_XOR, 3, 3, 5));
  // Advance pointer
  pc = emit(imem, pc, encodeI(OP_ADDI, 1, 5, 0));
  pc = emit(imem, pc, encodeI(OP_ADDI, 4, 4, 1));
  pc = emit(imem, pc, encodeB(OP_BLT, 4, 2, loop - pc));
  pc = emit(imem, pc, encodeI(OP_HALT, 0, 0, 0));
  return pc;
}
