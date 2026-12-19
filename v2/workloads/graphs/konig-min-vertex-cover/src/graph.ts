export const MAX_U: i32 = 1024;
export const MAX_V: i32 = 1024;
export const MAX_E: i32 = 32768;

// CSR forward adjacency (U -> V)
export const OFF_U: usize = memory.data((MAX_U + 1) * 4);
export const EDGES_U: usize = memory.data(MAX_E * 4);

// CSR reverse adjacency (V -> U) for Dulmage-Mendelsohn backward alternating reachability
export const OFF_V: usize = memory.data((MAX_V + 1) * 4);
export const EDGES_V: usize = memory.data(MAX_E * 4);

// Scratch edge construction buffers
const RAW_U: usize = memory.data(MAX_E * 4);
const RAW_V: usize = memory.data(MAX_E * 4);
const DEG_U: usize = memory.data(MAX_U * 4);
const DEG_V: usize = memory.data(MAX_V * 4);
const CUR_U: usize = memory.data(MAX_U * 4);
const CUR_V: usize = memory.data(MAX_V * 4);
const SEEN_V: usize = memory.data(MAX_V * 4);

export let gNU: i32 = 0;
export let gNV: i32 = 0;
export let gNE: i32 = 0;

let rngState: u64 = 0x9E3779B97F4A7C15;

export function seedRng(seed: u64): void {
  rngState = seed == 0 ? 0x9E3779B97F4A7C15 : seed;
}

@inline
export function nextU64(): u64 {
  let x = rngState;
  x ^= x << 13;
  x ^= x >> 7;
  x ^= x << 17;
  rngState = x;
  return x;
}

@inline
export function boundedI32(bound: u32): i32 {
  const hi: u64 = nextU64() >> 32;
  return <i32>((hi * <u64>bound) >> 32);
}

@inline
export function simdFillI32(ptr: usize, count: i32, val: i32): void {
  const v = i32x4.splat(val);
  let i: i32 = 0;
  for (; i + 4 <= count; i += 4) {
    v128.store(ptr + (<usize>i << 2), v);
  }
  for (; i < count; i++) {
    store<i32>(ptr + (<usize>i << 2), val);
  }
}

function finalizeCsr(nU: i32, nV: i32, m: i32): void {
  gNU = nU;
  gNV = nV;
  gNE = m;

  simdFillI32(DEG_U, nU, 0);
  simdFillI32(DEG_V, nV, 0);

  for (let i: i32 = 0; i < m; i++) {
    const u = load<i32>(RAW_U + (<usize>i << 2));
    const v = load<i32>(RAW_V + (<usize>i << 2));
    store<i32>(DEG_U + (<usize>u << 2), load<i32>(DEG_U + (<usize>u << 2)) + 1);
    store<i32>(DEG_V + (<usize>v << 2), load<i32>(DEG_V + (<usize>v << 2)) + 1);
  }

  let sumU: i32 = 0;
  for (let u: i32 = 0; u < nU; u++) {
    store<i32>(OFF_U + (<usize>u << 2), sumU);
    store<i32>(CUR_U + (<usize>u << 2), sumU);
    sumU += load<i32>(DEG_U + (<usize>u << 2));
  }
  store<i32>(OFF_U + (<usize>nU << 2), sumU);

  let sumV: i32 = 0;
  for (let v: i32 = 0; v < nV; v++) {
    store<i32>(OFF_V + (<usize>v << 2), sumV);
    store<i32>(CUR_V + (<usize>v << 2), sumV);
    sumV += load<i32>(DEG_V + (<usize>v << 2));
  }
  store<i32>(OFF_V + (<usize>nV << 2), sumV);

  for (let i: i32 = 0; i < m; i++) {
    const u = load<i32>(RAW_U + (<usize>i << 2));
    const v = load<i32>(RAW_V + (<usize>i << 2));
    const pu = load<i32>(CUR_U + (<usize>u << 2));
    store<i32>(EDGES_U + (<usize>pu << 2), v);
    store<i32>(CUR_U + (<usize>u << 2), pu + 1);

    const pv = load<i32>(CUR_V + (<usize>v << 2));
    store<i32>(EDGES_V + (<usize>pv << 2), u);
    store<i32>(CUR_V + (<usize>v << 2), pv + 1);
  }
}

