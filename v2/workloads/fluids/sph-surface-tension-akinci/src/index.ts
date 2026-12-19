import "./abort";
import {
  sim,
  posX,
  posY,
  posZ,
  normX,
  normY,
  normZ,
  density,
  setupDropletCollision,
  setupCrownSplash,
  stepSurfaceTensionSPH,
} from "./sph";

@inline
function fnv1a64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

function hashState(h: u64): u64 {
  const n = sim.numParticles;
  for (let i: i32 = 0; i < n; i++) {
    h = fnv1a64(h, <u64>reinterpret<u32>(unchecked(posX[i])));
    h = fnv1a64(h, <u64>reinterpret<u32>(unchecked(posY[i])));
    h = fnv1a64(h, <u64>reinterpret<u32>(unchecked(posZ[i])));
    h = fnv1a64(h, <u64>reinterpret<u32>(unchecked(normX[i])));
    h = fnv1a64(h, <u64>reinterpret<u32>(unchecked(normY[i])));
    h = fnv1a64(h, <u64>reinterpret<u32>(unchecked(normZ[i])));
    h = fnv1a64(h, <u64>reinterpret<u32>(unchecked(density[i])));
  }
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // Phase 1: Off-center micro-droplet coalescence & capillary oscillation
  setupDropletCollision();
  for (let step: i32 = 0; step < 30; step++) {
    const diag = stepSurfaceTensionSPH();
    if (step % 6 == 0 || step == 29) {
      h = fnv1a64(h, reinterpret<u64>(diag));
    }
  }
  h = hashState(h);

  // Phase 2: Crown splash impact onto shallow liquid film
  setupCrownSplash();
  for (let step: i32 = 0; step < 30; step++) {
    const diag = stepSurfaceTensionSPH();
    if (step % 6 == 0 || step == 29) {
      h = fnv1a64(h, reinterpret<u64>(diag));
    }
  }
  h = hashState(h);

  return h;
}
