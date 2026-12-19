import "./abort";
import { Ka10Cpu, MEM_WORDS } from "./ka10";
import { MASK36, SIGN36, add36, sub36, mul36, gAluRes, gMulRes, FLAG_AROV, sext36 } from "./word36";
import { incrementBytePtr, extractByte, depositByte } from "./byte_ptr";
import {
  bytePtr,
  loadBytePointerTranscoder,
  loadRecursivePushjProgram,
  loadHalfwordAndAluProgram,
} from "./programs";

const gCpu = new Ka10Cpu();

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

function hashCpuState(cpu: Ka10Cpu, h0: u64): u64 {
  let h = h0;
  h = mix64(h, cpu.cycles);
  h = mix64(h, <u64>cpu.byteOps);
  h = mix64(h, <u64>cpu.maxPushjDepth);
  h = mix64(h, <u64>cpu.flags);
  h = mix64(h, <u64>cpu.pc);

  // Fold 4K x 36-bit core memory using Wasm 2.0 v128 SIMD lanes (2 x u64 per load)
  let accVec = i64x2.splat(0x9E3779B97F4A7C15);
  const basePtr = changetype<usize>(cpu.mem);
  for (let i: i32 = 0; i < MEM_WORDS; i += 2) {
    const v = v128.load(basePtr + (<usize>i << 3));
    accVec = i64x2.add(v128.xor(accVec, v), i64x2.shl(v, 5));
  }
  const lane0 = <u64>i64x2.extract_lane(accVec, 0);
  const lane1 = <u64>i64x2.extract_lane(accVec, 1);
  h = mix64(h, lane0);
  h = mix64(h, lane1);
  return h;
}

function runKats(): u64 {
  // KAT 1: 36-bit two's complement overflow (-2^35 - 1 wraps to +2^35 - 1 with AROV)
  sub36(SIGN36, 1);
  if (gAluRes.val != 0x7FFFFFFFF || (gAluRes.flagsSet & FLAG_AROV) == 0) return 0xDEAD0001;

  // KAT 2: 36-bit addition wrap & sign extension
  add36(MASK36, 1);
  if (gAluRes.val != 0) return 0xDEAD0002;
  if (sext36(MASK36) != -1) return 0xDEAD0003;

  // KAT 3: 72-bit signed multiply (-3) * (+5) = -15
  mul36(MASK36 - 2, 5);
  if (sext36(gMulRes.lo) != -15 || gMulRes.hi != MASK36) return 0xDEAD0004;

  // KAT 4: PDP-10 7-bit byte pointer wrapping across 36-bit word boundary
  let bp = bytePtr(36, 7, 0, 0o100);
  let w: u64 = 0;
  for (let i: u64 = 1; i <= 5; i++) {
    bp = incrementBytePtr(bp);
    w = depositByte(w, i + 0x40, <i32>((bp >> 30) & 0x3F), 7);
  }
  // 6th increment must wrap to next word (0o101) at pos = 36 - 7 = 29
  bp = incrementBytePtr(bp);
  if ((bp & 0x3FFFF) != 0o101 || ((bp >> 30) & 0x3F) != 29) return 0xDEAD0005;
  if (extractByte(w, 1, 7) != 0x45) return 0xDEAD0006;

  return 0;
}

export function benchmark(): u64 {
  const katErr = runKats();
  if (katErr != 0) return katErr;

  let h: u64 = 0xcbf29ce484222325;

  // Workload 1: Byte-pointer ASCII->SIXBIT transcoder
  loadBytePointerTranscoder(gCpu);
  gCpu.run(50000);
  if (!gCpu.halted || gCpu.byteOps != 360) return 0xDEAD0010;
  h = hashCpuState(gCpu, h);

  // Workload 2: Recursive PUSHJ/POPJ Fibonacci + Quicksort/Comb + BLT
  loadRecursivePushjProgram(gCpu);
  gCpu.run(200000);
  if (!gCpu.halted || gCpu.readMem(0o60) != 377) return 0xDEAD0011; // fib(14) == 377
  // Verify sorted order of arrCopy[0..47]
  for (let i: u32 = 0; i < 47; i++) {
    if (sext36(gCpu.readMem(0o2200 + i)) > sext36(gCpu.readMem(0o2200 + i + 1))) {
      return 0xDEAD0012;
    }
  }
  h = hashCpuState(gCpu, h);

  // Workload 3: Halfword dispatch + 72-bit MUL/IDIV + JFFO + XCT
  loadHalfwordAndAluProgram(gCpu);
  gCpu.run(50000);
  if (!gCpu.halted) return 0xDEAD0013;
  h = hashCpuState(gCpu, h);

  return h;
}
