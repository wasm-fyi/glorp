import { C54xCpu } from "./c54x_state";
import {
  insn,
  MMR_AR0,
  MMR_AR1,
  MMR_AR2,
  MMR_AR3,
  MMR_AR4,
  MMR_AR5,
  MMR_BK,
  MMR_BRC,
  MMR_T,
  OP_ADD,
  OP_ADDK,
  OP_ADD_AB,
  OP_BANZ,
  OP_CMPS,
  OP_IDLE,
  OP_LD,
  OP_LD_T,
  OP_LMS,
  OP_MAC,
  OP_MACR,
  OP_MAC_XY,
  OP_MAR,
  OP_MAS,
  OP_MPY,
  OP_MPY_XY,
  OP_NOP,
  OP_RPT,
  OP_RPTB,
  OP_SAT,
  OP_SFTA,
  OP_STH,
  OP_STL,
  OP_STM,
  OP_ST_TRN,
  OP_SUB,
  OP_SUB_AB,
} from "./c54x_exec";

function emit(cpu: C54xCpu, idx: i32, w: u16): i32 {
  unchecked(cpu.prog[idx] = w);
  return idx + 1;
}

// Program 1: 32-tap Circular-Buffer FIR Filter using BK=32 + MACR + RPT
export function loadFirProgram(cpu: C54xCpu, seed: u32): void {
  cpu.reset();
  let rng = seed;
  // Data memory:
  // 0x0100..0x011F: 32-sample circular delay buffer (BK=32)
  // 0x0200..0x021F: 32 FIR Q15 coefficients (low-pass Hamming-windowed sinc approx)
  // 0x0300..0x037F: 128 input samples
  // 0x0400..0x047F: 128 output samples
  for (let i: i32 = 0; i < 32; i++) {
    const d = i - 16;
    const w = 1600 - d * d * 5;
    cpu.writeData(<u16>(0x0200 + i), <u16>(<i16>w));
    cpu.writeData(<u16>(0x0100 + i), 0);
  }
  for (let i: i32 = 0; i < 128; i++) {
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;
    const tone = ((i * 7) & 31) < 16 ? 4096 : -4096;
    const noise = <i32>(<i16>(rng & 0x3FF)) - 512;
    cpu.writeData(<u16>(0x0300 + i), <u16>(<i16>(tone + noise)));
  }

  let pc: i32 = 0;
  pc = emit(cpu, pc, insn(OP_STM, MMR_BK, 0, 0));
  pc = emit(cpu, pc, 32); // BK = 32
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR1, 0, 0));
  pc = emit(cpu, pc, 0x0100); // AR1 = circular delay buffer
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR2, 0, 0));
  pc = emit(cpu, pc, 0x0200); // AR2 = coefficients
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR3, 0, 0));
  pc = emit(cpu, pc, 0x0300); // AR3 = input stream
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR4, 0, 0));
  pc = emit(cpu, pc, 0x0400); // AR4 = output stream
  pc = emit(cpu, pc, insn(OP_STM, MMR_BRC, 0, 0));
  pc = emit(cpu, pc, 127); // 128 samples

  const loopStart = pc;
  pc = emit(cpu, pc, insn(OP_RPTB, 0, 0, 0));
  const rptbEndSlot = pc;
  pc = emit(cpu, pc, 0); // patched below

  // Copy next input sample into circular delay buffer at *AR1
  pc = emit(cpu, pc, insn(OP_LD, 2, 3, 0)); // LD *AR3+, A
  pc = emit(cpu, pc, insn(OP_STH, 0, 1, 0)); // STH A, *AR1
  // Clear A, run 32-tap MAC_XY (*AR1+%, *AR2+%)
  pc = emit(cpu, pc, insn(OP_MPY_XY, (3 << 2) | 3, 1, 2)); // MPY *AR1+%, *AR2+% -> A
  pc = emit(cpu, pc, insn(OP_RPT, 0, 0, 0));
  pc = emit(cpu, pc, 30); // repeat 31 times
  pc = emit(cpu, pc, insn(OP_MAC_XY, (3 << 2) | 3, 1, 2));
  pc = emit(cpu, pc, insn(OP_SAT, 0, 0, 0));
  pc = emit(cpu, pc, insn(OP_MAR, 9, 1, 0)); // advance AR1+% by 1 for ring shift
  const loopEnd = pc;
  pc = emit(cpu, pc, insn(OP_STH, 2, 4, 0)); // STH A, *AR4+

  unchecked(cpu.prog[rptbEndSlot] = <u16>loopEnd);
  pc = emit(cpu, pc, insn(OP_IDLE, 0, 0, 0));
  let _unused = loopStart;
}

