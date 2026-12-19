import "./abort";
import { BLOCK_SIZE, initFftTables } from "./fft";
import {
  initRoomPresets,
  processStereoBlock,
  resetConvolverState,
  verifyOverlapSaveExactness,
} from "./convolver";
import { generateInputBlock, masterAndHashBlock, resetAudioGen } from "./audio_gen";

const gDryL = new StaticArray<f32>(BLOCK_SIZE);
const gDryR = new StaticArray<f32>(BLOCK_SIZE);
const gWetL = new StaticArray<f32>(BLOCK_SIZE);
const gWetR = new StaticArray<f32>(BLOCK_SIZE);

export function benchmark(): u64 {
  initFftTables();

  // 1. Mathematical self-check: verify partitioned overlap-save equals direct linear convolution
  if (!verifyOverlapSaveExactness()) {
    return 0xDEAD0001;
  }

  // 2. Build both 16,384-sample True-Stereo (2x2) partitioned IR banks (Concert Hall + Cathedral)
  const presetDigest = initRoomPresets();
  resetConvolverState();
  resetAudioGen();

  let hash: u64 = 14695981039346656037;
  hash ^= presetDigest;
  hash *= 1099511628211;

  // 3. Stream 96 live blocks (24,576 stereo samples = ~0.56s @ 44.1 kHz) through the
  // 64-partition FDL convolver, smoothly crossfading from Concert Hall -> Stone Cathedral
  // across blocks 44..52.
  const NUM_BLOCKS: i32 = 96;
  let wetEnergySum: f64 = 0.0;

  for (let blk: i32 = 0; blk < NUM_BLOCKS; blk++) {
    generateInputBlock(blk, gDryL, gDryR);

    let presetMix: f32 = 0.0;
    if (blk >= 52) {
      presetMix = 1.0;
    } else if (blk > 44) {
      presetMix = <f32>(blk - 44) / 8.0;
    }

    processStereoBlock(gDryL, gDryR, gWetL, gWetR, presetMix);

    for (let s: i32 = 0; s < BLOCK_SIZE; s++) {
      const wl = unchecked(gWetL[s]);
      const wr = unchecked(gWetR[s]);
      wetEnergySum += <f64>(wl * wl + wr * wr);
    }

    hash = masterAndHashBlock(gDryL, gDryR, gWetL, gWetR, 0.58, 0.52, hash);
  }

  // Guard against degenerate zero-output bugs
  if (wetEnergySum < 1.0) {
    return 0xDEAD0002;
  }

  const energyQ: u64 = <u64>(<i64>Math.trunc(wetEnergySum * 1000.0));
  hash ^= energyQ;
  hash *= 1099511628211;
  return hash;
}