// Structured 3-zone Dulmage-Mendelsohn generator:
// Zone A (under-constrained): U_A > V_A (produces non-empty D_under)
// Zone B (well-constrained square core): several SCC-linked blocks + DAG cross-edges
// Zone C (over-constrained): U_C < V_C (produces non-empty D_over)
export function genDmStructured(nU: i32, nV: i32, seed: u64): void {
  seedRng(seed);
  simdFillI32(SEEN_V, nV, -1);

  const uA = nU / 4;
  const vA = uA / 2;
  const uC = nU / 5;
  const vC = (nV - vA) / 3;
  const coreU = nU - uA - uC;
  const coreV = nV - vA - vC;
  const coreN = coreU < coreV ? coreU : coreV;

  let m: i32 = 0;

  // Zone A: U[0..uA) -> V[0..vA)
  for (let u: i32 = 0; u < uA; u++) {
    const deg = 2 + boundedI32(3);
    for (let k: i32 = 0; k < deg && m < MAX_E; k++) {
      const v = boundedI32(<u32>vA);
      if (load<i32>(SEEN_V + (<usize>v << 2)) != u) {
        store<i32>(SEEN_V + (<usize>v << 2), u);
        store<i32>(RAW_U + (<usize>m << 2), u);
        store<i32>(RAW_V + (<usize>m << 2), v);
        m++;
      }
    }
  }

  // Zone B (Square Core): partitioned into 6 irreducible SCC blocks with DAG edges forward
  const numBlocks: i32 = 6;
  const blockSize = coreN / numBlocks;
  for (let i: i32 = 0; i < coreN; i++) {
    const u = uA + i;
    const b = i / blockSize < numBlocks ? i / blockSize : numBlocks - 1;
    const bStart = b * blockSize;
    const bLen = b == numBlocks - 1 ? coreN - bStart : blockSize;

    // Guaranteed matching spine within block + dense intra-block cycle edges
    const vSpine = vA + bStart + ((i - bStart) % bLen);
    if (load<i32>(SEEN_V + (<usize>vSpine << 2)) != u && m < MAX_E) {
      store<i32>(SEEN_V + (<usize>vSpine << 2), u);
      store<i32>(RAW_U + (<usize>m << 2), u);
      store<i32>(RAW_V + (<usize>m << 2), vSpine);
      m++;
    }
    const vShift = vA + bStart + ((i - bStart + 1) % bLen);
    if (load<i32>(SEEN_V + (<usize>vShift << 2)) != u && m < MAX_E) {
      store<i32>(SEEN_V + (<usize>vShift << 2), u);
      store<i32>(RAW_U + (<usize>m << 2), u);
      store<i32>(RAW_V + (<usize>m << 2), vShift);
      m++;
    }
    for (let k: i32 = 0; k < 2 && m < MAX_E; k++) {
      const v = vA + bStart + boundedI32(<u32>bLen);
      if (load<i32>(SEEN_V + (<usize>v << 2)) != u) {
        store<i32>(SEEN_V + (<usize>v << 2), u);
        store<i32>(RAW_U + (<usize>m << 2), u);
        store<i32>(RAW_V + (<usize>m << 2), v);
        m++;
      }
    }
    // Forward DAG edge to later block (keeps blocks distinct SCCs!)
    if (b + 1 < numBlocks && (nextU64() & 3) == 0 && m < MAX_E) {
      const nbStart = (b + 1) * blockSize;
      const nbLen = b + 1 == numBlocks - 1 ? coreN - nbStart : blockSize;
      const v = vA + nbStart + boundedI32(<u32>nbLen);
      if (load<i32>(SEEN_V + (<usize>v << 2)) != u) {
        store<i32>(SEEN_V + (<usize>v << 2), u);
        store<i32>(RAW_U + (<usize>m << 2), u);
        store<i32>(RAW_V + (<usize>m << 2), v);
        m++;
      }
    }
    // Optional edge from core U into Zone A V (valid in DM partial order: S -> H)
    if ((nextU64() & 7) == 0 && vA > 0 && m < MAX_E) {
      const v = boundedI32(<u32>vA);
      if (load<i32>(SEEN_V + (<usize>v << 2)) != u) {
        store<i32>(SEEN_V + (<usize>v << 2), u);
        store<i32>(RAW_U + (<usize>m << 2), u);
        store<i32>(RAW_V + (<usize>m << 2), v);
        m++;
      }
    }
  }

  // Zone C: U[uA+coreN..nU) -> V[vA+coreN..nV)
  const uCStart = uA + coreN;
  const vCStart = vA + coreN;
  const vCLen = nV - vCStart;
  for (let u: i32 = uCStart; u < nU; u++) {
    const deg = 3 + boundedI32(4);
    for (let k: i32 = 0; k < deg && m < MAX_E; k++) {
      const v = vCStart + boundedI32(<u32>vCLen);
      if (load<i32>(SEEN_V + (<usize>v << 2)) != u) {
        store<i32>(SEEN_V + (<usize>v << 2), u);
        store<i32>(RAW_U + (<usize>m << 2), u);
        store<i32>(RAW_V + (<usize>m << 2), v);
        m++;
      }
    }
  }

  finalizeCsr(nU, nV, m);
}

