import "./abort";
import {
  DIM,
  N_VECS,
  TOP_K,
  getDbVecsPtr,
  getQueryPtr,
  getHeapIdsPtr,
  getHeapDistsPtr,
  buildIvfPqIndex,
  searchIvfPq
} from "./ivfpq";
import { l2SqSimd } from "./kmeans";

@inline
function splitmix64(state: u64): u64 {
  let z = state + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

@inline
function fnv1a64(h: u64, v: u64): u64 {
  let x = h ^ v;
  x *= 1099511628211;
  return x;
}

function generateCorpus(): void {
  const dbPtr = getDbVecsPtr();
  const vecBytes = (<usize>DIM) << 2;
  let rng: u64 = 0x5EEDBEEFCAFEBABE;

  // Generate 16 latent cluster centers + 512 clustered 64-D embeddings
  for (let i: i32 = 0; i < N_VECS; i++) {
    const cluster = i & 15;
    const dst = dbPtr + (<usize>i) * vecBytes;
    for (let d: i32 = 0; d < DIM; d++) {
      rng = splitmix64(rng);
      // Deterministic cluster signature + bounded noise
      const baseAngle = <f32>(((cluster * 19 + d * 7) & 31) - 16) * <f32>0.125;
      const noise = (<f32>(<i32>(rng & 0x3FF) - 512)) * <f32>0.0015;
      store<f32>(dst + ((<usize>d) << 2), baseAngle + noise);
    }
  }
}

export function benchmark(): u64 {
  generateCorpus();
  buildIvfPqIndex();

  const dbPtr = getDbVecsPtr();
  const qPtr = getQueryPtr();
  const heapIds = getHeapIdsPtr();
  const heapDists = getHeapDistsPtr();
  const vecBytes = (<usize>DIM) << 2;

  let rng: u64 = 0xA1B2C3D4E5F60718;
  let h: u64 = 14695981039346656037;

  // Run 24 ANN queries and cross-check top-1 against exact L2 search on every 4th query
  for (let q: i32 = 0; q < 24; q++) {
    const anchorIdx = (q * 23) % N_VECS;
    const anchorPtr = dbPtr + (<usize>anchorIdx) * vecBytes;
    for (let d: i32 = 0; d < DIM; d++) {
      rng = splitmix64(rng);
      const jitter = (<f32>(<i32>(rng & 0x1FF) - 256)) * <f32>0.002;
      store<f32>(qPtr + ((<usize>d) << 2), load<f32>(anchorPtr + ((<usize>d) << 2)) + jitter);
    }

    const kFound = searchIvfPq();
    h = fnv1a64(h, <u64>kFound);
    for (let r: i32 = 0; r < kFound; r++) {
      const id = load<i32>(heapIds + ((<usize>r) << 2));
      const dist = load<f32>(heapDists + ((<usize>r) << 2));
      // Quantize distance to integer milli-units for deterministic hashing
      const qDist = <u64>(<i64>(dist * <f32>1000.0));
      h = fnv1a64(h, <u64>id);
      h = fnv1a64(h, qDist);
    }

    if ((q & 3) == 0) {
      // Exact brute-force nearest neighbor check via SIMD128
      let exactBestId: i32 = 0;
      let exactBestD: f32 = l2SqSimd(qPtr, dbPtr, DIM);
      for (let i: i32 = 1; i < N_VECS; i++) {
        const d = l2SqSimd(qPtr, dbPtr + (<usize>i) * vecBytes, DIM);
        if (d < exactBestD) {
          exactBestD = d;
          exactBestId = i;
        }
      }
      let hit: u64 = 0;
      for (let r: i32 = 0; r < kFound && r < TOP_K; r++) {
        if (load<i32>(heapIds + ((<usize>r) << 2)) == exactBestId) {
          hit = 1;
          break;
        }
      }
      h = fnv1a64(h, hit);
      h = fnv1a64(h, <u64>exactBestId);
    }
  }

  return h;
}
