import { l2SqSimd, vecSubSimd, trainKMeans } from "./kmeans";

export const DIM: i32 = 64;
export const M_SUB: i32 = 8;
export const SUB_DIM: i32 = 8; // 8 subspaces * 8 floats = 64 dims
export const NLIST: i32 = 16;
export const K_SUB: i32 = 16;
export const N_VECS: i32 = 512;
export const NPROBE: i32 = 4;
export const TOP_K: i32 = 10;

// Static memory.data buffers (zero dynamic heap growth -> 100% idempotent)
const DB_VECS_PTR: usize = memory.data(512 * 64 * 4);       // 131072 bytes
const RESIDUALS_PTR: usize = memory.data(512 * 64 * 4);     // 131072 bytes
const COARSE_PTR: usize = memory.data(16 * 64 * 4);         // 4096 bytes
const CODEBOOKS_PTR: usize = memory.data(8 * 16 * 8 * 4);   // 4096 bytes (M * K_SUB * SUB_DIM f32)
const SCRATCH_SUM_PTR: usize = memory.data(16 * 64 * 4);    // 4096 bytes
const SCRATCH_CNT_PTR: usize = memory.data(16 * 4);         // 64 bytes
const COARSE_ASSIGN_PTR: usize = memory.data(512 * 4);      // 2048 bytes
const SUB_ASSIGN_PTR: usize = memory.data(512 * 4);         // 2048 bytes

// Inverted file storage
const CELL_START_PTR: usize = memory.data(17 * 4);          // (NLIST + 1) * i32
const CELL_CURSOR_PTR: usize = memory.data(16 * 4);         // NLIST * i32
const INV_IDS_PTR: usize = memory.data(512 * 4);            // N_VECS * i32
const INV_CODES_PTR: usize = memory.data(512 * 8);          // N_VECS * M_SUB u8

// Query workspace
const QUERY_PTR: usize = memory.data(64 * 4);               // DIM * f32
const Q_RESIDUAL_PTR: usize = memory.data(64 * 4);          // DIM * f32
const ADC_LUT_PTR: usize = memory.data(8 * 16 * 4);         // M_SUB * K_SUB * f32
const PROBE_IDS_PTR: usize = memory.data(16 * 4);           // NLIST * i32
const PROBE_DISTS_PTR: usize = memory.data(16 * 4);         // NLIST * f32
const HEAP_IDS_PTR: usize = memory.data(10 * 4);            // TOP_K * i32
const HEAP_DISTS_PTR: usize = memory.data(10 * 4);          // TOP_K * f32

export function getDbVecsPtr(): usize { return DB_VECS_PTR; }
export function getQueryPtr(): usize { return QUERY_PTR; }
export function getHeapIdsPtr(): usize { return HEAP_IDS_PTR; }
export function getHeapDistsPtr(): usize { return HEAP_DISTS_PTR; }

