import {
  C54xCpu,
  PROG_WORDS,
  ST0_TC,
  ST1_FRCT,
  ST1_OVM,
  ST1_SXM,
} from "./c54x_state";

// Compact 16-bit/32-bit C54x instruction encoding:
// [15:10] opcode (6 bits)
// [9:6]   mod / subop / reg (4 bits)
// [5:3]   rx (ARx or imm3)
// [2:0]   ry / dst / imm3
export const OP_NOP: u32 = 0;
export const OP_IDLE: u32 = 1;
export const OP_STM: u32 = 2;   // STM #imm16, MMR (ry=mmr id)
export const OP_LDM: u32 = 3;   // LDM MMR, dst(0=A,1=B)
export const OP_LD: u32 = 4;    // LD mem, shift4(mod), dst(ry&1)
export const OP_STL: u32 = 5;   // STL src(ry&1), mem(mod,rx)
export const OP_STH: u32 = 6;   // STH src(ry&1), mem(mod,rx)
export const OP_ADD: u32 = 7;   // ADD mem(mod,rx), dst(ry&1)
export const OP_SUB: u32 = 8;   // SUB mem(mod,rx), dst(ry&1)
export const OP_SAT: u32 = 9;   // SAT acc(ry&1)
export const OP_MPY: u32 = 10;  // MPY mem(mod,rx), dst(ry&1)
export const OP_MAC: u32 = 11;  // MAC mem(mod,rx), dst(ry&1)
export const OP_MACR: u32 = 12; // MACR mem(mod,rx), dst(ry&1)
export const OP_MAS: u32 = 13;  // MAS mem(mod,rx), dst(ry&1)
export const OP_MASR: u32 = 14; // MASR mem(mod,rx), dst(ry&1)
export const OP_FIRS: u32 = 15; // FIRS Xmem(rx), Ymem(ry), pmad16 -> A += (X+Y)*prog[pmad]
export const OP_LMS: u32 = 16;  // LMS Xmem(rx), Ymem(ry) -> B += coeff*x; A = round(B)
export const OP_CMPS: u32 = 17; // CMPS src(ry&1), mem(mod,rx) -> Viterbi ACS
export const OP_SFTA: u32 = 18; // SFTA acc(ry&1), signed4(mod)
export const OP_ABS: u32 = 19;  // ABS acc(ry&1)
export const OP_ADD_AB: u32 = 20; // ADD B, A or ADD A, B (ry&1=dst)
export const OP_SUB_AB: u32 = 21; // SUB B, A or SUB A, B (ry&1=dst)
export const OP_MAR: u32 = 22;  // MAR mem(mod,rx) -> address register update only
export const OP_RPT: u32 = 23;  // RPT #imm16 (or RPT mem)
export const OP_RPTB: u32 = 24; // RPTB pmad16 (end address)
export const OP_B: u32 = 25;    // B pmad16
export const OP_BC_NZ: u32 = 26; // BC pmad16 if BRC/A != 0
export const OP_LD_T: u32 = 27; // LD mem(mod,rx), T
export const OP_MAC_XY: u32 = 28; // Dual-operand MAC: *ARx+(modA), *ARy+(modB) -> A/B
export const OP_MPY_XY: u32 = 29; // Dual-operand MPY: *ARx, *ARy -> A/B
export const OP_ST_TRN: u32 = 30; // STL TRN -> mem(mod,rx)
export const OP_ADDK: u32 = 31; // ADD #imm16, dst(ry&1) (shifted by 16 if mod&1)
export const OP_BANZ: u32 = 32; // BANZ pmad16, *ARx- (mod)
export const OP_BITT: u32 = 33; // Test bit of T in mem
export const OP_SACCD: u32 = 34; // Conditional store for Viterbi

// MMR IDs for OP_STM / OP_LDM
export const MMR_AR0: u32 = 0;
export const MMR_AR1: u32 = 1;
export const MMR_AR2: u32 = 2;
export const MMR_AR3: u32 = 3;
export const MMR_AR4: u32 = 4;
export const MMR_AR5: u32 = 5;
export const MMR_AR6: u32 = 6;
export const MMR_AR7: u32 = 7;
export const MMR_BK: u32 = 8;
export const MMR_BRC: u32 = 9;
export const MMR_T: u32 = 10;
export const MMR_TRN: u32 = 11;
export const MMR_ST1: u32 = 12;
export const MMR_DP: u32 = 13;

