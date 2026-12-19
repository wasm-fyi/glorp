import "./abort";
import { bilateralNarrowBandFilter } from "./bilateral";
import {
  BG_DEPTH,
  H,
  NPIX,
  W,
  clearFluidBuffers,
  curvTagPtr,
  depthBufPtr,
  depthSmoothPtr,
  loadF32,
  rgbaBufPtr,
  storeF32,
  thickBufPtr,
} from "./buffers";
import { shadeFluidSurface } from "./shade";
import { generateFluidParticles, splatFluidParticles } from "./splat";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

function verifyKat(): u64 {
  // 1. Flat constant depth plane must remain invariant under bilateral narrow-band smoothing
  clearFluidBuffers();
  for (let i: i32 = 0; i < NPIX; i++) {
    storeF32(depthBufPtr, i, 5.0);
    storeF32(thickBufPtr, i, 1.0);
  }
  bilateralNarrowBandFilter(depthBufPtr, thickBufPtr, 2, 2.0, 0.25, 0.6);
  for (let y: i32 = 4; y < H - 4; y += 8) {
    for (let x: i32 = 4; x < W - 4; x += 8) {
      const d = loadF32(depthSmoothPtr, y * W + x);
      if (Mathf.abs(d - 5.0) > 1e-4) return 0xDEAD0001;
    }
  }

  // 2. Step-edge depth jump > narrowBand (3.0 vs 6.0 with narrowBand=0.5) must NOT blur across edge
  for (let y: i32 = 0; y < H; y++) {
    for (let x: i32 = 0; x < W; x++) {
      storeF32(depthBufPtr, y * W + x, x < W / 2 ? 3.0 : 6.0);
    }
  }
  bilateralNarrowBandFilter(depthBufPtr, thickBufPtr, 2, 2.5, 0.2, 0.5);
  const dLeft = loadF32(depthSmoothPtr, 48 * W + (W / 2 - 1));
  const dRight = loadF32(depthSmoothPtr, 48 * W + (W / 2));
  if (Mathf.abs(dLeft - <f32>3.0) > <f32>1e-3 || Mathf.abs(dRight - <f32>6.0) > <f32>1e-3) {
    return 0xDEAD0002;
  }

  return 0;
}

export function benchmark(): u64 {
  const err = verifyKat();
  if (err != 0) return err;

  let h: u64 = 14695981039346656037;
  const phases: StaticArray<f32> = [<f32>0.25, <f32>1.35];

  for (let pass: i32 = 0; pass < phases.length; pass++) {
    generateFluidParticles(phases[pass]);
    splatFluidParticles(depthBufPtr, thickBufPtr);

    // Narrow-band bilateral filter pass 1 (coarse) + pass 2 (fine)
    bilateralNarrowBandFilter(depthBufPtr, thickBufPtr, 3, 2.6, 0.28, 0.65);
    const cov = shadeFluidSurface();
    if (cov < 400) return 0xDEAD0010;

    h = mix64(h, <u64>cov);
    for (let i: i32 = 0; i < NPIX; i++) {
      const rgba = load<u32>(rgbaBufPtr + (<usize>i << 2));
      // Sign-extend i8 curvature tag -> i64 to exercise Wasm sign-extension
      const ctag = <i64>load<i8>(curvTagPtr + <usize>i);
      h = mix64(h, <u64>rgba ^ <u64>ctag);
    }
  }

  return h;
}
