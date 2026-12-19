export const MAX_V: i32 = 512;
export const MAX_E: i32 = 2048;
export const MAX_PAIRS: i32 = 12;

// Directed CSR graph + reverse CSR graph + Streett/Rabin pair bitmasks
export const HEAD_PTR: usize = memory.data(513 * 4);
export const TO_PTR: usize = memory.data(2048 * 4);
export const REV_HEAD_PTR: usize = memory.data(513 * 4);
export const REV_TO_PTR: usize = memory.data(2048 * 4);
export const HAS_SELF_LOOP_PTR: usize = memory.data(512);

// Raw edge staging
export const EDGE_U_PTR: usize = memory.data(2048 * 4);
export const EDGE_V_PTR: usize = memory.data(2048 * 4);
export const DEG_PTR: usize = memory.data(512 * 4);
export const CUR_PTR: usize = memory.data(512 * 4);

// Streett/Rabin masks per vertex: bit i set => vertex in B_i (or L_i), G_i (or U_i)
export const BAD_MASK_PTR: usize = memory.data(512 * 4);
export const GOOD_MASK_PTR: usize = memory.data(512 * 4);

export let numVerts: i32 = 0;
export let numEdges: i32 = 0;
export let numPairs: i32 = 0;

@inline
export function splitmix64(state: u64): u64 {
  let z = state + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

@inline
export function fnv1aMix(h: u64, v: u64): u64 {
  let acc = h;
  for (let s: u32 = 0; s < 64; s += 8) {
    acc ^= (v >> s) & 0xFF;
    acc *= 1099511628211;
  }
  return acc;
}

export function initGraph(n: i32, pairs: i32): void {
  numVerts = n;
  numEdges = 0;
  numPairs = pairs;
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(HAS_SELF_LOOP_PTR + <usize>i, 0);
    store<u32>(BAD_MASK_PTR + <usize>(i << 2), 0);
    store<u32>(GOOD_MASK_PTR + <usize>(i << 2), 0);
  }
}

export function addEdge(u: i32, v: i32): void {
  if (numEdges >= MAX_E || u < 0 || u >= numVerts || v < 0 || v >= numVerts) return;
  store<i32>(EDGE_U_PTR + <usize>(numEdges << 2), u);
  store<i32>(EDGE_V_PTR + <usize>(numEdges << 2), v);
  if (u == v) {
    store<u8>(HAS_SELF_LOOP_PTR + <usize>u, 1);
  }
  numEdges++;
}

export function addToBadSet(v: i32, pairIdx: i32): void {
  const ptr = BAD_MASK_PTR + <usize>(v << 2);
  store<u32>(ptr, load<u32>(ptr) | (<u32>1 << pairIdx));
}

export function addToGoodSet(v: i32, pairIdx: i32): void {
  const ptr = GOOD_MASK_PTR + <usize>(v << 2);
  store<u32>(ptr, load<u32>(ptr) | (<u32>1 << pairIdx));
}

