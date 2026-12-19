// Uniformly Partitioned FFT Overlap-Save True-Stereo Convolver Engine.
// Uses a circular Frequency-Domain Delay Line (FDL), Wasm SIMD128 f32x4 complex MAC
// across all 64 partitions (16,384-sample IRs), and Wasm bulk-memory overlap-save shifts.

import {
  BLOCK_SIZE,
  FFT_SIZE,
  SPEC_STRIDE,
  fftRealForwardToBins,
  ifftHermitianOverlapSave,
} from "./fft";
import { NUM_PARTITIONS, buildPartitionedIrBank } from "./room_ir";

const BANK_FLOATS: i32 = NUM_PARTITIONS * SPEC_STRIDE;  // 64 * 260 = 16,640 floats

// Scratch FFT buffers
const gScratchRe = new StaticArray<f32>(FFT_SIZE);
const gScratchIm = new StaticArray<f32>(FFT_SIZE);

// Overlap-save sliding input frames [prev_256 | curr_256] for L & R channels
const gWinL = new StaticArray<f32>(FFT_SIZE);
const gWinR = new StaticArray<f32>(FFT_SIZE);

// Circular Frequency-Domain Delay Line (FDL): 64 spectral blocks x 260 bins (L & R)
const gFdlLRe = new StaticArray<f32>(BANK_FLOATS);
const gFdlLIm = new StaticArray<f32>(BANK_FLOATS);
const gFdlRRe = new StaticArray<f32>(BANK_FLOATS);
const gFdlRIm = new StaticArray<f32>(BANK_FLOATS);

// Preset 0 ("Concert Hall") True-Stereo 2x2 IR spectral partition banks (LL, LR, RL, RR)
const gIr0LLRe = new StaticArray<f32>(BANK_FLOATS);
const gIr0LLIm = new StaticArray<f32>(BANK_FLOATS);
const gIr0LRRe = new StaticArray<f32>(BANK_FLOATS);
const gIr0LRIm = new StaticArray<f32>(BANK_FLOATS);
const gIr0RLRe = new StaticArray<f32>(BANK_FLOATS);
const gIr0RLIm = new StaticArray<f32>(BANK_FLOATS);
const gIr0RRRe = new StaticArray<f32>(BANK_FLOATS);
const gIr0RRIm = new StaticArray<f32>(BANK_FLOATS);

// Preset 1 ("Stone Cathedral") True-Stereo 2x2 IR spectral partition banks (LL, LR, RL, RR)
const gIr1LLRe = new StaticArray<f32>(BANK_FLOATS);
const gIr1LLIm = new StaticArray<f32>(BANK_FLOATS);
const gIr1LRRe = new StaticArray<f32>(BANK_FLOATS);
const gIr1LRIm = new StaticArray<f32>(BANK_FLOATS);
const gIr1RLRe = new StaticArray<f32>(BANK_FLOATS);
const gIr1RLIm = new StaticArray<f32>(BANK_FLOATS);
const gIr1RRRe = new StaticArray<f32>(BANK_FLOATS);
const gIr1RRIm = new StaticArray<f32>(BANK_FLOATS);

// Spectral accumulators (L and R, 260 bins padded to 4-wide SIMD128)
const gAccLRe = new StaticArray<f32>(SPEC_STRIDE);
const gAccLIm = new StaticArray<f32>(SPEC_STRIDE);
const gAccRRe = new StaticArray<f32>(SPEC_STRIDE);
const gAccRIm = new StaticArray<f32>(SPEC_STRIDE);

// Secondary output buffers used during live preset crossfading
const gAltOutL = new StaticArray<f32>(BLOCK_SIZE);
const gAltOutR = new StaticArray<f32>(BLOCK_SIZE);

let gFdlHead: i32 = 0;

export function resetConvolverState(): void {
  memory.fill(changetype<usize>(gWinL), 0, <usize>(FFT_SIZE << 2));
  memory.fill(changetype<usize>(gWinR), 0, <usize>(FFT_SIZE << 2));
  memory.fill(changetype<usize>(gFdlLRe), 0, <usize>(BANK_FLOATS << 2));
  memory.fill(changetype<usize>(gFdlLIm), 0, <usize>(BANK_FLOATS << 2));
  memory.fill(changetype<usize>(gFdlRRe), 0, <usize>(BANK_FLOATS << 2));
  memory.fill(changetype<usize>(gFdlRIm), 0, <usize>(BANK_FLOATS << 2));
  gFdlHead = 0;
}