// Program 2: Bit-reversed Radix-2 DIT FFT Butterfly + Guard-Bit Saturation
export function loadFftProgram(cpu: C54xCpu, seed: u32): void {
  cpu.reset();
  let rng = seed ^ 0x55AA33CC;
  // 64-point real/imag buffers:
  // 0x0500..0x053F: input time-domain real
  // 0x0600..0x063F: bit-reversed output real
  // 0x0700..0x073F: twiddle W_re
  // 0x0740..0x077F: twiddle W_im
  for (let i: i32 = 0; i < 64; i++) {
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;
    const sample = <i16>((rng & 0x1FFF) - 4096);
    cpu.writeData(<u16>(0x0500 + i), <u16>sample);
    cpu.writeData(<u16>(0x0700 + i), <u16>(<i16>(32767 - i * 480)));
    cpu.writeData(<u16>(0x0740 + i), <u16>(<i16>(-i * 380)));
  }

  let pc: i32 = 0;
  // Step 1: Bit-reversed scatter from 0x0500 -> 0x0600 using *AR2+0B
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR0, 0, 0));
  pc = emit(cpu, pc, 32); // half of 64 for 6-bit bit-reversal in 16-bit reg: 0x0400 -> bit 10 -> use 0x0200?
  // Wait: bitRevStep reverses from bit 15 down, so 6-bit reversal of 64 elements uses AR0 = 0x0400 (bit 10)
  // and base 0x0600! Let's use AR0 = 0x0400 so indices 0..63 step in 6-bit bit-reversed order:
  unchecked(cpu.prog[pc - 1] = 0x0400);
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR1, 0, 0));
  pc = emit(cpu, pc, 0x0500);
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR2, 0, 0));
  pc = emit(cpu, pc, 0x0600);
  pc = emit(cpu, pc, insn(OP_STM, MMR_BRC, 0, 0));
  pc = emit(cpu, pc, 63);

  pc = emit(cpu, pc, insn(OP_RPTB, 0, 0, 0));
  const brEndSlot = pc;
  pc = emit(cpu, pc, 0);
  pc = emit(cpu, pc, insn(OP_LD, 2, 1, 0)); // LD *AR1+, A
  const brEnd = pc;
  pc = emit(cpu, pc, insn(OP_STH, 7, 2, 0)); // STH A, *AR2+0B
  unchecked(cpu.prog[brEndSlot] = <u16>brEnd);

  // Step 2: 32 butterfly pairs combining bit-reversed pairs with twiddles
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR1, 0, 0));
  pc = emit(cpu, pc, 0x0600); // even elements
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR2, 0, 0));
  pc = emit(cpu, pc, 0x0620); // odd elements
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR3, 0, 0));
  pc = emit(cpu, pc, 0x0700); // twiddles
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR4, 0, 0));
  pc = emit(cpu, pc, 0x0800); // butterfly output
  pc = emit(cpu, pc, insn(OP_STM, MMR_BRC, 0, 0));
  pc = emit(cpu, pc, 31);

  pc = emit(cpu, pc, insn(OP_RPTB, 0, 0, 0));
  const bfEndSlot = pc;
  pc = emit(cpu, pc, 0);
  pc = emit(cpu, pc, insn(OP_LD_T, 0, 3, 0)); // T = *AR3 (twiddle)
  pc = emit(cpu, pc, insn(OP_MPY, 0, 2, 1));  // B = T * *AR2 (Q31)
  pc = emit(cpu, pc, insn(OP_LD, 0, 1, 0));   // A = *AR1
  pc = emit(cpu, pc, insn(OP_ADD_AB, 0, 0, 0)); // A = X + W*Y
  pc = emit(cpu, pc, insn(OP_STH, 2, 4, 0));  // store sum to *AR4+
  pc = emit(cpu, pc, insn(OP_LD, 2, 1, 0));   // A = *AR1++
  pc = emit(cpu, pc, insn(OP_SUB_AB, 0, 0, 0)); // A = X - W*Y
  pc = emit(cpu, pc, insn(OP_MAR, 2, 2, 0));  // AR2++
  pc = emit(cpu, pc, insn(OP_MAR, 2, 3, 0));  // AR3++
  const bfEnd = pc;
  pc = emit(cpu, pc, insn(OP_STH, 2, 4, 1));  // wait: store A (*AR4+); ry&1=0 -> A
  unchecked(cpu.prog[pc - 1] = insn(OP_STH, 2, 4, 0));
  unchecked(cpu.prog[bfEndSlot] = <u16>bfEnd);

  pc = emit(cpu, pc, insn(OP_IDLE, 0, 0, 0));
}

