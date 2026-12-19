import "./abort";
import { NUM_VERTS, POS_CURR_PTR, chebRestarts } from "./arena";
import { computeClothEnergy, stepChebyshevCloth } from "./chebyshev_gs";
import { buildClothGraph } from "./cloth_mesh";

function mix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function quantize(v: f64, scale: f64): i64 {
  const s = v * scale;
  return <i64>(s >= 0.0 ? s + 0.5 : s - 0.5);
}

function runClothMode(mode: i32, frames: i32, acc: u64): u64 {
  const edges = buildClothGraph(mode);
  let h = mix64(acc, <u64>edges);
  const dt: f32 = 1.0 / 60.0;

  for (let f: i32 = 0; f < frames; f++) {
    const stretch = stepChebyshevCloth(dt, <f32>f * dt, mode, 16);
    if ((f & 3) == 3 || f == frames - 1) {
      const e = computeClothEnergy(1.0 / (dt * dt));
      h = mix64(h, <u64>quantize(<f64>stretch, 1e5));
      h = mix64(h, <u64>quantize(<f64>e, 1e3));
      h = mix64(h, <u64>chebRestarts());
    }
  }

  for (let i: i32 = 0; i < NUM_VERTS; i += 2) {
    const off = POS_CURR_PTR + <usize>(i << 4);
    h = mix64(h, <u64>quantize(<f64>load<f32>(off), 1e4));
    h = mix64(h, <u64>quantize(<f64>load<f32>(off + 4), 1e4));
    h = mix64(h, <u64>quantize(<f64>load<f32>(off + 8), 1e4));
  }
  return h;
}

export function benchmark(): u64 {
  let acc: u64 = 0xCBF29CE484222325;
  acc = runClothMode(0, 16, acc);
  acc = runClothMode(1, 16, acc);
  return acc;
}
