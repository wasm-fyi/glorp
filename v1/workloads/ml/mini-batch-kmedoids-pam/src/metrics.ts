import { rngNext, rngNextUnit, rngSeed } from "./hash";

export const MAX_N: i32 = 200;
export const NUM_L1_FEATS: i32 = 6;
export const NUM_ANG_FEATS: i32 = 2;

const TWO_PI: f64 = 6.283185307179586;

// Static BSS buffers (8 bytes per f64, 4 bytes per u32)
const PTR_L1: usize = memory.data(200 * 6 * 8);
const PTR_ANG: usize = memory.data(200 * 2 * 8);
const PTR_TAGS: usize = memory.data(200 * 4);
export const PTR_DIST: usize = memory.data(200 * 200 * 8);

@inline
export function getDist(i: i32, j: i32, n: i32): f64 {
  return load<f64>(PTR_DIST + (<usize>(i * n + j) << 3));
}

@inline
export function setDist(i: i32, j: i32, n: i32, val: f64): void {
  store<f64>(PTR_DIST + (<usize>(i * n + j) << 3), val);
}

@inline
function popcount32(x: u32): i32 {
  let v = x - ((x >> 1) & 0x55555555);
  v = (v & 0x33333333) + ((v >> 2) & 0x33333333);
  return <i32>((((v + (v >> 4)) & 0x0f0f0f0f) * 0x01010101) >> 24);
}

@inline
function angularDist(a: f64, b: f64): f64 {
  let diff = Math.abs(a - b);
  if (diff > Math.PI) diff = TWO_PI - diff;
  return diff / Math.PI;
}

/**
 * Generates N heterogeneous records around `numClusters` non-Euclidean prototypes
 * and populates the symmetric N x N Gower + Angular + Jaccard dissimilarity matrix.
 */
export function buildNonEuclideanDissimilarityMatrix(n: i32, numClusters: i32, seed: u64): void {
  rngSeed(seed);

  for (let i: i32 = 0; i < n; i++) {
    const c = i % numClusters;
    const baseAngle = (<f64>c) * (TWO_PI / <f64>numClusters);

    for (let f: i32 = 0; f < NUM_L1_FEATS; f++) {
      const proto = Math.sin(baseAngle + <f64>f * 0.75) * 1.5;
      const noise = (rngNextUnit() - 0.5) * 0.65;
      store<f64>(PTR_L1 + (<usize>(i * NUM_L1_FEATS + f) << 3), proto + noise);
    }

    for (let a: i32 = 0; a < NUM_ANG_FEATS; a++) {
      let ang = baseAngle * (<f64>(a + 1)) + (rngNextUnit() - 0.5) * 0.55;
      ang = ang - Math.floor(ang / TWO_PI) * TWO_PI;
      store<f64>(PTR_ANG + (<usize>(i * NUM_ANG_FEATS + a) << 3), ang);
    }

    const baseShift = (<u32>(c * 3)) & 31;
    let mask: u32 = (<u32>0x1F << baseShift) | (<u32>0x1F >> (32 - baseShift));
    if ((rngNext() % 5) == 0) {
      mask ^= (<u32>1 << (<u32>(rngNext() & 31)));
    }
    store<u32>(PTR_TAGS + (<usize>i << 2), mask);
  }

  for (let i: i32 = 0; i < n; i++) {
    setDist(i, i, n, 0.0);
    const ti = load<u32>(PTR_TAGS + (<usize>i << 2));
    for (let j: i32 = i + 1; j < n; j++) {
      let l1: f64 = 0.0;
      for (let f: i32 = 0; f < NUM_L1_FEATS; f++) {
        const vi = load<f64>(PTR_L1 + (<usize>(i * NUM_L1_FEATS + f) << 3));
        const vj = load<f64>(PTR_L1 + (<usize>(j * NUM_L1_FEATS + f) << 3));
        l1 += Math.abs(vi - vj);
      }
      l1 /= (<f64>NUM_L1_FEATS) * 3.0;

      let angSum: f64 = 0.0;
      for (let a: i32 = 0; a < NUM_ANG_FEATS; a++) {
        const ai = load<f64>(PTR_ANG + (<usize>(i * NUM_ANG_FEATS + a) << 3));
        const aj = load<f64>(PTR_ANG + (<usize>(j * NUM_ANG_FEATS + a) << 3));
        angSum += angularDist(ai, aj);
      }
      angSum /= <f64>NUM_ANG_FEATS;

      const tj = load<u32>(PTR_TAGS + (<usize>j << 2));
      const unionBits = popcount32(ti | tj);
      const interBits = popcount32(ti & tj);
      const jaccard = unionBits > 0 ? 1.0 - (<f64>interBits / <f64>unionBits) : 0.0;

      const d = 0.45 * l1 + 0.30 * angSum + 0.25 * jaccard;
      setDist(i, j, n, d);
      setDist(j, i, n, d);
    }
  }
}