// Program 3: Viterbi Add-Compare-Select (ACS) Decoder Loop using CMPS + TRN
export function loadViterbiProgram(cpu: C54xCpu, seed: u32): void {
  cpu.reset();
  let rng = seed ^ 0x99887766;
  // 0x0900..0x093F: 64 branch metric pairs (hi=m0, lo=m1) packed or separate
  // 0x0A00..0x0A3F: surviving path metrics
  // 0x0B00..0x0B3F: TRN traceback history words
  for (let i: i32 = 0; i < 64; i++) {
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;
    cpu.writeData(<u16>(0x0900 + i * 2), <u16>(<i16>((rng & 0x7FF) - 1024)));
    cpu.writeData(<u16>(0x0900 + i * 2 + 1), <u16>(<i16>(((rng >> 12) & 0x7FF) - 1024)));
  }

  let pc: i32 = 0;
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR1, 0, 0));
  pc = emit(cpu, pc, 0x0900); // branch metrics
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR2, 0, 0));
  pc = emit(cpu, pc, 0x0A00); // surviving metrics
  pc = emit(cpu, pc, insn(OP_STM, MMR_AR3, 0, 0));
  pc = emit(cpu, pc, 0x0B00); // TRN decisions
  pc = emit(cpu, pc, insn(OP_STM, MMR_BRC, 0, 0));
  pc = emit(cpu, pc, 63);

  pc = emit(cpu, pc, insn(OP_RPTB, 0, 0, 0));
  const endSlot = pc;
  pc = emit(cpu, pc, 0);
  // Load metric0 into A_high, metric1 into A_low via shift
  pc = emit(cpu, pc, insn(OP_LD, 2, 1, 0));    // A = metric0 << 16 (*AR1+)
  pc = emit(cpu, pc, insn(OP_LD, 2, 1, 1));    // B = metric1 << 16 (*AR1+)
  pc = emit(cpu, pc, insn(OP_SFTA, 8, 0, 1));  // B >>= 8 (wait: signed 4-bit shift -8)
  pc = emit(cpu, pc, insn(OP_SFTA, 8, 0, 1));  // B >>= 8 -> metric1 now in low 16 bits!
  pc = emit(cpu, pc, insn(OP_ADD_AB, 0, 0, 0)); // A = (metric0 << 16) | metric1
  pc = emit(cpu, pc, insn(OP_CMPS, 2, 2, 0));  // Compare A_hi vs A_lo -> *AR2+, shift TRN
  const endPc = pc;
  pc = emit(cpu, pc, insn(OP_ST_TRN, 2, 3, 0)); // *AR3+ = TRN
  unchecked(cpu.prog[endSlot] = <u16>endPc);

  pc = emit(cpu, pc, insn(OP_IDLE, 0, 0, 0));
}
