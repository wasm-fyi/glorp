import "./abort";
import { arenaAllocF32, arenaAllocI32, arenaReset, Rng } from "./arena";
import { buildPerplexityGraph } from "./perplexity";
import { runBarnesHutTsne } from "./tsne";

@inline
function mix64(h: u64, v: u64): u64 {
  let z = h ^ v;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

@inline
function quantizeF32(v: f32, scale: f32): u64 {
  if (!isFinite(v)) return 0;
  const s = <f64>v * <f64>scale;
  const c = s > 2.0e9 ? 2.0e9 : (s < -2.0e9 ? -2.0e9 : s);
  const r: i64 = c >= 0.0 ? <i64>(c + 0.5) : <i64>(c - 0.5);
  return <u64>r;
}

function runManifoldEmbed(
  h0: u64,
  n: i32,
  d: i32,
  numClusters: i32,
  perplexity: f32,
  numIters: i32,
  seed: u64
): u64 {
  arenaReset();
  const rng = new Rng(seed);

  const xPtr = arenaAllocF32(n * d);
  const labelsPtr = arenaAllocI32(n);
  const centersPtr = arenaAllocF32(numClusters * d);

  for (let c: i32 = 0; c < numClusters; c++) {
    for (let dim: i32 = 0; dim < d; dim++) {
      const val: f32 = dim < 6
        ? (c == dim ? <f32>4.5 : rng.nextGaussian(1.2))
        : rng.nextGaussian(0.8);
      store<f32>(centersPtr + <usize>((c * d + dim) << 2), val);
    }
  }

  for (let i: i32 = 0; i < n; i++) {
    const c = i % numClusters;
    store<i32>(labelsPtr + <usize>(i << 2), c);
    for (let dim: i32 = 0; dim < d; dim++) {
      const center = load<f32>(centersPtr + <usize>((c * d + dim) << 2));
      store<f32>(xPtr + <usize>((i * d + dim) << 2), center + rng.nextGaussian(0.45));
    }
  }

  const graph = buildPerplexityGraph(xPtr, n, d, perplexity, <i32>(perplexity * 3.0));
  const res = runBarnesHutTsne(graph, labelsPtr, numIters, seed ^ 0xA1B2C3D4E5F60718);

  let h = mix64(h0, <u64>graph.numEdges);
  h = mix64(h, quantizeF32(graph.avgPerpErr, 100000.0));
  h = mix64(h, quantizeF32(res.klDiv, 10000.0));
  h = mix64(h, quantizeF32(res.knnPurity, 10000.0));

  for (let i: i32 = 0; i < n; i += 3) {
    h = mix64(h, quantizeF32(load<f32>(res.yX + <usize>(i << 2)), 1000.0));
    h = mix64(h, quantizeF32(load<f32>(res.yY + <usize>(i << 2)), 1000.0));
  }
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 0x5453_4E45_4248_0001;
  h = runManifoldEmbed(h, 192, 24, 5, 16.0, 65, 0x1111_2222_3333_4444);
  h = runManifoldEmbed(h, 160, 16, 4, 12.0, 55, 0x9999_8888_7777_6666);
  return h;
}
