import { initQuarterWaveLut, verifyEqualPowerIdentity } from "./lut";
import { detectTransientSlices, getSliceEnd, getSlicePeak, getSliceStart } from "./slicer";
import { crossfadeStems, renderSlicedLoop } from "./crossfade";

const STEM_LEN: i32 = 8192;
const STEM_A_PTR = memory.data(STEM_LEN * 4);
const STEM_B_PTR = memory.data(STEM_LEN * 4);
const OUT_PTR = memory.data(STEM_LEN * 4);

@inline
function fnv1a64u32(h: u64, v: u32): u64 {
  for (let s: u32 = 0; s < 32; s += 8) {
    h ^= <u64>((v >> s) & 0xff);
    h *= 1099511628211;
  }
  return h;
}

@inline
function quantizeSample(x: f32): u32 {
  let c: f32 = x;
  if (c < -2.0) c = -2.0;
  if (c > 2.0) c = 2.0;
  return <u32>(<i32>(c * 4194304.0));
}

function synthesizeStems(): void {
  const fs: f32 = 44100.0;
  const twoPi: f32 = 6.28318530718;

  for (let i: i32 = 0; i < STEM_LEN; i++) {
    const t: f32 = <f32>i / fs;

    // Stem A: Rhythmic percussive breakbeat (kick/snare/hat transients every 512 samples)
    const beatPos: i32 = i & 511;
    const beatIdx: i32 = i >> 9;
    const bt: f32 = <f32>beatPos / fs;
    let sigA: f32 = 0.0;
    if ((beatIdx & 3) == 0) {
      // Kick drum pitch drop
      const fKick: f32 = 55.0 + 130.0 * Mathf.exp(-bt * 42.0);
      sigA = 0.85 * Mathf.sin(twoPi * fKick * bt) * Mathf.exp(-bt * 18.0);
    } else if ((beatIdx & 3) == 2) {
      // Snare body + metallic partials
      sigA = (0.55 * Mathf.sin(twoPi * 195.0 * bt) + 0.35 * Mathf.sin(twoPi * 410.0 * bt)) * Mathf.exp(-bt * 26.0);
    } else {
      // Closed hat / rim pulse
      sigA = (0.35 * Mathf.sin(twoPi * 3200.0 * bt) + 0.25 * Mathf.cos(twoPi * 5400.0 * bt)) * Mathf.exp(-bt * 65.0);
    }
    store<f32>(STEM_A_PTR + (<usize>i << 2), sigA);

    // Stem B: Continuous acid bassline / synth pad
    const noteStep: i32 = (i >> 10) & 7;
    const bassFreq: f32 = 55.0 * (1.0 + 0.125 * <f32>(noteStep & 3));
    const sigB: f32 = 0.45 * Mathf.sin(twoPi * bassFreq * t) + 0.22 * Mathf.sin(twoPi * bassFreq * 2.0 * t);
    store<f32>(STEM_B_PTR + (<usize>i << 2), sigB);
  }
}

export function benchmark(): u64 {
  initQuarterWaveLut();
  if (!verifyEqualPowerIdentity()) {
    return 0xDEAD0001;
  }

  synthesizeStems();

  // 1. Detect transient slices on rhythmic stem A
  const numSlices: i32 = detectTransientSlices(STEM_A_PTR, STEM_LEN, 0.045, 256);
  if (numSlices < 4) {
    return 0xDEAD0002;
  }

  let checksum: u64 = 14695981039346656037;
  checksum = fnv1a64u32(checksum, <u32>numSlices);

  for (let s: i32 = 0; s < numSlices; s++) {
    checksum = fnv1a64u32(checksum, <u32>getSliceStart(s));
    checksum = fnv1a64u32(checksum, <u32>getSliceEnd(s));
    checksum = fnv1a64u32(checksum, quantizeSample(getSlicePeak(s)));
  }

  // 2. Render 4 equal-power slice-rearranged loops
  for (let mode: i32 = 0; mode < 4; mode++) {
    renderSlicedLoop(STEM_A_PTR, STEM_LEN, numSlices, OUT_PTR, STEM_LEN, 96, mode);
    for (let i: i32 = 0; i < STEM_LEN; i++) {
      checksum = fnv1a64u32(checksum, quantizeSample(load<f32>(OUT_PTR + (<usize>i << 2))));
    }
  }

  // 3. Render equal-power stem-to-stem crossfades
  for (let c: i32 = 1; c <= 3; c++) {
    crossfadeStems(STEM_A_PTR, STEM_B_PTR, OUT_PTR, STEM_LEN, <f32>c * 1.5);
    for (let i: i32 = 0; i < STEM_LEN; i++) {
      checksum = fnv1a64u32(checksum, quantizeSample(load<f32>(OUT_PTR + (<usize>i << 2))));
    }
  }

  return checksum;
}
