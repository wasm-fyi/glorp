import "./abort";
import {
  acaMatvec,
  compressAcaPlus,
  lastFrobNorm,
  spotCheckRelError,
} from "./aca";
import {
  initClusters,
  KERNEL_LAPLACE_DLP,
  KERNEL_LAPLACE_SLP,
  KERNEL_YUKAWA,
  M,
  N,
} from "./kernels";

const X_VEC: usize = memory.data(128 * 8);
const Y_VEC: usize = memory.data(128 * 8);

@inline
function fnv1aU64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

@inline
function hashF64(h: u64, x: f64): u64 {
  const q: i64 = <i64>Math.round(x * 1e6);
  return fnv1aU64(h, <u64>q);
}

export function benchmark(): u64 {
  initClusters();

  // Deterministic input vector x for H-matrix matvec y = U * (V^T * x)
  for (let j: i32 = 0; j < N; j++) {
    const val: f64 = Math.sin(<f64>(j + 1) * 0.17) + 0.5 * Math.cos(<f64>(j + 1) * 0.31);
    store<f64>(X_VEC + (<usize>j << 3), val);
  }

  let h: u64 = 14695981039346656037;

  const kernels: StaticArray<i32> = [
    KERNEL_LAPLACE_SLP,
    KERNEL_YUKAWA,
    KERNEL_LAPLACE_DLP,
  ];
  const epsList: StaticArray<f64> = [1e-4, 1e-6];

  for (let ki: i32 = 0; ki < 3; ki++) {
    const kind: i32 = unchecked(kernels[ki]);
    for (let ei: i32 = 0; ei < 2; ei++) {
      const eps: f64 = unchecked(epsList[ei]);
      const rank: i32 = compressAcaPlus(kind, eps, 36);
      const relErr: f64 = spotCheckRelError(kind, rank);

      // Verify genuine low-rank compression accuracy
      if (rank <= 0 || relErr > 1e-2) {
        return 0xDEAD0001;
      }

      acaMatvec(rank, X_VEC, Y_VEC);

      h = fnv1aU64(h, <u64>rank);
      h = hashF64(h, lastFrobNorm);
      h = hashF64(h, relErr * 1e4);
      for (let i: i32 = 0; i < M; i++) {
        h = hashF64(h, load<f64>(Y_VEC + (<usize>i << 3)));
      }
    }
  }

  return h;
}