export function buildCsr(): void {
  const n = numVerts;
  const m = numEdges;

  // Forward CSR
  for (let i: i32 = 0; i < n; i++) store<i32>(DEG_PTR + <usize>(i << 2), 0);
  for (let e: i32 = 0; e < m; e++) {
    const u = load<i32>(EDGE_U_PTR + <usize>(e << 2));
    store<i32>(DEG_PTR + <usize>(u << 2), load<i32>(DEG_PTR + <usize>(u << 2)) + 1);
  }
  store<i32>(HEAD_PTR, 0);
  for (let i: i32 = 0; i < n; i++) {
    const prev = load<i32>(HEAD_PTR + <usize>(i << 2));
    const d = load<i32>(DEG_PTR + <usize>(i << 2));
    store<i32>(HEAD_PTR + <usize>((i + 1) << 2), prev + d);
    store<i32>(CUR_PTR + <usize>(i << 2), prev);
  }
  for (let e: i32 = 0; e < m; e++) {
    const u = load<i32>(EDGE_U_PTR + <usize>(e << 2));
    const v = load<i32>(EDGE_V_PTR + <usize>(e << 2));
    const pos = load<i32>(CUR_PTR + <usize>(u << 2));
    store<i32>(CUR_PTR + <usize>(u << 2), pos + 1);
    store<i32>(TO_PTR + <usize>(pos << 2), v);
  }

  // Reverse CSR (for backward attractor reachability)
  for (let i: i32 = 0; i < n; i++) store<i32>(DEG_PTR + <usize>(i << 2), 0);
  for (let e: i32 = 0; e < m; e++) {
    const v = load<i32>(EDGE_V_PTR + <usize>(e << 2));
    store<i32>(DEG_PTR + <usize>(v << 2), load<i32>(DEG_PTR + <usize>(v << 2)) + 1);
  }
  store<i32>(REV_HEAD_PTR, 0);
  for (let i: i32 = 0; i < n; i++) {
    const prev = load<i32>(REV_HEAD_PTR + <usize>(i << 2));
    const d = load<i32>(DEG_PTR + <usize>(i << 2));
    store<i32>(REV_HEAD_PTR + <usize>((i + 1) << 2), prev + d);
    store<i32>(CUR_PTR + <usize>(i << 2), prev);
  }
  for (let e: i32 = 0; e < m; e++) {
    const u = load<i32>(EDGE_U_PTR + <usize>(e << 2));
    const v = load<i32>(EDGE_V_PTR + <usize>(e << 2));
    const pos = load<i32>(CUR_PTR + <usize>(v << 2));
    store<i32>(CUR_PTR + <usize>(v << 2), pos + 1);
    store<i32>(REV_TO_PTR + <usize>(pos << 2), u);
  }
}

export function generateOmegaAutomaton(n: i32, avgDeg: i32, pairs: i32, seed: u64): void {
  initGraph(n, pairs);
  let rng = seed;

  // Build multi-SCC backbone: partition into ~6..10 coupled clusters with cross-transitions
  const numClusters = n >= 128 ? 8 : 4;
  const cSize = n / numClusters;
  for (let c: i32 = 0; c < numClusters; c++) {
    const base = c * cSize;
    const end = c == numClusters - 1 ? n : base + cSize;
    // Intra-cluster cycle
    for (let u: i32 = base; u < end; u++) {
      const nxt = u + 1 < end ? u + 1 : base;
      addEdge(u, nxt);
    }
    // Forward link to next cluster
    if (c + 1 < numClusters) {
      addEdge(base, (c + 1) * cSize);
    }
  }
  // Occasional feedback edge between clusters to induce larger outer SCCs with bad sub-cycles
  if (numClusters >= 4) {
    addEdge(2 * cSize - 1, 0);
    addEdge(n - 1, cSize);
  }

  let targetM = n * avgDeg;
  if (targetM > MAX_E) targetM = MAX_E;
  while (numEdges < targetM) {
    rng = splitmix64(rng);
    const u = <i32>(rng % <u64>n);
    rng = splitmix64(rng);
    // Bias toward nearby cluster vertices + occasional global jump
    let v: i32;
    if ((rng & 3) != 0) {
      const span = cSize * 2;
      const offset = <i32>((rng >> 8) % <u64>span) - cSize;
      v = (u + offset + n) % n;
    } else {
      v = <i32>((rng >> 8) % <u64>n);
    }
    addEdge(u, v);
  }

  // Assign Streett / Rabin fairness pairs across clusters so some SCCs fail initially and require pruning
  for (let p: i32 = 0; p < pairs; p++) {
    for (let v: i32 = 0; v < n; v++) {
      rng = splitmix64(rng);
      const r = <i32>(rng & 31);
      // Cluster 0 has extra bad-without-good traps; later clusters have balanced good sets
      if (v < cSize) {
        if (r < 4) addToBadSet(v, p);
        else if (r == 5 && (p & 1) == 0) addToGoodSet(v, p);
      } else {
        if (r < 3) addToBadSet(v, p);
        else if (r >= 27) addToGoodSet(v, p);
      }
    }
  }

  buildCsr();
}