@inline
export function insn(op: u32, mod: u32, rx: u32, ry: u32): u16 {
  return <u16>(
    ((op & 0x3F) << 10) |
    ((mod & 0xF) << 6) |
    ((rx & 7) << 3) |
    (ry & 7)
  );
}

@inline
function mul17x17Frac(a: i32, b: i32, frct: bool): i64 {
  let prod: i64 = (<i64>a) * (<i64>b);
  if (frct) {
    prod <<= 1;
  }
  return prod;
}

function writeMmr(cpu: C54xCpu, mmr: u32, val: u16): void {
  if (mmr < 8) {
    unchecked(cpu.ar[<i32>mmr] = val);
  } else if (mmr == MMR_BK) {
    cpu.bk = val;
  } else if (mmr == MMR_BRC) {
    cpu.brc = val;
  } else if (mmr == MMR_T) {
    cpu.tReg = <i32>(<i16>val);
  } else if (mmr == MMR_TRN) {
    cpu.trn = val;
  } else if (mmr == MMR_ST1) {
    cpu.st1 = val;
  } else if (mmr == MMR_DP) {
    cpu.dp = val;
  }
}

function readMmr(cpu: C54xCpu, mmr: u32): u16 {
  if (mmr < 8) return unchecked(cpu.ar[<i32>mmr]);
  if (mmr == MMR_BK) return cpu.bk;
  if (mmr == MMR_BRC) return cpu.brc;
  if (mmr == MMR_T) return <u16>cpu.tReg;
  if (mmr == MMR_TRN) return cpu.trn;
  if (mmr == MMR_ST1) return cpu.st1;
  if (mmr == MMR_DP) return cpu.dp;
  return 0;
}

