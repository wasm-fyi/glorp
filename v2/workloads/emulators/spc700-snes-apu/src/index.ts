import "./abort";
import { Spc700, ARAM_SIZE } from "./spc700";
import { decodeBrrBlock, gaussianInterp } from "./brr_echo";
import { loadApuSoundtrack } from "./programs";

const gSpc = new Spc700();
const gKatBuf = new StaticArray<i32>(16);
const gKatPrev = new StaticArray<i32>(2);

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

function runKats(spc: Spc700): u64 {
  // KAT 1: BRR ADPCM decoding filter 0 and filter 1
  spc.reset(0);
  unchecked(spc.aram[0x100] = 0x30); // shift=3, filter=0
  for (let i: u16 = 1; i <= 8; i++) {
    unchecked(spc.aram[0x100 + i] = 0x12); // nibbles +1, +2
  }
  unchecked(gKatPrev[0] = 0);
  unchecked(gKatPrev[1] = 0);
  decodeBrrBlock(spc.aram, 0x100, gKatBuf, 0, gKatPrev, 0);
  // nibble 1 << 3 >> 1 = 4; nibble 2 << 3 >> 1 = 8
  if (unchecked(gKatBuf[0]) != 4 || unchecked(gKatBuf[1]) != 8) return 0xDEAD0001;

  // KAT 2: Gaussian interpolation unity gain & symmetry
  const gMid = gaussianInterp(128, 1000, 1000, 1000, 1000);
  if (gMid < 900 || gMid > 1050) return 0xDEAD0002;
  if (gaussianInterp(64, 100, 200, 300, 400) != gaussianInterp(191, 400, 300, 200, 100)) return 0xDEAD0004;

  // KAT 3: SPC700 MUL YA and DIV YA, X
  spc.reset(0x0200);
  unchecked(spc.aram[0x0200] = 0xE8); unchecked(spc.aram[0x0201] = 17); // MOV A, #17
  unchecked(spc.aram[0x0202] = 0x8D); unchecked(spc.aram[0x0203] = 20); // MOV Y, #20
  unchecked(spc.aram[0x0204] = 0xCF); // MUL YA -> YA = 340 = 0x0154 (Y=1, A=0x54)
  unchecked(spc.aram[0x0205] = 0xCD); unchecked(spc.aram[0x0206] = 11); // MOV X, #11
  unchecked(spc.aram[0x0207] = 0x9E); // DIV YA, X -> A = 30, Y = 10
  unchecked(spc.aram[0x0208] = 0xFF); // STOP
  for (let i: i32 = 0; i < 10 && !spc.halted; i++) spc.step();
  if (!spc.halted || spc.a != 30 || spc.y != 10) return 0xDEAD0003;

  return 0;
}

export function benchmark(): u64 {
  const katErr = runKats(gSpc);
  if (katErr != 0) return katErr;

  loadApuSoundtrack(gSpc);

  let h: u64 = 0xcbf29ce484222325;
  let nonZeroSamples: u32 = 0;

  // Step SPC700 CPU (~16 cycles per S-DSP 32kHz audio sample) for 2048 stereo samples
  for (let sample: i32 = 0; sample < 2048; sample++) {
    for (let c: i32 = 0; c < 8 && !gSpc.halted; c++) {
      gSpc.step();
    }
    const lr = gSpc.dsp.stepSample(gSpc.aram);
    if (lr != 0) nonZeroSamples++;
    h = mix64(h, <u64>lr);
  }

  // Finish remaining SPC700 driver steps if not halted yet
  for (let i: i32 = 0; i < 4096 && !gSpc.halted; i++) {
    gSpc.step();
  }

  if (nonZeroSamples < 500) return 0xDEAD0010;

  // Fold echo ARAM region ($6000..$7FFF) with v128 SIMD
  let echoVec = i64x2.splat(0x517cc1b727220a95);
  const aramPtr = changetype<usize>(gSpc.aram);
  for (let off: usize = 0x6000; off < 0x8000; off += 16) {
    const v = v128.load(aramPtr + off);
    echoVec = i64x2.add(v128.xor(echoVec, v), i64x2.shl(v, 4));
  }
  h = mix64(h, <u64>i64x2.extract_lane(echoVec, 0));
  h = mix64(h, <u64>i64x2.extract_lane(echoVec, 1));
  h = mix64(h, gSpc.cycles);
  h = mix64(h, <u64>nonZeroSamples);
  h = mix64(h, <u64>ARAM_SIZE);
  return h;
}
