// TI TMS320C54x DSP State, 40-bit Accumulators, Circular & Bit-Reversed Addressing

export const DATA_WORDS: i32 = 16384;
export const PROG_WORDS: i32 = 4096;

// Status register bit flags (ST0 / ST1)
export const ST1_FRCT: u16 = 1 << 6; // Fractional mode (x2 after 17x17 multiply)
export const ST1_OVM: u16 = 1 << 9;  // Overflow saturation mode
export const ST1_SXM: u16 = 1 << 10; // Sign-extension mode
export const ST0_C: u16 = 1 << 8;    // Carry
export const ST0_OVA: u16 = 1 << 10; // Accumulator A overflow
export const ST0_OVB: u16 = 1 << 9;  // Accumulator B overflow
export const ST0_TC: u16 = 1 << 11;  // Test/control flag

export class C54xCpu {
  data: StaticArray<u16> = new StaticArray<u16>(DATA_WORDS);
  prog: StaticArray<u16> = new StaticArray<u16>(PROG_WORDS);
  ar: StaticArray<u16> = new StaticArray<u16>(8);

  // 40-bit accumulators stored in i64, sign-extended from bit 39
  accA: i64 = 0;
  accB: i64 = 0;

  tReg: i32 = 0;   // 16-bit signed T register
  trn: u16 = 0;    // 16-bit Viterbi transition register
  bk: u16 = 0;     // Circular buffer size register
  brc: u16 = 0;    // Block repeat counter
  rsa: u16 = 0;    // Block repeat start address
  rea: u16 = 0;    // Block repeat end address
  rptCnt: u16 = 0; // Single-instruction repeat count
  inRpt: bool = false;
  inBlockRpt: bool = false;

  pc: u16 = 0;
  sp: u16 = 0x3FF0;
  dp: u16 = 0;
  st0: u16 = 0;
  st1: u16 = ST1_SXM | ST1_FRCT | ST1_OVM;
  arp: u16 = 0;
  halted: bool = false;
  cycles: u64 = 0;
  macOps: u64 = 0;
  acsOps: u64 = 0;

  reset(): void {
    memory.fill(changetype<usize>(this.data), 0, <usize>DATA_WORDS * 2);
    memory.fill(changetype<usize>(this.prog), 0, <usize>PROG_WORDS * 2);
    memory.fill(changetype<usize>(this.ar), 0, 16);
    this.accA = 0;
    this.accB = 0;
    this.tReg = 0;
    this.trn = 0;
    this.bk = 0;
    this.brc = 0;
    this.rsa = 0;
    this.rea = 0;
    this.rptCnt = 0;
    this.inRpt = false;
    this.inBlockRpt = false;
    this.pc = 0;
    this.sp = 0x3FF0;
    this.dp = 0;
    this.st0 = 0;
    this.st1 = ST1_SXM | ST1_FRCT | ST1_OVM;
    this.arp = 0;
    this.halted = false;
    this.cycles = 0;
    this.macOps = 0;
    this.acsOps = 0;
  }

  @inline
  signExt40(v: i64): i64 {
    // Sign-extend 40-bit value (bit 39 is sign)
    return (v << 24) >> 24;
  }

  @inline
  saturateIfOvm(v: i64, accIsB: bool): i64 {
    const ext = this.signExt40(v);
    // Overflow outside 32-bit signed range when guard bits (39..31) differ
    const min32: i64 = -2147483648;
    const max32: i64 = 2147483647;
    if (ext < min32 || ext > max32) {
      this.st0 |= accIsB ? ST0_OVB : ST0_OVA;
      if ((this.st1 & ST1_OVM) != 0) {
        return ext < 0 ? min32 : max32;
      }
    }
    return ext;
  }

  @inline
  readData(addr: u16): u16 {
    return unchecked(this.data[<i32>addr & (DATA_WORDS - 1)]);
  }

  @inline
  writeData(addr: u16, val: u16): void {
    unchecked(this.data[<i32>addr & (DATA_WORDS - 1)] = val);
  }

  @inline
  readDataS16(addr: u16): i32 {
    return <i32>(<i16>this.readData(addr));
  }

  // Authentic TMS320C54x circular buffer addressing using BK
  @inline
  circularStep(addr: u16, step: i32): u16 {
    const bkVal = <i32>this.bk;
    if (bkVal <= 1) {
      return <u16>(<i32>addr + step);
    }
    // Find smallest power of 2 >= bkVal (number of low bits = nb)
    let pow2: i32 = 1;
    while (pow2 < bkVal && pow2 < 65536) {
      pow2 <<= 1;
    }
    const mask: i32 = pow2 - 1;
    const base: i32 = <i32>addr & ~mask;
    let idx: i32 = (<i32>addr & mask) + step;
    // Wrap within [0, bkVal - 1]
    while (idx >= bkVal) idx -= bkVal;
    while (idx < 0) idx += bkVal;
    return <u16>(base | idx);
  }

  // Authentic TMS320C54x bit-reversed addressing (reverse-carry addition)
  @inline
  bitRevStep(addr: u16, step: u16): u16 {
    let a: u32 = <u32>addr;
    let s: u32 = <u32>step;
    // Reverse-carry addition: propagate carries left-to-right from bit 15 down
    let bit: u32 = 0x8000;
    while (bit != 0) {
      if ((s & bit) != 0) {
        let p: u32 = bit;
        while (p != 0 && (a & p) != 0) {
          a &= ~p;
          p >>= 1;
        }
        a |= p;
      }
      bit >>= 1;
    }
    return <u16>a;
  }

  // Indirect addressing resolution + post-modification
  resolveAddr(modBits: u32, rx: u32): u16 {
    const idx = <i32>(rx & 7);
    const cur = unchecked(this.ar[idx]);
    const ar0 = unchecked(this.ar[0]);
    let next = cur;

    // 4-bit MOD field:
    // 0: *ARx (no mod)
    // 1: *ARx-
    // 2: *ARx+
    // 3: *+ARx (pre-inc)
    // 4: *ARx-0
    // 5: *ARx+0
    // 6: *ARx-0B (bit-reversed sub)
    // 7: *ARx+0B (bit-reversed add)
    // 8: *ARx-% (circular dec)
    // 9: *ARx+% (circular inc)
    // 10: *ARx-0% (circular - AR0)
    // 11: *ARx+0% (circular + AR0)
    if (modBits == 1) {
      next = <u16>(cur - 1);
    } else if (modBits == 2) {
      next = <u16>(cur + 1);
    } else if (modBits == 3) {
      next = <u16>(cur + 1);
      unchecked(this.ar[idx] = next);
      return next;
    } else if (modBits == 4) {
      next = <u16>(<i32>cur - <i32>(<i16>ar0));
    } else if (modBits == 5) {
      next = <u16>(<i32>cur + <i32>(<i16>ar0));
    } else if (modBits == 6) {
      next = this.bitRevStep(cur, ar0);
    } else if (modBits == 7) {
      next = this.bitRevStep(cur, ar0);
    } else if (modBits == 8) {
      next = this.circularStep(cur, -1);
    } else if (modBits == 9) {
      next = this.circularStep(cur, 1);
    } else if (modBits == 10) {
      next = this.circularStep(cur, -<i32>(<i16>ar0));
    } else if (modBits == 11) {
      next = this.circularStep(cur, <i32>(<i16>ar0));
    }

    unchecked(this.ar[idx] = next);
    return cur;
  }
}
