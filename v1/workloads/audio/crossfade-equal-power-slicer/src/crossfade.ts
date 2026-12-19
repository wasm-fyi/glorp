import { equalPowerGainA, equalPowerGainB } from "./lut";
import { getSliceEnd, getSliceStart } from "./slicer";

export function crossfadeStems(
  stemAPtr: usize,
  stemBPtr: usize,
  outPtr: usize,
  len: i32,
  cycles: f32
): void {
  const twoPi: f32 = 6.28318530718;
  for (let i: i32 = 0; i < len; i++) {
    const ph: f32 = (<f32>i / <f32>len) * cycles;
    const t: f32 = 0.5 - 0.5 * Mathf.cos(twoPi * ph);
    const ga: f32 = equalPowerGainA(t);
    const gb: f32 = equalPowerGainB(t);
    const a: f32 = load<f32>(stemAPtr + (<usize>i << 2));
    const b: f32 = load<f32>(stemBPtr + (<usize>i << 2));
    store<f32>(outPtr + (<usize>i << 2), ga * a + gb * b);
  }
}

export function renderSlicedLoop(
  stemPtr: usize,
  stemLen: i32,
  numSlices: i32,
  outPtr: usize,
  outLen: i32,
  xfadeLen: i32,
  mode: i32
): void {
  // Zero output buffer
  for (let i: i32 = 0; i < outLen; i++) {
    store<f32>(outPtr + (<usize>i << 2), 0.0);
  }

  let writePos: i32 = 0;
  let step: i32 = 0;

  while (writePos < outLen) {
    let sliceIdx: i32 = step % numSlices;
    if (mode == 1) {
      // Reverse slice order
      sliceIdx = (numSlices - 1) - (step % numSlices);
    } else if (mode == 2) {
      // Interleaved Euclidean jump permutation
      sliceIdx = ((step * 5 + 3) % numSlices);
    } else if (mode == 3) {
      // Stutter pair repeat
      sliceIdx = ((step >> 1) * 3) % numSlices;
    }

    const sStart: i32 = getSliceStart(sliceIdx);
    const sEnd: i32 = getSliceEnd(sliceIdx);
    let sLen: i32 = sEnd - sStart;
    if (sLen <= 0) break;

    let ov: i32 = xfadeLen;
    if (ov > (sLen >> 1)) ov = sLen >> 1;
    if (ov > writePos) ov = writePos;

    // Equal-power splice crossfade on overlap tail of previous slice vs head of current slice
    const overlapStart: i32 = writePos - ov;
    for (let k: i32 = 0; k < sLen; k++) {
      const dstIdx: i32 = overlapStart + k;
      if (dstIdx >= outLen) break;

      const srcIdx: i32 = sStart + k;
      const sample: f32 = srcIdx < stemLen ? load<f32>(stemPtr + (<usize>srcIdx << 2)) : 0.0;

      if (k < ov && ov > 0) {
        const t: f32 = <f32>k / <f32>ov;
        const ga: f32 = equalPowerGainA(t);
        const gb: f32 = equalPowerGainB(t);
        const prev: f32 = load<f32>(outPtr + (<usize>dstIdx << 2));
        store<f32>(outPtr + (<usize>dstIdx << 2), prev * ga + sample * gb);
      } else {
        store<f32>(outPtr + (<usize>dstIdx << 2), sample);
      }
    }

    writePos = overlapStart + sLen;
    step++;
  }
}