export function initRoomPresets(): u64 {
  let h: u64 = 14695981039346656037;

  // Preset 0: Warm Concert Hall (tighter early reflections, moderate decay)
  h ^= buildPartitionedIrBank(0x13579BDF, 0.77, 0.28, 0, 0.68, gIr0LLRe, gIr0LLIm, gScratchRe, gScratchIm);
  h *= 1099511628211;
  h ^= buildPartitionedIrBank(0x2468ACE1, 0.75, 0.34, 17, 0.24, gIr0LRRe, gIr0LRIm, gScratchRe, gScratchIm);
  h *= 1099511628211;
  h ^= buildPartitionedIrBank(0x369CF147, 0.75, 0.33, 23, 0.24, gIr0RLRe, gIr0RLIm, gScratchRe, gScratchIm);
  h *= 1099511628211;
  h ^= buildPartitionedIrBank(0x48BF269D, 0.77, 0.27, 7, 0.68, gIr0RRRe, gIr0RRIm, gScratchRe, gScratchIm);
  h *= 1099511628211;

  // Preset 1: Stone Cathedral (longer bright tail, wider stereo cross-feed)
  h ^= buildPartitionedIrBank(0x5A7C9E13, 0.86, 0.16, 31, 0.52, gIr1LLRe, gIr1LLIm, gScratchRe, gScratchIm);
  h *= 1099511628211;
  h ^= buildPartitionedIrBank(0x6B8DAF25, 0.85, 0.19, 43, 0.35, gIr1LRRe, gIr1LRIm, gScratchRe, gScratchIm);
  h *= 1099511628211;
  h ^= buildPartitionedIrBank(0x7C9EB037, 0.85, 0.18, 37, 0.35, gIr1RLRe, gIr1RLIm, gScratchRe, gScratchIm);
  h *= 1099511628211;
  h ^= buildPartitionedIrBank(0x8DAFC149, 0.86, 0.15, 29, 0.52, gIr1RRRe, gIr1RRIm, gScratchRe, gScratchIm);
  h *= 1099511628211;

  return h;
}