export function stepC54x(cpu: C54xCpu): void {
  if (cpu.halted) return;

  const pcNow = cpu.pc;
  const word = unchecked(cpu.prog[<i32>pcNow & (PROG_WORDS - 1)]);
  const op: u32 = (<u32>word >> 10) & 0x3F;
  const mod: u32 = (<u32>word >> 6) & 0xF;
  const rx: u32 = (<u32>word >> 3) & 7;
  const ry: u32 = <u32>word & 7;

  let nextPc: u16 = <u16>(pcNow + 1);
  const frct: bool = (cpu.st1 & ST1_FRCT) != 0;
  const dstIsB: bool = (ry & 1) != 0;

  switch (op) {
    case OP_NOP:
      break;

    case OP_IDLE:
      cpu.halted = true;
      break;

    case OP_STM: {
      const imm = unchecked(cpu.prog[(<i32>pcNow + 1) & (PROG_WORDS - 1)]);
      nextPc = <u16>(pcNow + 2);
      const mmr = mod;
      writeMmr(cpu, mmr, imm);
      break;
    }

    case OP_LDM: {
      const val = readMmr(cpu, mod);
      const ext: i64 = (cpu.st1 & ST1_SXM) != 0 ? <i64>(<i16>val) : <i64>val;
      if (dstIsB) cpu.accB = cpu.signExt40(ext);
      else cpu.accA = cpu.signExt40(ext);
      break;
    }

    case OP_LD: {
      const addr = cpu.resolveAddr(mod, rx);
      const s = cpu.readDataS16(addr);
      const ext: i64 = ((cpu.st1 & ST1_SXM) != 0 ? <i64>s : <i64>(s & 0xFFFF)) << 16;
      if (dstIsB) cpu.accB = cpu.signExt40(ext);
      else cpu.accA = cpu.signExt40(ext);
      break;
    }

    case OP_STL: {
      const addr = cpu.resolveAddr(mod, rx);
      const acc = dstIsB ? cpu.accB : cpu.accA;
      cpu.writeData(addr, <u16>(acc & 0xFFFF));
      break;
    }

    case OP_STH: {
      const addr = cpu.resolveAddr(mod, rx);
      const acc = cpu.saturateIfOvm(dstIsB ? cpu.accB : cpu.accA, dstIsB);
      cpu.writeData(addr, <u16>((acc >> 16) & 0xFFFF));
      break;
    }

    case OP_ADD: {
      const addr = cpu.resolveAddr(mod, rx);
      const v = <i64>cpu.readDataS16(addr) << 16;
      if (dstIsB) cpu.accB = cpu.saturateIfOvm(cpu.accB + v, true);
      else cpu.accA = cpu.saturateIfOvm(cpu.accA + v, false);
      break;
    }

    case OP_SUB: {
      const addr = cpu.resolveAddr(mod, rx);
      const v = <i64>cpu.readDataS16(addr) << 16;
      if (dstIsB) cpu.accB = cpu.saturateIfOvm(cpu.accB - v, true);
      else cpu.accA = cpu.saturateIfOvm(cpu.accA - v, false);
      break;
    }

    case OP_SAT: {
      if (dstIsB) {
        cpu.accB = cpu.saturateIfOvm(cpu.accB, true);
      } else {
        cpu.accA = cpu.saturateIfOvm(cpu.accA, false);
      }
      break;
    }

    case OP_LD_T: {
      const addr = cpu.resolveAddr(mod, rx);
      cpu.tReg = cpu.readDataS16(addr);
      break;
    }

    case OP_MPY: {
      const addr = cpu.resolveAddr(mod, rx);
      const m = cpu.readDataS16(addr);
      const p = mul17x17Frac(cpu.tReg, m, frct);
      if (dstIsB) cpu.accB = cpu.saturateIfOvm(p, true);
      else cpu.accA = cpu.saturateIfOvm(p, false);
      cpu.macOps++;
      break;
    }

    case OP_MAC: {
      const addr = cpu.resolveAddr(mod, rx);
      const m = cpu.readDataS16(addr);
      const p = mul17x17Frac(cpu.tReg, m, frct);
      if (dstIsB) cpu.accB = cpu.saturateIfOvm(cpu.accB + p, true);
      else cpu.accA = cpu.saturateIfOvm(cpu.accA + p, false);
      cpu.macOps++;
      break;
    }

    case OP_MACR: {
      const addr = cpu.resolveAddr(mod, rx);
      const m = cpu.readDataS16(addr);
      const p = mul17x17Frac(cpu.tReg, m, frct);
      const rounded = p + 0x8000;
      if (dstIsB) cpu.accB = cpu.saturateIfOvm((cpu.accB + rounded) & ~0xFFFF, true);
      else cpu.accA = cpu.saturateIfOvm((cpu.accA + rounded) & ~0xFFFF, false);
      cpu.macOps++;
      break;
    }

    case OP_MAS: {
      const addr = cpu.resolveAddr(mod, rx);
      const m = cpu.readDataS16(addr);
      const p = mul17x17Frac(cpu.tReg, m, frct);
      if (dstIsB) cpu.accB = cpu.saturateIfOvm(cpu.accB - p, true);
      else cpu.accA = cpu.saturateIfOvm(cpu.accA - p, false);
      cpu.macOps++;
      break;
    }

    case OP_MASR: {
      const addr = cpu.resolveAddr(mod, rx);
      const m = cpu.readDataS16(addr);
      const p = mul17x17Frac(cpu.tReg, m, frct);
      if (dstIsB) cpu.accB = cpu.saturateIfOvm((cpu.accB - p + 0x8000) & ~0xFFFF, true);
      else cpu.accA = cpu.saturateIfOvm((cpu.accA - p + 0x8000) & ~0xFFFF, false);
      cpu.macOps++;
      break;
    }

    case OP_FIRS: {
      // Symmetric FIR step: B += (X + Y) * coeff; X circular inc, Y circular dec
      const pmad = unchecked(cpu.prog[(<i32>pcNow + 1) & (PROG_WORDS - 1)]);
      if (!cpu.inRpt || cpu.rptCnt == 0) {
        nextPc = <u16>(pcNow + 2);
      }
      const ax = cpu.resolveAddr(9, rx); // *ARx+%
      const ay = cpu.resolveAddr(8, ry); // *ARy-%
      const xVal = cpu.readDataS16(ax);
      const yVal = cpu.readDataS16(ay);
      const coeff = <i32>(<i16>unchecked(cpu.prog[(<i32>pmad + <i32>(mod)) & (PROG_WORDS - 1)]));
      // Note: during RPT, step through consecutive coefficients starting at pmad using rptIdx
      const p = mul17x17Frac(xVal + yVal, coeff, frct);
      cpu.accB = cpu.saturateIfOvm(cpu.accB + p, true);
      cpu.macOps++;
      break;
    }

    case OP_LMS: {
      // Adaptive LMS: coeff[ry] += round(T * x[rx])? Standard C54x: B += x * c; A = round(B)
      const ax = cpu.resolveAddr(9, rx); // *ARx+%
      const ay = cpu.resolveAddr(2, ry); // *ARy+
      const xVal = cpu.readDataS16(ax);
      const cVal = cpu.readDataS16(ay);
      const p = mul17x17Frac(xVal, cVal, frct);
      cpu.accB = cpu.saturateIfOvm(cpu.accB + p, true);
      cpu.accA = cpu.signExt40((cpu.accB + 0x8000) & ~0xFFFF);
      cpu.macOps++;
      break;
    }

    case OP_CMPS: {
      // Viterbi Add-Compare-Select:
      // Compare A_high (bits 31:16) with A_low (bits 15:0), select larger,
      // store winning metric into mem, shift decision bit into TRN!
      const addr = cpu.resolveAddr(mod, rx);
      const a = dstIsB ? cpu.accB : cpu.accA;
      const hi: i32 = <i32>(<i16>((a >> 16) & 0xFFFF));
      const lo: i32 = <i32>(<i16>(a & 0xFFFF));
      if (hi >= lo) {
        cpu.trn = <u16>((cpu.trn << 1) | 0);
        cpu.writeData(addr, <u16>hi);
        cpu.st0 &= ~ST0_TC;
      } else {
        cpu.trn = <u16>((cpu.trn << 1) | 1);
        cpu.writeData(addr, <u16>lo);
        cpu.st0 |= ST0_TC;
      }
      cpu.acsOps++;
      break;
    }

    case OP_SFTA: {
      const sh: i32 = (<i32>(mod << 28)) >> 28; // signed 4-bit shift (-8..+7)
      const a = dstIsB ? cpu.accB : cpu.accA;
      const res = sh >= 0 ? (a << sh) : (a >> (-sh));
      if (dstIsB) cpu.accB = cpu.signExt40(res);
      else cpu.accA = cpu.signExt40(res);
      break;
    }

    case OP_ABS: {
      const a = dstIsB ? cpu.accB : cpu.accA;
      const res = a < 0 ? -a : a;
      if (dstIsB) cpu.accB = cpu.saturateIfOvm(res, true);
      else cpu.accA = cpu.saturateIfOvm(res, false);
      break;
    }

    case OP_ADD_AB: {
      if (dstIsB) cpu.accB = cpu.saturateIfOvm(cpu.accB + cpu.accA, true);
      else cpu.accA = cpu.saturateIfOvm(cpu.accA + cpu.accB, false);
      break;
    }

    case OP_SUB_AB: {
      if (dstIsB) cpu.accB = cpu.saturateIfOvm(cpu.accB - cpu.accA, true);
      else cpu.accA = cpu.saturateIfOvm(cpu.accA - cpu.accB, false);
      break;
    }

    case OP_MAR: {
      cpu.resolveAddr(mod, rx);
      break;
    }

    case OP_RPT: {
      const cnt = unchecked(cpu.prog[(<i32>pcNow + 1) & (PROG_WORDS - 1)]);
      nextPc = <u16>(pcNow + 2);
      cpu.rptCnt = cnt;
      cpu.inRpt = true;
      cpu.pc = nextPc;
      cpu.cycles++;
      return;
    }

    case OP_RPTB: {
      const endAddr = unchecked(cpu.prog[(<i32>pcNow + 1) & (PROG_WORDS - 1)]);
      nextPc = <u16>(pcNow + 2);
      cpu.rsa = nextPc;
      cpu.rea = endAddr;
      cpu.inBlockRpt = true;
      cpu.pc = nextPc;
      cpu.cycles++;
      return;
    }

    case OP_B: {
      const target = unchecked(cpu.prog[(<i32>pcNow + 1) & (PROG_WORDS - 1)]);
      nextPc = target;
      break;
    }

    case OP_BC_NZ: {
      const target = unchecked(cpu.prog[(<i32>pcNow + 1) & (PROG_WORDS - 1)]);
      const acc = dstIsB ? cpu.accB : cpu.accA;
      if (acc != 0) {
        nextPc = target;
      } else {
        nextPc = <u16>(pcNow + 2);
      }
      break;
    }

    case OP_MAC_XY: {
      // Dual-operand MAC: mod encodes [modX(2b) | modY(2b)] -> 0=*AR,1=*AR+,2=*AR-,3=*AR+%
      const mx = decodeDualMod((mod >> 2) & 3);
      const my = decodeDualMod(mod & 3);
      const ax = cpu.resolveAddr(mx, rx);
      const ay = cpu.resolveAddr(my, ry);
      const vx = cpu.readDataS16(ax);
      const vy = cpu.readDataS16(ay);
      const p = mul17x17Frac(vx, vy, frct);
      cpu.accA = cpu.saturateIfOvm(cpu.accA + p, false);
      cpu.macOps++;
      break;
    }

    case OP_MPY_XY: {
      const mx = decodeDualMod((mod >> 2) & 3);
      const my = decodeDualMod(mod & 3);
      const ax = cpu.resolveAddr(mx, rx);
      const ay = cpu.resolveAddr(my, ry);
      const vx = cpu.readDataS16(ax);
      const vy = cpu.readDataS16(ay);
      cpu.accA = cpu.saturateIfOvm(mul17x17Frac(vx, vy, frct), false);
      cpu.macOps++;
      break;
    }

    case OP_ST_TRN: {
      const addr = cpu.resolveAddr(mod, rx);
      cpu.writeData(addr, cpu.trn);
      break;
    }

    case OP_ADDK: {
      const imm = unchecked(cpu.prog[(<i32>pcNow + 1) & (PROG_WORDS - 1)]);
      nextPc = <u16>(pcNow + 2);
      const shift: i32 = (mod & 1) != 0 ? 16 : 0;
      const val: i64 = (<i64>(<i16>imm)) << shift;
      if (dstIsB) cpu.accB = cpu.saturateIfOvm(cpu.accB + val, true);
      else cpu.accA = cpu.saturateIfOvm(cpu.accA + val, false);
      break;
    }

    case OP_BANZ: {
      const target = unchecked(cpu.prog[(<i32>pcNow + 1) & (PROG_WORDS - 1)]);
      const arIdx = <i32>(rx & 7);
      const cur = unchecked(cpu.ar[arIdx]);
      if (cur != 0) {
        unchecked(cpu.ar[arIdx] = <u16>(cur - 1));
        nextPc = target;
      } else {
        nextPc = <u16>(pcNow + 2);
      }
      break;
    }

    default:
      cpu.halted = true;
      break;
  }

  // Handle single-instruction RPT loop
  if (cpu.inRpt) {
    if (cpu.rptCnt > 0) {
      cpu.rptCnt--;
      cpu.pc = pcNow; // repeat current instruction
      cpu.cycles++;
      return;
    } else {
      cpu.inRpt = false;
      if (op == OP_FIRS) {
        nextPc = <u16>(pcNow + 2);
      }
    }
  }

  // Handle hardware block repeat RPTB (RSA..REA, BRC)
  if (cpu.inBlockRpt && pcNow == cpu.rea) {
    if (cpu.brc > 0) {
      cpu.brc--;
      nextPc = cpu.rsa;
    } else {
      cpu.inBlockRpt = false;
    }
  }

  cpu.pc = nextPc;
  cpu.cycles++;
}

@inline
function decodeDualMod(m: u32): u32 {
  if (m == 1) return 2; // *AR+
  if (m == 2) return 1; // *AR-
  if (m == 3) return 9; // *AR+%
  return 0;             // *AR
}
