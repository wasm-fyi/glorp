import { MAP_CELLS, generateTerrain, getHeight } from "./terrain";
import { initBrushKernel, runErosion } from "./erosion";

const DROPLET_COUNT: i32 = 6000;

export function benchmark(): u64 {
  initBrushKernel();
  generateTerrain();
  const erodedSteps: u32 = runErosion(DROPLET_COUNT);

  let hash: u64 = 14695981039346656037;
  hash ^= <u64>erodedSteps;
  hash *= 1099511628211;

  for (let i: i32 = 0; i < MAP_CELLS; i++) {
    const bits: u32 = reinterpret<u32>(getHeight(i));
    hash ^= <u64>bits;
    hash *= 1099511628211;
  }
  return hash;
}