// SIMD128 complex multiply-accumulate for one True-Stereo 2x2 IR bank across all 64 FDL partitions:
//   AccL += FDL_L[slot] * IR_LL[p] + FDL_R[slot] * IR_RL[p]
//   AccR += FDL_L[slot] * IR_LR[p] + FDL_R[slot] * IR_RR[p]
function accumulatePresetFdlSimd(
  irLLRe: StaticArray<f32>,
  irLLIm: StaticArray<f32>,
  irLRRe: StaticArray<f32>,
  irLRIm: StaticArray<f32>,
  irRLRe: StaticArray<f32>,
  irRLIm: StaticArray<f32>,
  irRRRe: StaticArray<f32>,
  irRRIm: StaticArray<f32>,
  numPartitions: i32
): void {
  const accLReBase = changetype<usize>(gAccLRe);
  const accLImBase = changetype<usize>(gAccLIm);
  const accRReBase = changetype<usize>(gAccRRe);
  const accRImBase = changetype<usize>(gAccRIm);

  memory.fill(accLReBase, 0, <usize>(SPEC_STRIDE << 2));
  memory.fill(accLImBase, 0, <usize>(SPEC_STRIDE << 2));
  memory.fill(accRReBase, 0, <usize>(SPEC_STRIDE << 2));
  memory.fill(accRImBase, 0, <usize>(SPEC_STRIDE << 2));

  const fdlLReBase = changetype<usize>(gFdlLRe);
  const fdlLImBase = changetype<usize>(gFdlLIm);
  const fdlRReBase = changetype<usize>(gFdlRRe);
  const fdlRImBase = changetype<usize>(gFdlRIm);

  const pLLReBase = changetype<usize>(irLLRe);
  const pLLImBase = changetype<usize>(irLLIm);
  const pLRReBase = changetype<usize>(irLRRe);
  const pLRImBase = changetype<usize>(irLRIm);
  const pRLReBase = changetype<usize>(irRLRe);
  const pRLImBase = changetype<usize>(irRLIm);
  const pRRReBase = changetype<usize>(irRRRe);
  const pRRImBase = changetype<usize>(irRRIm);

  const strideBytes: usize = <usize>(SPEC_STRIDE << 2);

  for (let p: i32 = 0; p < numPartitions; p++) {
    let slot = gFdlHead - p;
    if (slot < 0) slot += NUM_PARTITIONS;

    const fdlOff: usize = <usize>slot * strideBytes;
    const irOff: usize = <usize>p * strideBytes;

    const flReP = fdlLReBase + fdlOff;
    const flImP = fdlLImBase + fdlOff;
    const frReP = fdlRReBase + fdlOff;
    const frImP = fdlRImBase + fdlOff;

    const hLLReP = pLLReBase + irOff;
    const hLLImP = pLLImBase + irOff;
    const hLRReP = pLRReBase + irOff;
    const hLRImP = pLRImBase + irOff;
    const hRLReP = pRLReBase + irOff;
    const hRLImP = pRLImBase + irOff;
    const hRRReP = pRRReBase + irOff;
    const hRRImP = pRRImBase + irOff;

    for (let b: usize = 0; b < strideBytes; b += 16) {
      const xlR = v128.load(flReP + b);
      const xlI = v128.load(flImP + b);
      const xrR = v128.load(frReP + b);
      const xrI = v128.load(frImP + b);

      // Left output += xl * hLL + xr * hRL
      const llR = v128.load(hLLReP + b);
      const llI = v128.load(hLLImP + b);
      const rlR = v128.load(hRLReP + b);
      const rlI = v128.load(hRLImP + b);

      let aLR = v128.load(accLReBase + b);
      let aLI = v128.load(accLImBase + b);
      aLR = f32x4.add(aLR, f32x4.sub(f32x4.mul(xlR, llR), f32x4.mul(xlI, llI)));
      aLI = f32x4.add(aLI, f32x4.add(f32x4.mul(xlR, llI), f32x4.mul(xlI, llR)));
      aLR = f32x4.add(aLR, f32x4.sub(f32x4.mul(xrR, rlR), f32x4.mul(xrI, rlI)));
      aLI = f32x4.add(aLI, f32x4.add(f32x4.mul(xrR, rlI), f32x4.mul(xrI, rlR)));
      v128.store(accLReBase + b, aLR);
      v128.store(accLImBase + b, aLI);

      // Right output += xl * hLR + xr * hRR
      const lrR = v128.load(hLRReP + b);
      const lrI = v128.load(hLRImP + b);
      const rrR = v128.load(hRRReP + b);
      const rrI = v128.load(hRRImP + b);

      let aRR = v128.load(accRReBase + b);
      let aRI = v128.load(accRImBase + b);
      aRR = f32x4.add(aRR, f32x4.sub(f32x4.mul(xlR, lrR), f32x4.mul(xlI, lrI)));
      aRI = f32x4.add(aRI, f32x4.add(f32x4.mul(xlR, lrI), f32x4.mul(xlI, lrR)));
      aRR = f32x4.add(aRR, f32x4.sub(f32x4.mul(xrR, rrR), f32x4.mul(xrI, rrI)));
      aRI = f32x4.add(aRI, f32x4.add(f32x4.mul(xrR, rrI), f32x4.mul(xrI, rrR)));
      v128.store(accRReBase + b, aRR);
      v128.store(accRImBase + b, aRI);
    }
  }
}

