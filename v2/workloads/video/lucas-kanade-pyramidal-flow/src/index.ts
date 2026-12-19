import "./abort";
import {
  W0,
  H0,
  PYR_FLOATS,
  LEVEL0_FLOATS,
  buildPyramid,
  buildPyramidGradients,
} from "./pyramid";
import {
  MAX_KEYPOINTS,
  detectShiTomasiCorners,
  trackPyramidalLK,
} from "./tracker";

// Static pre-allocated buffers for 100% idempotency and zero heap growth
const prevPyr = memory.data(PYR_FLOATS * 4);
const nextPyr = memory.data(PYR_FLOATS * 4);
const ixPyr = memory.data(PYR_FLOATS * 4);
const iyPyr = memory.data(PYR_FLOATS * 4);
const blurScratch = memory.data(LEVEL0_FLOATS * 4);

const kpX = memory.data(MAX_KEYPOINTS * 4);
const kpY = memory.data(MAX_KEYPOINTS * 4);
const kpScore = memory.data(MAX_KEYPOINTS * 4);
const outX = memory.data(MAX_KEYPOINTS * 4);
const outY = memory.data(MAX_KEYPOINTS * 4);
const outErr = memory.data(MAX_KEYPOINTS * 4);
const outStatus = memory.data(MAX_KEYPOINTS);

/**
 * Synthesizes a textured 128x96 scene with checkerboard blocks, circular blobs,
 * and diagonal gratings displaced by a global affine + sinusoidal local warp.
 */
function synthesizeFrame(
  dstPtr: usize,
  shiftX: f32,
  shiftY: f32,
  rotAngle: f32,
  scaleFactor: f32
): void {
  const cosA = Mathf.cos(rotAngle) / scaleFactor;
  const sinA = Mathf.sin(rotAngle) / scaleFactor;
  const cx: f32 = 64.0;
  const cy: f32 = 48.0;

  for (let y: i32 = 0; y < H0; y++) {
    for (let x: i32 = 0; x < W0; x++) {
      const dx = <f32>x - cx - shiftX;
      const dy = <f32>y - cy - shiftY;
      // Inverse warp to reference coordinates
      const u: f32 = cosA * dx + sinA * dy + cx + <f32>1.2 * Mathf.sin(<f32>y * <f32>0.08);
      const v: f32 = -sinA * dx + cosA * dy + cy + <f32>1.2 * Mathf.cos(<f32>x * <f32>0.07);

      // Multi-frequency corners + sharp grid edges + textured speckles
      const gridU: f32 = Mathf.sin(u * <f32>0.35);
      const gridV: f32 = Mathf.sin(v * <f32>0.35);
      const checker: f32 = gridU * gridV;
      const diag: f32 = Mathf.cos(u * <f32>0.27 + v * <f32>0.23);
      const ring: f32 = Mathf.sin(Mathf.sqrt((u - <f32>42.0) * (u - <f32>42.0) + (v - <f32>34.0) * (v - <f32>34.0)) * <f32>0.45);
      const ring2: f32 = Mathf.cos(Mathf.sqrt((u - <f32>88.0) * (u - <f32>88.0) + (v - <f32>62.0) * (v - <f32>62.0)) * <f32>0.42);

      let lum: f32 = <f32>128.0 + <f32>55.0 * checker + <f32>32.0 * diag + <f32>24.0 * ring + <f32>20.0 * ring2;
      // Sharp rectangular corner features
      const iu = <i32>Mathf.floor(u);
      const iv = <i32>Mathf.floor(v);
      if (((iu >> 4) ^ (iv >> 4)) & 1) {
        lum += 26.0;
      } else {
        lum -= 26.0;
      }
      if (lum < 0.0) lum = 0.0;
      if (lum > 255.0) lum = 255.0;
      store<f32>(dstPtr + (<usize>(y * W0 + x) << 2), lum);
    }
  }
}

@inline
function fnv1a64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

export function benchmark(): u64 {
  // Frame 0 baseline
  synthesizeFrame(prevPyr, 0.0, 0.0, 0.0, 1.0);
  buildPyramid(prevPyr, blurScratch);
  buildPyramidGradients(prevPyr, ixPyr, iyPyr);

  // Detect Shi-Tomasi corners on frame 0
  let kpCount = detectShiTomasiCorners(ixPyr, iyPyr, kpX, kpY, kpScore);
  if (kpCount <= 0) return 0;

  let hash: u64 = 14695981039346656037;
  hash = fnv1a64(hash, <u64>kpCount);

  // Track across 3 consecutive motion steps (large inter-frame displacement up to ~7 px)
  const shiftsX: StaticArray<f32> = [3.75, 6.9, 10.4];
  const shiftsY: StaticArray<f32> = [-2.6, -5.1, -7.8];
  const angles: StaticArray<f32> = [0.035, 0.068, 0.102];
  const scales: StaticArray<f32> = [1.015, 1.028, 1.042];

  for (let step: i32 = 0; step < 3; step++) {
    synthesizeFrame(nextPyr, shiftsX[step], shiftsY[step], angles[step], scales[step]);
    buildPyramid(nextPyr, blurScratch);

    const tracked = trackPyramidalLK(
      prevPyr,
      nextPyr,
      ixPyr,
      iyPyr,
      kpX,
      kpY,
      outX,
      outY,
      outErr,
      outStatus,
      kpCount
    );
    hash = fnv1a64(hash, <u64>tracked);

    // Accumulate quantized keypoint trajectories into deterministic FNV-1a checksum
    for (let k: i32 = 0; k < kpCount; k++) {
      const bo = <usize>k << 2;
      const st = load<u8>(outStatus + <usize>k);
      const qx = <i32>Mathf.round(load<f32>(outX + bo) * 16.0);
      const qy = <i32>Mathf.round(load<f32>(outY + bo) * 16.0);
      const qe = <i32>Mathf.round(load<f32>(outErr + bo) * 4.0);
      hash = fnv1a64(hash, <u64>(<u32>st));
      hash = fnv1a64(hash, <u64>(<u32>qx));
      hash = fnv1a64(hash, <u64>(<u32>qy));
      hash = fnv1a64(hash, <u64>(<u32>qe));
    }

    // Advance frame: bulk-memory copy nextPyr -> prevPyr and outX/Y -> kpX/Y, then update gradients
    memory.copy(prevPyr, nextPyr, <usize>(PYR_FLOATS * 4));
    memory.copy(kpX, outX, <usize>(kpCount * 4));
    memory.copy(kpY, outY, <usize>(kpCount * 4));
    buildPyramidGradients(prevPyr, ixPyr, iyPyr);
  }

  return hash;
}
