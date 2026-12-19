// True-Stereo Room Impulse Response (RIR) synthesizer.
// Generates 16,384-sample (64 uniform partitions x 256 samples) concert-hall and cathedral
// acoustic impulse responses using early image-source taps + 8-line Hadamard FDN with
// frequency-dependent absorption damping.

import { BLOCK_SIZE, FFT_SIZE, SPEC_STRIDE, fftRealForwardToBins } from "./fft";

export const NUM_PARTITIONS: i32 = 64;
export const IR_LENGTH: i32 = NUM_PARTITIONS * BLOCK_SIZE;  // 16,384 samples (~371 ms @ 44.1 kHz)

// Scratch buffers for synthesizing a 16,384-sample time-domain IR before FFT partitioning
const gIrTime = new StaticArray<f32>(IR_LENGTH);
const gIrPad = new StaticArray<f32>(FFT_SIZE);

// 8-channel Feedback Delay Network (FDN) state with mutually prime delay lengths
const FDN_CH: i32 = 8;
const FDN_MAX_DEL: i32 = 600;
const gFdnBuf = new StaticArray<f32>(FDN_CH * FDN_MAX_DEL);
const gFdnPos = new StaticArray<i32>(FDN_CH);
const gFdnLpf = new StaticArray<f32>(FDN_CH);
const gFdnDelays = new StaticArray<i32>(FDN_CH);
const gFdnIn = new StaticArray<f32>(FDN_CH);
const gFdnOut = new StaticArray<f32>(FDN_CH);

@inline
function xorshift32(s: u32): u32 {
  s ^= s << 13;
  s ^= s >>> 17;
  s ^= s << 5;
  return s;
}

// Synthesize one channel of a 16,384-sample Room Impulse Response into gIrTime
function synthesizeChannelIr(
  seed: u32,
  rt60Decay: f32,
  hfDamp: f32,
  earlySpread: i32,
  directGain: f32
): void {
  memory.fill(changetype<usize>(gIrTime), 0, <usize>(IR_LENGTH << 2));
  memory.fill(changetype<usize>(gFdnBuf), 0, <usize>(FDN_CH * FDN_MAX_DEL * 4));
  memory.fill(changetype<usize>(gFdnPos), 0, <usize>(FDN_CH << 2));
  memory.fill(changetype<usize>(gFdnLpf), 0, <usize>(FDN_CH << 2));

  // Mutually prime FDN delay line lengths (in samples)
  unchecked((gFdnDelays[0] = 149 + earlySpread));
  unchecked((gFdnDelays[1] = 211 + earlySpread));
  unchecked((gFdnDelays[2] = 263 + earlySpread));
  unchecked((gFdnDelays[3] = 317 + earlySpread));
  unchecked((gFdnDelays[4] = 379 + earlySpread));
  unchecked((gFdnDelays[5] = 433 + earlySpread));
  unchecked((gFdnDelays[6] = 491 + earlySpread));
  unchecked((gFdnDelays[7] = 547 + earlySpread));

  let rng: u32 = seed;

  // 1. Direct arrival + 18 discrete early geometric room-wall reflections (0..38 ms)
  unchecked((gIrTime[0] = directGain));
  let tapPos: i32 = 28 + (earlySpread & 15);
  let tapAmp: f32 = 0.42;
  for (let r: i32 = 0; r < 18; r++) {
    rng = xorshift32(rng);
    const gap: i32 = 34 + <i32>(rng & 95);
    tapPos += gap;
    if (tapPos < IR_LENGTH - 1) {
      const sign: f32 = (rng & 256) != 0 ? 1.0 : -1.0;
      const jitter: f32 = 0.75 + 0.5 * (<f32>((rng >>> 9) & 1023) / 1024.0);
      unchecked((gIrTime[tapPos] += sign * tapAmp * jitter));
    }
    tapAmp *= 0.87;
  }

  // 2. Dense 8-channel Hadamard FDN reverberation tail
  const feedback: f32 = rt60Decay;
  const oneMinusDamp: f32 = 1.0 - hfDamp;
  const hadamardScale: f32 = 0.35355339;  // 1 / sqrt(8)

  for (let n: i32 = 0; n < IR_LENGTH; n++) {
    // Inject early reflections + initial impulse into the 8 FDN lines
    const excite: f32 = n < 1800 ? unchecked(gIrTime[n]) : 0.0;

    let wetSum: f32 = 0.0;
    for (let c: i32 = 0; c < FDN_CH; c++) {
      const del = unchecked(gFdnDelays[c]);
      const pos = unchecked(gFdnPos[c]);
      const idx = c * FDN_MAX_DEL + pos;
      const raw = unchecked(gFdnBuf[idx]);

      // 1-pole frequency-dependent air/wall absorption damping
      const lpf = oneMinusDamp * raw + hfDamp * unchecked(gFdnLpf[c]);
      unchecked((gFdnLpf[c] = lpf));
      unchecked((gFdnOut[c] = lpf));

      const tapSign: f32 = (c & 1) == 0 ? 1.0 : -1.0;
      wetSum += tapSign * lpf;
    }

    // 8x8 Walsh-Hadamard orthogonal feedback mixing (energy-preserving)
    const o0 = unchecked(gFdnOut[0]);
    const o1 = unchecked(gFdnOut[1]);
    const o2 = unchecked(gFdnOut[2]);
    const o3 = unchecked(gFdnOut[3]);
    const o4 = unchecked(gFdnOut[4]);
    const o5 = unchecked(gFdnOut[5]);
    const o6 = unchecked(gFdnOut[6]);
    const o7 = unchecked(gFdnOut[7]);

    const a0 = o0 + o1;
    const a1 = o0 - o1;
    const a2 = o2 + o3;
    const a3 = o2 - o3;
    const a4 = o4 + o5;
    const a5 = o4 - o5;
    const a6 = o6 + o7;
    const a7 = o6 - o7;

    const b0 = a0 + a2;
    const b1 = a1 + a3;
    const b2 = a0 - a2;
    const b3 = a1 - a3;
    const b4 = a4 + a6;
    const b5 = a5 + a7;
    const b6 = a4 - a6;
    const b7 = a5 - a7;

    const g = feedback * hadamardScale;
    unchecked((gFdnIn[0] = (b0 + b4) * g + excite * 0.25));
    unchecked((gFdnIn[1] = (b1 + b5) * g - excite * 0.22));
    unchecked((gFdnIn[2] = (b2 + b6) * g + excite * 0.19));
    unchecked((gFdnIn[3] = (b3 + b7) * g - excite * 0.17));
    unchecked((gFdnIn[4] = (b0 - b4) * g + excite * 0.21));
    unchecked((gFdnIn[5] = (b1 - b5) * g - excite * 0.18));
    unchecked((gFdnIn[6] = (b2 - b6) * g + excite * 0.16));
    unchecked((gFdnIn[7] = (b3 - b7) * g - excite * 0.15));

    for (let c: i32 = 0; c < FDN_CH; c++) {
      const del = unchecked(gFdnDelays[c]);
      let pos = unchecked(gFdnPos[c]);
      unchecked((gFdnBuf[c * FDN_MAX_DEL + pos] = gFdnIn[c]));
      pos++;
      if (pos >= del) pos = 0;
      unchecked((gFdnPos[c] = pos));
    }

    // Add gentle tail fade-out on final 512 samples so partition tail has zero truncation click
    let env: f32 = 1.0;
    if (n >= IR_LENGTH - 512) {
      env = <f32>(IR_LENGTH - n) / 512.0;
    }
    unchecked((gIrTime[n] = (gIrTime[n] + wetSum * 0.22) * env));
  }

  // Normalize IR energy so convolution maintains consistent musical headroom
  let energy: f32 = 0.0;
  for (let n: i32 = 0; n < IR_LENGTH; n++) {
    const v = unchecked(gIrTime[n]);
    energy += v * v;
  }
  const norm: f32 = 0.85 / Mathf.sqrt(energy + 1e-6);
  const vNorm = f32x4.splat(norm);
  const irBase = changetype<usize>(gIrTime);
  for (let n: i32 = 0; n < IR_LENGTH; n += 4) {
    const off: usize = <usize>(n << 2);
    v128.store(irBase + off, f32x4.mul(v128.load(irBase + off), vNorm));
  }
}