// Sparse random bipartite graph
export function genRandomBipartite(nU: i32, nV: i32, avgDeg: i32, seed: u64): void {
  seedRng(seed);
  simdFillI32(SEEN_V, nV, -1);

  let m: i32 = 0;
  for (let u: i32 = 0; u < nU; u++) {
    let deg = avgDeg + (boundedI32(5) - 2);
    if (deg < 1) deg = 1;
    for (let k: i32 = 0; k < deg && m < MAX_E; k++) {
      const v = boundedI32(<u32>nV);
      if (load<i32>(SEEN_V + (<usize>v << 2)) != u) {
        store<i32>(SEEN_V + (<usize>v << 2), u);
        store<i32>(RAW_U + (<usize>m << 2), u);
        store<i32>(RAW_V + (<usize>m << 2), v);
        m++;
      }
    }
  }
  finalizeCsr(nU, nV, m);
}

// 2D Grid / planar bipartite graph (checkerboard 2-coloring on rows x cols)
export function genGridBipartite(rows: i32, cols: i32, dropMask: i32, seed: u64): void {
  seedRng(seed);
  const total = rows * cols;
  let uIdx: i32 = 0;
  let vIdx: i32 = 0;
  // Map cell -> bipartite side index in DEG_U temporarily
  for (let r: i32 = 0; r < rows; r++) {
    for (let c: i32 = 0; c < cols; c++) {
      const cell = r * cols + c;
      if (((r + c) & 1) == 0) {
        store<i32>(CUR_U + (<usize>cell << 2), uIdx++);
      } else {
        store<i32>(CUR_U + (<usize>cell << 2), vIdx++);
      }
    }
  }

  let m: i32 = 0;
  for (let r: i32 = 0; r < rows; r++) {
    for (let c: i32 = 0; c < cols; c++) {
      if (((r + c) & 1) != 0) continue;
      const u = load<i32>(CUR_U + (<usize>(r * cols + c) << 2));
      const dr = [-1, 1, 0, 0];
      const dc = [0, 0, -1, 1];
      for (let d: i32 = 0; d < 4; d++) {
        const nr = r + unchecked(dr[d]);
        const nc = c + unchecked(dc[d]);
        if (nr >= 0 && nr < rows && nc >= 0 && nc < cols) {
          if (dropMask != 0 && (boundedI32(16) < dropMask)) continue;
          const v = load<i32>(CUR_U + (<usize>(nr * cols + nc) << 2));
          if (m < MAX_E) {
            store<i32>(RAW_U + (<usize>m << 2), u);
            store<i32>(RAW_V + (<usize>m << 2), v);
            m++;
          }
        }
      }
    }
  }
  if (total > 0) {
    finalizeCsr(uIdx, vIdx, m);
  }
}
