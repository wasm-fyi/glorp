import "./abort";
import { IMG_W, IMG_H, PLANE_PIXELS, synthesizeNoisyImage } from "./synth_image";
import {
  buildConductionLut,
  diffusePlaneStepSimd,
  quantizeAndDigestPlaneSimd,
} from "./perona_malik";

const rA = new StaticArray<f32>(PLANE_PIXELS);
const gA = new StaticArray<f32>(PLANE_PIXELS);
const bA = new StaticArray<f32>(PLANE_PIXELS);

const rB = new StaticArray<f32>(PLANE_PIXELS);
const gB = new StaticArray<f32>(PLANE_PIXELS);
const bB = new StaticArray<f32>(PLANE_PIXELS);

const quantBuf = new StaticArray<u8>(PLANE_PIXELS);

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

function measureFlatSmoothness(plane: StaticArray<f32>): i32 {
  // Measure mean absolute difference in flat background corner [32..56] x [2..16]
  let acc: f32 = 0.0;
  for (let y: i32 = 28; y < 48; y++) {
    for (let x: i32 = 4; x < 24; x++) {
      const c = unchecked(plane[y * IMG_W + x]);
      const r = unchecked(plane[y * IMG_W + x + 1]);
      const d = c - r;
      acc += d < 0.0 ? -d : d;
    }
  }
  return <i32>(acc * 100.0);
}

function runDiffusionPass(seed: u32, mode: i32, kappa: f32, dt: f32, iters: i32): u64 {
  synthesizeNoisyImage(rA, gA, bA, seed);
  buildConductionLut(kappa, mode);

  const initialRoughness = measureFlatSmoothness(rA);

  for (let it: i32 = 0; it < iters; it++) {
    if ((it & 1) == 0) {
      diffusePlaneStepSimd(rA, rB, kappa, dt, mode);
      diffusePlaneStepSimd(gA, gB, kappa, dt, mode);
      diffusePlaneStepSimd(bA, bB, kappa, dt, mode);
    } else {
      diffusePlaneStepSimd(rB, rA, kappa, dt, mode);
      diffusePlaneStepSimd(gB, gA, kappa, dt, mode);
      diffusePlaneStepSimd(bB, bA, kappa, dt, mode);
    }
  }

  const finalR = (iters & 1) == 0 ? rA : rB;
  const finalG = (iters & 1) == 0 ? gA : gB;
  const finalB = (iters & 1) == 0 ? bA : bB;

  const finalRoughness = measureFlatSmoothness(finalR);
  if (finalRoughness >= initialRoughness) {
    return 0xDEAD0001;
  }

  let h: u64 = 0xCBF29CE484222325;
  h = mix64(h, <u64>finalRoughness);
  h = mix64(h, quantizeAndDigestPlaneSimd(finalR, quantBuf));
  h = mix64(h, quantizeAndDigestPlaneSimd(finalG, quantBuf));
  h = mix64(h, quantizeAndDigestPlaneSimd(finalB, quantBuf));
  return h;
}

export function benchmark(): u64 {
  let total: u64 = 0x9E3779B97F4A7C15;
  // Run both Lorentzian PM2 (mode=0) and Exponential PM1 (mode=1) across two seeds
  total = mix64(total, runDiffusionPass(0xDEADBEEF, 0, 22.0, 0.14, 14));
  total = mix64(total, runDiffusionPass(0xCAFEBABE, 1, 20.0, 0.14, 12));
  return total;
}