// Partition the synthesized 16,384-sample IR into 64 zero-padded 512-point FFT blocks
// stored sequentially in [dstRe, dstIm] at stride SPEC_STRIDE.
export function buildPartitionedIrBank(
  seed: u32,
  rt60Decay: f32,
  hfDamp: f32,
  earlySpread: i32,
  directGain: f32,
  dstRe: StaticArray<f32>,
  dstIm: StaticArray<f32>,
  scratchRe: StaticArray<f32>,
  scratchIm: StaticArray<f32>
): u64 {
  synthesizeChannelIr(seed, rt60Decay, hfDamp, earlySpread, directGain);

  let digest: u64 = 14695981039346656037;
  const irBase = changetype<usize>(gIrTime);
  const padBase = changetype<usize>(gIrPad);

  for (let p: i32 = 0; p < NUM_PARTITIONS; p++) {
    // Copy 256 samples of partition p and zero-pad the second 256 samples via bulk-memory
    memory.copy(padBase, irBase + <usize>((p * BLOCK_SIZE) << 2), <usize>(BLOCK_SIZE << 2));
    memory.fill(padBase + <usize>(BLOCK_SIZE << 2), 0, <usize>(BLOCK_SIZE << 2));

    const dstOff = p * SPEC_STRIDE;
    fftRealForwardToBins(gIrPad, scratchRe, scratchIm, dstRe, dstIm, dstOff);

    // Sample a few spectral bins into IR digest
    const q0: i32 = <i32>Mathf.trunc(unchecked(dstRe[dstOff + 1]) * 16384.0);
    const q1: i32 = <i32>Mathf.trunc(unchecked(dstIm[dstOff + 17]) * 16384.0);
    digest ^= (<u64><u32>q0 << 32) | <u64><u32>q1;
    digest *= 1099511628211;
  }

  return digest;
}