export function buildIvfPqIndex(): void {
  const vecBytes: usize = (<usize>DIM) << 2;
  const subBytes: usize = (<usize>SUB_DIM) << 2;
  const cbSubBytes: usize = (<usize>K_SUB) * subBytes;

  // 1. Train coarse IVF quantizer (NLIST = 16 clusters)
  trainKMeans(
    DB_VECS_PTR,
    vecBytes,
    0,
    N_VECS,
    DIM,
    NLIST,
    6,
    COARSE_PTR,
    SCRATCH_SUM_PTR,
    SCRATCH_CNT_PTR,
    COARSE_ASSIGN_PTR
  );

  // 2. Compute residual vectors r_i = x_i - coarse[assign[i]]
  for (let i: i32 = 0; i < N_VECS; i++) {
    const c = load<i32>(COARSE_ASSIGN_PTR + ((<usize>i) << 2));
    const xPtr = DB_VECS_PTR + (<usize>i) * vecBytes;
    const cPtr = COARSE_PTR + (<usize>c) * vecBytes;
    const rPtr = RESIDUALS_PTR + (<usize>i) * vecBytes;
    vecSubSimd(rPtr, xPtr, cPtr, DIM);
  }

  // 3. Build CSR offsets for inverted lists
  memory.fill(CELL_CURSOR_PTR, 0, (<usize>NLIST) << 2);
  for (let i: i32 = 0; i < N_VECS; i++) {
    const c = load<i32>(COARSE_ASSIGN_PTR + ((<usize>i) << 2));
    const p = CELL_CURSOR_PTR + ((<usize>c) << 2);
    store<i32>(p, load<i32>(p) + 1);
  }

  let running: i32 = 0;
  for (let c: i32 = 0; c < NLIST; c++) {
    store<i32>(CELL_START_PTR + ((<usize>c) << 2), running);
    const cnt = load<i32>(CELL_CURSOR_PTR + ((<usize>c) << 2));
    store<i32>(CELL_CURSOR_PTR + ((<usize>c) << 2), running);
    running += cnt;
  }
  store<i32>(CELL_START_PTR + ((<usize>NLIST) << 2), running);

  // 4. Place vector IDs into inverted lists
  for (let i: i32 = 0; i < N_VECS; i++) {
    const c = load<i32>(COARSE_ASSIGN_PTR + ((<usize>i) << 2));
    const curPtr = CELL_CURSOR_PTR + ((<usize>c) << 2);
    const slot = load<i32>(curPtr);
    store<i32>(curPtr, slot + 1);
    store<i32>(INV_IDS_PTR + ((<usize>slot) << 2), i);
  }

  // 5. Train M_SUB = 8 subspace PQ codebooks on residuals and encode vectors in IVF order
  for (let m: i32 = 0; m < M_SUB; m++) {
    const subOff: usize = (<usize>m) * subBytes;
    const cbPtr = CODEBOOKS_PTR + (<usize>m) * cbSubBytes;
    trainKMeans(
      RESIDUALS_PTR,
      vecBytes,
      subOff,
      N_VECS,
      SUB_DIM,
      K_SUB,
      6,
      cbPtr,
      SCRATCH_SUM_PTR,
      SCRATCH_CNT_PTR,
      SUB_ASSIGN_PTR
    );
  }

  // Quantize each vector in inverted list order to 8 PQ bytes
  for (let slot: i32 = 0; slot < N_VECS; slot++) {
    const vecId = load<i32>(INV_IDS_PTR + ((<usize>slot) << 2));
    const rPtr = RESIDUALS_PTR + (<usize>vecId) * vecBytes;
    const codeBase = INV_CODES_PTR + (<usize>slot) * (<usize>M_SUB);
    for (let m: i32 = 0; m < M_SUB; m++) {
      const subPtr = rPtr + (<usize>m) * subBytes;
      const cbPtr = CODEBOOKS_PTR + (<usize>m) * cbSubBytes;
      let bestK: i32 = 0;
      let bestD: f32 = l2SqSimd(subPtr, cbPtr, SUB_DIM);
      for (let k: i32 = 1; k < K_SUB; k++) {
        const d = l2SqSimd(subPtr, cbPtr + (<usize>k) * subBytes, SUB_DIM);
        if (d < bestD) {
          bestD = d;
          bestK = k;
        }
      }
      store<u8>(codeBase + (<usize>m), <u8>bestK);
    }
  }
}

@inline
function siftDownMax(heapSize: i32, idx: i32): void {
  let i = idx;
  while (true) {
    const left = (i << 1) + 1;
    if (left >= heapSize) break;
    const right = left + 1;
    let largest = left;
    const dLeft = load<f32>(HEAP_DISTS_PTR + ((<usize>left) << 2));
    if (right < heapSize) {
      const dRight = load<f32>(HEAP_DISTS_PTR + ((<usize>right) << 2));
      if (dRight > dLeft) largest = right;
    }
    const dCur = load<f32>(HEAP_DISTS_PTR + ((<usize>i) << 2));
    const dLargest = load<f32>(HEAP_DISTS_PTR + ((<usize>largest) << 2));
    if (dCur >= dLargest) break;

    const idCur = load<i32>(HEAP_IDS_PTR + ((<usize>i) << 2));
    const idLar = load<i32>(HEAP_IDS_PTR + ((<usize>largest) << 2));
    store<f32>(HEAP_DISTS_PTR + ((<usize>i) << 2), dLargest);
    store<i32>(HEAP_IDS_PTR + ((<usize>i) << 2), idLar);
    store<f32>(HEAP_DISTS_PTR + ((<usize>largest) << 2), dCur);
    store<i32>(HEAP_IDS_PTR + ((<usize>largest) << 2), idCur);
    i = largest;
  }
}