// Process one 256-sample stereo block with zero algorithmic latency.
// `presetMix` in [0.0, 1.0]: 0.0 = pure Concert Hall, 1.0 = pure Stone Cathedral,
// intermediate values crossfade smoothly between both live FDL outputs.
export function processStereoBlock(
  inL: StaticArray<f32>,
  inR: StaticArray<f32>,
  outL: StaticArray<f32>,
  outR: StaticArray<f32>,
  presetMix: f32
): void {
  const halfBytes: usize = <usize>(BLOCK_SIZE << 2);
  const winLBase = changetype<usize>(gWinL);
  const winRBase = changetype<usize>(gWinR);

  // 1. Bulk-memory overlap-save sliding shift: [prev_256 | curr_256]
  memory.copy(winLBase, winLBase + halfBytes, halfBytes);
  memory.copy(winLBase + halfBytes, changetype<usize>(inL), halfBytes);
  memory.copy(winRBase, winRBase + halfBytes, halfBytes);
  memory.copy(winRBase + halfBytes, changetype<usize>(inR), halfBytes);

  // 2. Advance FDL ring head and forward-FFT new stereo frames directly into FDL
  gFdlHead++;
  if (gFdlHead >= NUM_PARTITIONS) gFdlHead = 0;
  const fdlOffsetFloats = gFdlHead * SPEC_STRIDE;

  fftRealForwardToBins(gWinL, gScratchRe, gScratchIm, gFdlLRe, gFdlLIm, fdlOffsetFloats);
  fftRealForwardToBins(gWinR, gScratchRe, gScratchIm, gFdlRRe, gFdlRIm, fdlOffsetFloats);

  // 3. Evaluate active preset(s) via SIMD128 FDL accumulation + overlap-save IFFT
  if (presetMix <= 0.0001) {
    accumulatePresetFdlSimd(
      gIr0LLRe, gIr0LLIm, gIr0LRRe, gIr0LRIm,
      gIr0RLRe, gIr0RLIm, gIr0RRRe, gIr0RRIm,
      NUM_PARTITIONS
    );
    ifftHermitianOverlapSave(gAccLRe, gAccLIm, gScratchRe, gScratchIm, outL);
    ifftHermitianOverlapSave(gAccRRe, gAccRIm, gScratchRe, gScratchIm, outR);
  } else if (presetMix >= 0.9999) {
    accumulatePresetFdlSimd(
      gIr1LLRe, gIr1LLIm, gIr1LRRe, gIr1LRIm,
      gIr1RLRe, gIr1RLIm, gIr1RRRe, gIr1RRIm,
      NUM_PARTITIONS
    );
    ifftHermitianOverlapSave(gAccLRe, gAccLIm, gScratchRe, gScratchIm, outL);
    ifftHermitianOverlapSave(gAccRRe, gAccRIm, gScratchRe, gScratchIm, outR);
  } else {
    // Dual-bank crossfade between Preset 0 and Preset 1
    accumulatePresetFdlSimd(
      gIr0LLRe, gIr0LLIm, gIr0LRRe, gIr0LRIm,
      gIr0RLRe, gIr0RLIm, gIr0RRRe, gIr0RRIm,
      NUM_PARTITIONS
    );
    ifftHermitianOverlapSave(gAccLRe, gAccLIm, gScratchRe, gScratchIm, outL);
    ifftHermitianOverlapSave(gAccRRe, gAccRIm, gScratchRe, gScratchIm, outR);

    accumulatePresetFdlSimd(
      gIr1LLRe, gIr1LLIm, gIr1LRRe, gIr1LRIm,
      gIr1RLRe, gIr1RLIm, gIr1RRRe, gIr1RRIm,
      NUM_PARTITIONS
    );
    ifftHermitianOverlapSave(gAccLRe, gAccLIm, gScratchRe, gScratchIm, gAltOutL);
    ifftHermitianOverlapSave(gAccRRe, gAccRIm, gScratchRe, gScratchIm, gAltOutR);

    const vW0 = f32x4.splat(1.0 - presetMix);
    const vW1 = f32x4.splat(presetMix);
    const oL = changetype<usize>(outL);
    const oR = changetype<usize>(outR);
    const aL = changetype<usize>(gAltOutL);
    const aR = changetype<usize>(gAltOutR);

    for (let i: i32 = 0; i < BLOCK_SIZE; i += 4) {
      const off: usize = <usize>(i << 2);
      v128.store(oL + off, f32x4.add(f32x4.mul(v128.load(oL + off), vW0), f32x4.mul(v128.load(aL + off), vW1)));
      v128.store(oR + off, f32x4.add(f32x4.mul(v128.load(oR + off), vW0), f32x4.mul(v128.load(aR + off), vW1)));
    }
  }
}

// Self-verification: verify that our partitioned overlap-save engine matches direct O(N*M)
// causal time-domain linear convolution to within < 1e-3 across 4 partitions (1024-sample IR).
const VERIFY_PARTS: i32 = 4;
const VERIFY_LEN: i32 = VERIFY_PARTS * BLOCK_SIZE;
const gVerX = new StaticArray<f32>(VERIFY_LEN);
const gVerH = new StaticArray<f32>(VERIFY_LEN);
const gVerPad = new StaticArray<f32>(FFT_SIZE);
const gVerBlockIn = new StaticArray<f32>(BLOCK_SIZE);
const gVerBlockZero = new StaticArray<f32>(BLOCK_SIZE);
const gVerBlockOutL = new StaticArray<f32>(BLOCK_SIZE);
const gVerBlockOutR = new StaticArray<f32>(BLOCK_SIZE);

