import { MAX_V, BS_BYTES, bsZero, bsSet } from "./simd_bitset";

export const MAX_E: i32 = 4096;
export const MAX_PRIO: i32 = 32;

// Static arena storage (zero heap allocation, 100% deterministic & idempotent)
// Vertex properties
export const gOwnerPtr: usize = memory.data(512);           // u8[512] (0 = Even, 1 = Odd)
export const gPrioPtr: usize = memory.data(512);            // u8[512] (0..31)
export const gOutDegPtr: usize = memory.data(2048);         // i32[512]

// Forward CSR
export const gFwdOffPtr: usize = memory.data(2052);         // i32[513]
export const gFwdDstPtr: usize = memory.data(16384);        // i32[4096]

// Reverse CSR
export const gRevOffPtr: usize = memory.data(2052);         // i32[513]
export const gRevDstPtr: usize = memory.data(16384);        // i32[4096]

// Priority-partitioned vertex bitsets (32 priorities * 64 bytes = 2048 bytes)
export const gPrioBucketsPtr: usize = memory.data(2048);

// Temporary edge list for CSR build
const gEdgeUPtr: usize = memory.data(16384);                // i32[4096]
const gEdgeVPtr: usize = memory.data(16384);                // i32[4096]
const gRevCursorPtr: usize = memory.data(2048);             // i32[512]

// Output strategies (-1 if unset)
export const gStrategyPtr: usize = memory.data(2048);       // i32[512]

export let gNumV: i32 = 0;
export let gNumE: i32 = 0;
export let gMaxPrioSeen: i32 = 0;

export function arenaReset(numV: i32): void {
  gNumV = numV < MAX_V ? numV : MAX_V;
  gNumE = 0;
  gMaxPrioSeen = 0;

  for (let i: i32 = 0; i < gNumV; i++) {
    store<u8>(gOwnerPtr + <usize>i, 0);
    store<u8>(gPrioPtr + <usize>i, 0);
    store<i32>(gOutDegPtr + (<usize>i << 2), 0);
    store<i32>(gFwdOffPtr + (<usize>i << 2), 0);
    store<i32>(gRevOffPtr + (<usize>i << 2), 0);
    store<i32>(gStrategyPtr + (<usize>i << 2), -1);
  }
  store<i32>(gFwdOffPtr + (<usize>gNumV << 2), 0);
  store<i32>(gRevOffPtr + (<usize>gNumV << 2), 0);

  for (let p: i32 = 0; p < MAX_PRIO; p++) {
    bsZero(gPrioBucketsPtr + <usize>p * BS_BYTES);
  }
}

export function arenaSetVertex(v: i32, owner: i32, prio: i32): void {
  if (v < 0 || v >= gNumV) return;
  const clampedPrio = prio < MAX_PRIO ? prio : (MAX_PRIO - 1);
  store<u8>(gOwnerPtr + <usize>v, <u8>(owner & 1));
  store<u8>(gPrioPtr + <usize>v, <u8>clampedPrio);
  if (clampedPrio > gMaxPrioSeen) gMaxPrioSeen = clampedPrio;
}

export function arenaAddEdge(u: i32, v: i32): void {
  if (u < 0 || u >= gNumV || v < 0 || v >= gNumV || gNumE >= MAX_E) return;
  store<i32>(gEdgeUPtr + (<usize>gNumE << 2), u);
  store<i32>(gEdgeVPtr + (<usize>gNumE << 2), v);
  gNumE++;
}

export function arenaFinalize(): void {
  // Ensure every vertex has at least one outgoing edge (add self-loop if dead-end)
  for (let i: i32 = 0; i < gNumV; i++) {
    store<i32>(gOutDegPtr + (<usize>i << 2), 0);
  }
  for (let e: i32 = 0; e < gNumE; e++) {
    const u = load<i32>(gEdgeUPtr + (<usize>e << 2));
    const off = gOutDegPtr + (<usize>u << 2);
    store<i32>(off, load<i32>(off) + 1);
  }
  for (let v: i32 = 0; v < gNumV; v++) {
    if (load<i32>(gOutDegPtr + (<usize>v << 2)) == 0 && gNumE < MAX_E) {
      arenaAddEdge(v, v);
      store<i32>(gOutDegPtr + (<usize>v << 2), 1);
    }
  }

  // Build priority buckets
  for (let v: i32 = 0; v < gNumV; v++) {
    const p = <i32>load<u8>(gPrioPtr + <usize>v);
    bsSet(gPrioBucketsPtr + <usize>p * BS_BYTES, v);
  }

  // Forward CSR prefix sums
  let sum: i32 = 0;
  for (let v: i32 = 0; v < gNumV; v++) {
    store<i32>(gFwdOffPtr + (<usize>v << 2), sum);
    sum += load<i32>(gOutDegPtr + (<usize>v << 2));
    store<i32>(gRevCursorPtr + (<usize>v << 2), load<i32>(gFwdOffPtr + (<usize>v << 2)));
  }
  store<i32>(gFwdOffPtr + (<usize>gNumV << 2), sum);

  for (let e: i32 = 0; e < gNumE; e++) {
    const u = load<i32>(gEdgeUPtr + (<usize>e << 2));
    const v = load<i32>(gEdgeVPtr + (<usize>e << 2));
    const curOff = gRevCursorPtr + (<usize>u << 2);
    const pos = load<i32>(curOff);
    store<i32>(curOff, pos + 1);
    store<i32>(gFwdDstPtr + (<usize>pos << 2), v);
  }

  // Reverse CSR
  for (let v: i32 = 0; v < gNumV; v++) {
    store<i32>(gRevOffPtr + (<usize>v << 2), 0);
    store<i32>(gRevCursorPtr + (<usize>v << 2), 0);
  }
  for (let e: i32 = 0; e < gNumE; e++) {
    const v = load<i32>(gEdgeVPtr + (<usize>e << 2));
    const cOff = gRevCursorPtr + (<usize>v << 2);
    store<i32>(cOff, load<i32>(cOff) + 1);
  }
  let rsum: i32 = 0;
  for (let v: i32 = 0; v < gNumV; v++) {
    store<i32>(gRevOffPtr + (<usize>v << 2), rsum);
    rsum += load<i32>(gRevCursorPtr + (<usize>v << 2));
    store<i32>(gRevCursorPtr + (<usize>v << 2), load<i32>(gRevOffPtr + (<usize>v << 2)));
  }
  store<i32>(gRevOffPtr + (<usize>gNumV << 2), rsum);

  for (let e: i32 = 0; e < gNumE; e++) {
    const u = load<i32>(gEdgeUPtr + (<usize>e << 2));
    const v = load<i32>(gEdgeVPtr + (<usize>e << 2));
    const cOff = gRevCursorPtr + (<usize>v << 2);
    const pos = load<i32>(cOff);
    store<i32>(cOff, pos + 1);
    store<i32>(gRevDstPtr + (<usize>pos << 2), u);
  }
}

@inline
export function getOwner(v: i32): i32 {
  return <i32>load<u8>(gOwnerPtr + <usize>v);
}

@inline
export function getPrio(v: i32): i32 {
  return <i32>load<u8>(gPrioPtr + <usize>v);
}