export function searchIvfPq(): i32 {
  const vecBytes: usize = (<usize>DIM) << 2;
  const subBytes: usize = (<usize>SUB_DIM) << 2;
  const cbSubBytes: usize = (<usize>K_SUB) * subBytes;

  // 1. Score all coarse centroids
  for (let c: i32 = 0; c < NLIST; c++) {
    const d = l2SqSimd(QUERY_PTR, COARSE_PTR + (<usize>c) * vecBytes, DIM);
    store<i32>(PROBE_IDS_PTR + ((<usize>c) << 2), c);
    store<f32>(PROBE_DISTS_PTR + ((<usize>c) << 2), d);
  }

  // Partial selection sort for top NPROBE coarse cells
  for (let i: i32 = 0; i < NPROBE; i++) {
    let best = i;
    let bestD = load<f32>(PROBE_DISTS_PTR + ((<usize>i) << 2));
    for (let j: i32 = i + 1; j < NLIST; j++) {
      const dj = load<f32>(PROBE_DISTS_PTR + ((<usize>j) << 2));
      if (dj < bestD) {
        bestD = dj;
        best = j;
      }
    }
    if (best != i) {
      const idI = load<i32>(PROBE_IDS_PTR + ((<usize>i) << 2));
      const dI = load<f32>(PROBE_DISTS_PTR + ((<usize>i) << 2));
      store<i32>(PROBE_IDS_PTR + ((<usize>i) << 2), load<i32>(PROBE_IDS_PTR + ((<usize>best) << 2)));
      store<f32>(PROBE_DISTS_PTR + ((<usize>i) << 2), bestD);
      store<i32>(PROBE_IDS_PTR + ((<usize>best) << 2), idI);
      store<f32>(PROBE_DISTS_PTR + ((<usize>best) << 2), dI);
    }
  }

  let heapSize: i32 = 0;

  // 2. Probe top NPROBE cells with per-cell residual ADC LUT
  for (let p: i32 = 0; p < NPROBE; p++) {
    const cell = load<i32>(PROBE_IDS_PTR + ((<usize>p) << 2));
    const start = load<i32>(CELL_START_PTR + ((<usize>cell) << 2));
    const end = load<i32>(CELL_START_PTR + ((<usize>(cell + 1)) << 2));
    if (start >= end) continue;

    // Residual query vector: q_res = query - coarse[cell]
    vecSubSimd(Q_RESIDUAL_PTR, QUERY_PTR, COARSE_PTR + (<usize>cell) * vecBytes, DIM);

    // Build M_SUB x K_SUB Asymmetric Distance Computation (ADC) LUT using SIMD128
    for (let m: i32 = 0; m < M_SUB; m++) {
      const qSub = Q_RESIDUAL_PTR + (<usize>m) * subBytes;
      const cbPtr = CODEBOOKS_PTR + (<usize>m) * cbSubBytes;
      const lutRow = ADC_LUT_PTR + ((<usize>m * <usize>K_SUB) << 2);
      const qv0 = v128.load(qSub);
      const qv1 = v128.load(qSub + 16);

      for (let k: i32 = 0; k < K_SUB; k++) {
        const cSub = cbPtr + (<usize>k) * subBytes;
        const d0 = f32x4.sub(qv0, v128.load(cSub));
        const d1 = f32x4.sub(qv1, v128.load(cSub + 16));
        const acc = f32x4.add(f32x4.mul(d0, d0), f32x4.mul(d1, d1));
        const dist =
          f32x4.extract_lane(acc, 0) +
          f32x4.extract_lane(acc, 1) +
          f32x4.extract_lane(acc, 2) +
          f32x4.extract_lane(acc, 3);
        store<f32>(lutRow + ((<usize>k) << 2), dist);
      }
    }

    // 3. Scan inverted list accumulating 8 LUT lookups per candidate
    for (let slot: i32 = start; slot < end; slot++) {
      const codePtr = INV_CODES_PTR + (<usize>slot) * (<usize>M_SUB);
      const c0 = <usize>load<u8>(codePtr);
      const c1 = <usize>load<u8>(codePtr + 1);
      const c2 = <usize>load<u8>(codePtr + 2);
      const c3 = <usize>load<u8>(codePtr + 3);
      const c4 = <usize>load<u8>(codePtr + 4);
      const c5 = <usize>load<u8>(codePtr + 5);
      const c6 = <usize>load<u8>(codePtr + 6);
      const c7 = <usize>load<u8>(codePtr + 7);

      const dist =
        load<f32>(ADC_LUT_PTR + ((0 * K_SUB + <i32>c0) << 2)) +
        load<f32>(ADC_LUT_PTR + ((1 * K_SUB + <i32>c1) << 2)) +
        load<f32>(ADC_LUT_PTR + ((2 * K_SUB + <i32>c2) << 2)) +
        load<f32>(ADC_LUT_PTR + ((3 * K_SUB + <i32>c3) << 2)) +
        load<f32>(ADC_LUT_PTR + ((4 * K_SUB + <i32>c4) << 2)) +
        load<f32>(ADC_LUT_PTR + ((5 * K_SUB + <i32>c5) << 2)) +
        load<f32>(ADC_LUT_PTR + ((6 * K_SUB + <i32>c6) << 2)) +
        load<f32>(ADC_LUT_PTR + ((7 * K_SUB + <i32>c7) << 2));

      const vecId = load<i32>(INV_IDS_PTR + ((<usize>slot) << 2));

      if (heapSize < TOP_K) {
        store<f32>(HEAP_DISTS_PTR + ((<usize>heapSize) << 2), dist);
        store<i32>(HEAP_IDS_PTR + ((<usize>heapSize) << 2), vecId);
        heapSize++;
        if (heapSize == TOP_K) {
          for (let h: i32 = (TOP_K >> 1) - 1; h >= 0; h--) {
            siftDownMax(TOP_K, h);
          }
        }
      } else if (dist < load<f32>(HEAP_DISTS_PTR)) {
        store<f32>(HEAP_DISTS_PTR, dist);
        store<i32>(HEAP_IDS_PTR, vecId);
        siftDownMax(TOP_K, 0);
      }
    }
  }

  // Sort top-k ascending by distance
  for (let i: i32 = 0; i < heapSize; i++) {
    let best = i;
    let bestD = load<f32>(HEAP_DISTS_PTR + ((<usize>i) << 2));
    for (let j: i32 = i + 1; j < heapSize; j++) {
      const dj = load<f32>(HEAP_DISTS_PTR + ((<usize>j) << 2));
      if (dj < bestD) {
        bestD = dj;
        best = j;
      }
    }
    if (best != i) {
      const idI = load<i32>(HEAP_IDS_PTR + ((<usize>i) << 2));
      const dI = load<f32>(HEAP_DISTS_PTR + ((<usize>i) << 2));
      store<i32>(HEAP_IDS_PTR + ((<usize>i) << 2), load<i32>(HEAP_IDS_PTR + ((<usize>best) << 2)));
      store<f32>(HEAP_DISTS_PTR + ((<usize>i) << 2), bestD);
      store<i32>(HEAP_IDS_PTR + ((<usize>best) << 2), idI);
      store<f32>(HEAP_DISTS_PTR + ((<usize>best) << 2), dI);
    }
  }

  return heapSize;
}