export function verifyOverlapSaveExactness(): bool {
  resetConvolverState();
  memory.fill(changetype<usize>(gIr0LLRe), 0, <usize>(BANK_FLOATS << 2));
  memory.fill(changetype<usize>(gIr0LLIm), 0, <usize>(BANK_FLOATS << 2));
  memory.fill(changetype<usize>(gIr0LRRe), 0, <usize>(BANK_FLOATS << 2));
  memory.fill(changetype<usize>(gIr0LRIm), 0, <usize>(BANK_FLOATS << 2));
  memory.fill(changetype<usize>(gIr0RLRe), 0, <usize>(BANK_FLOATS << 2));
  memory.fill(changetype<usize>(gIr0RLIm), 0, <usize>(BANK_FLOATS << 2));
  memory.fill(changetype<usize>(gIr0RRRe), 0, <usize>(BANK_FLOATS << 2));
  memory.fill(changetype<usize>(gIr0RRIm), 0, <usize>(BANK_FLOATS << 2));
  memory.fill(changetype<usize>(gVerBlockZero), 0, <usize>(BLOCK_SIZE << 2));

  // Synthesize deterministic test signal and 4-partition IR
  let rng: u32 = 0xCAFEBABE;
  for (let i: i32 = 0; i < VERIFY_LEN; i++) {
    rng ^= rng << 13;
    rng ^= rng >>> 17;
    rng ^= rng << 5;
    const r1 = (<f32>(rng & 0xFFFF) / 32768.0) - 1.0;
    rng ^= rng << 13;
    rng ^= rng >>> 17;
    rng ^= rng << 5;
    const r2 = (<f32>(rng & 0xFFFF) / 32768.0) - 1.0;
    unchecked((gVerX[i] = r1 * 0.5));
    unchecked((gVerH[i] = r2 * (1.0 - <f32>i / <f32>VERIFY_LEN) * 0.15));
  }

  // Partition gVerH into gIr0LL
  for (let p: i32 = 0; p < VERIFY_PARTS; p++) {
    memory.copy(
      changetype<usize>(gVerPad),
      changetype<usize>(gVerH) + <usize>((p * BLOCK_SIZE) << 2),
      <usize>(BLOCK_SIZE << 2)
    );
    memory.fill(changetype<usize>(gVerPad) + <usize>(BLOCK_SIZE << 2), 0, <usize>(BLOCK_SIZE << 2));
    fftRealForwardToBins(gVerPad, gScratchRe, gScratchIm, gIr0LLRe, gIr0LLIm, p * SPEC_STRIDE);
  }

  // Run 4 blocks through partitioned overlap-save and compare sample-by-sample against direct conv
  let maxErr: f32 = 0.0;
  for (let blk: i32 = 0; blk < VERIFY_PARTS; blk++) {
    const base = blk * BLOCK_SIZE;
    memory.copy(
      changetype<usize>(gVerBlockIn),
      changetype<usize>(gVerX) + <usize>(base << 2),
      <usize>(BLOCK_SIZE << 2)
    );

    const halfBytes: usize = <usize>(BLOCK_SIZE << 2);
    const winLBase = changetype<usize>(gWinL);
    memory.copy(winLBase, winLBase + halfBytes, halfBytes);
    memory.copy(winLBase + halfBytes, changetype<usize>(gVerBlockIn), halfBytes);

    gFdlHead++;
    if (gFdlHead >= NUM_PARTITIONS) gFdlHead = 0;
    fftRealForwardToBins(gWinL, gScratchRe, gScratchIm, gFdlLRe, gFdlLIm, gFdlHead * SPEC_STRIDE);

    accumulatePresetFdlSimd(
      gIr0LLRe, gIr0LLIm, gIr0LRRe, gIr0LRIm,
      gIr0RLRe, gIr0RLIm, gIr0RRRe, gIr0RRIm,
      VERIFY_PARTS
    );
    ifftHermitianOverlapSave(gAccLRe, gAccLIm, gScratchRe, gScratchIm, gVerBlockOutL);

    for (let s: i32 = 0; s < BLOCK_SIZE; s++) {
      const n = base + s;
      let refVal: f32 = 0.0;
      for (let k: i32 = 0; k <= n; k++) {
        refVal += unchecked(gVerH[k]) * unchecked(gVerX[n - k]);
      }
      const err = Mathf.abs(unchecked(gVerBlockOutL[s]) - refVal);
      if (err > maxErr) maxErr = err;
    }
  }

  return maxErr < 1e-3;
}
