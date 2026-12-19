import { EDGES_U, EDGES_V, gNU, gNV, MAX_U, MAX_V, OFF_U, OFF_V, simdFillI32 } from "./graph";
import { PAIR_U, PAIR_V } from "./matching";

// Konig alternating reachability from unmatched U (yields Z_U, Z_V) -> D_under
const VIS_U_FWD: usize = memory.data(MAX_U * 4);
const VIS_V_FWD: usize = memory.data(MAX_V * 4);

// Reverse alternating reachability from unmatched V (yields R_U, R_V) -> D_over
const VIS_U_REV: usize = memory.data(MAX_U * 4);
const VIS_V_REV: usize = memory.data(MAX_V * 4);

// Vertex cover flags (1 = in MVC, 0 = in MIS)
export const MVC_U: usize = memory.data(MAX_U * 4);
export const MVC_V: usize = memory.data(MAX_V * 4);

// DM coarse classification: 0 = core (S), 1 = under-constrained (H), 2 = over-constrained (V)
export const DM_U: usize = memory.data(MAX_U * 4);
export const DM_V: usize = memory.data(MAX_V * 4);

const BFS_Q: usize = memory.data((MAX_U + MAX_V) * 4);

// Iterative Tarjan SCC buffers on core matched pairs
const CORE_U_LIST: usize = memory.data(MAX_U * 4);
const U_TO_CORE: usize = memory.data(MAX_U * 4);
const V_TO_CORE: usize = memory.data(MAX_V * 4);
const DISC: usize = memory.data(MAX_U * 4);
const LOW: usize = memory.data(MAX_U * 4);
const ON_STACK: usize = memory.data(MAX_U * 4);
const T_STACK: usize = memory.data(MAX_U * 4);
const DFS_NODE: usize = memory.data(MAX_U * 4);
const DFS_EDGE: usize = memory.data(MAX_U * 4);
export const CORE_SCC: usize = memory.data(MAX_U * 4);

export let lastCoverSize: i32 = 0;
export let lastMisSize: i32 = 0;
export let lastUnderU: i32 = 0;
export let lastUnderV: i32 = 0;
export let lastOverU: i32 = 0;
export let lastOverV: i32 = 0;
export let lastCorePairs: i32 = 0;
export let lastSccCount: i32 = 0;
export let lastMaxSccSize: i32 = 0;

function simdSumOnes(ptr: usize, count: i32): i32 {
  let acc = i32x4.splat(0);
  let i: i32 = 0;
  for (; i + 4 <= count; i += 4) {
    acc = i32x4.add(acc, v128.load(ptr + (<usize>i << 2)));
  }
  let total =
    i32x4.extract_lane(acc, 0) +
    i32x4.extract_lane(acc, 1) +
    i32x4.extract_lane(acc, 2) +
    i32x4.extract_lane(acc, 3);
  for (; i < count; i++) {
    total += load<i32>(ptr + (<usize>i << 2));
  }
  return total;
}

export function runKonigAndDulmage(matchingSize: i32): bool {
  const nU = gNU;
  const nV = gNV;

  // 1. Forward alternating BFS from unmatched U -> (VIS_U_FWD, VIS_V_FWD)
  simdFillI32(VIS_U_FWD, nU, 0);
  simdFillI32(VIS_V_FWD, nV, 0);
  let head: i32 = 0;
  let tail: i32 = 0;
  for (let u: i32 = 0; u < nU; u++) {
    if (load<i32>(PAIR_U + (<usize>u << 2)) == -1) {
      store<i32>(VIS_U_FWD + (<usize>u << 2), 1);
      store<i32>(BFS_Q + (<usize>tail << 2), u);
      tail++;
    }
  }
  while (head < tail) {
    const u = load<i32>(BFS_Q + (<usize>head << 2));
    head++;
    const matchedV = load<i32>(PAIR_U + (<usize>u << 2));
    const start = load<i32>(OFF_U + (<usize>u << 2));
    const end = load<i32>(OFF_U + (<usize>(u + 1) << 2));
    for (let e: i32 = start; e < end; e++) {
      const v = load<i32>(EDGES_U + (<usize>e << 2));
      if (v != matchedV && load<i32>(VIS_V_FWD + (<usize>v << 2)) == 0) {
        store<i32>(VIS_V_FWD + (<usize>v << 2), 1);
        const pu = load<i32>(PAIR_V + (<usize>v << 2));
        if (pu == -1) return false; // Augmenting path still exists -> invalid matching!
        if (load<i32>(VIS_U_FWD + (<usize>pu << 2)) == 0) {
          store<i32>(VIS_U_FWD + (<usize>pu << 2), 1);
          store<i32>(BFS_Q + (<usize>tail << 2), pu);
          tail++;
        }
      }
    }
  }

  // 2. Konig Minimum Vertex Cover: MVC_U = 1 - VIS_U_FWD, MVC_V = VIS_V_FWD
  const ones = i32x4.splat(1);
  let i: i32 = 0;
  for (; i + 4 <= nU; i += 4) {
    const z = v128.load(VIS_U_FWD + (<usize>i << 2));
    v128.store(MVC_U + (<usize>i << 2), i32x4.sub(ones, z));
  }
  for (; i < nU; i++) {
    store<i32>(MVC_U + (<usize>i << 2), 1 - load<i32>(VIS_U_FWD + (<usize>i << 2)));
  }
  memory.copy(MVC_V, VIS_V_FWD, <usize>nV << 2);

  lastCoverSize = simdSumOnes(MVC_U, nU) + simdSumOnes(MVC_V, nV);
  lastMisSize = nU + nV - lastCoverSize;
  if (lastCoverSize != matchingSize) return false;

  // Verify every edge is covered by MVC (and equivalently MIS has zero edges)
  for (let u: i32 = 0; u < nU; u++) {
    if (load<i32>(MVC_U + (<usize>u << 2)) != 0) continue;
    const start = load<i32>(OFF_U + (<usize>u << 2));
    const end = load<i32>(OFF_U + (<usize>(u + 1) << 2));
    for (let e: i32 = start; e < end; e++) {
      const v = load<i32>(EDGES_U + (<usize>e << 2));
      if (load<i32>(MVC_V + (<usize>v << 2)) == 0) return false;
    }
  }

  // 3. Reverse alternating BFS from unmatched V -> (VIS_U_REV, VIS_V_REV)
  simdFillI32(VIS_U_REV, nU, 0);
  simdFillI32(VIS_V_REV, nV, 0);
  head = 0;
  tail = 0;
  for (let v: i32 = 0; v < nV; v++) {
    if (load<i32>(PAIR_V + (<usize>v << 2)) == -1) {
      store<i32>(VIS_V_REV + (<usize>v << 2), 1);
      store<i32>(BFS_Q + (<usize>tail << 2), v);
      tail++;
    }
  }
  while (head < tail) {
    const v = load<i32>(BFS_Q + (<usize>head << 2));
    head++;
    const matchedU = load<i32>(PAIR_V + (<usize>v << 2));
    const start = load<i32>(OFF_V + (<usize>v << 2));
    const end = load<i32>(OFF_V + (<usize>(v + 1) << 2));
    for (let e: i32 = start; e < end; e++) {
      const u = load<i32>(EDGES_V + (<usize>e << 2));
      if (u != matchedU && load<i32>(VIS_U_REV + (<usize>u << 2)) == 0) {
        store<i32>(VIS_U_REV + (<usize>u << 2), 1);
        const pv = load<i32>(PAIR_U + (<usize>u << 2));
        if (pv == -1) return false;
        if (load<i32>(VIS_V_REV + (<usize>pv << 2)) == 0) {
          store<i32>(VIS_V_REV + (<usize>pv << 2), 1);
          store<i32>(BFS_Q + (<usize>tail << 2), pv);
          tail++;
        }
      }
    }
  }

  // 4. Coarse Dulmage-Mendelsohn partition: H (1), V (2), S (0)
  lastUnderU = 0;
  lastUnderV = 0;
  lastOverU = 0;
  lastOverV = 0;
  let coreUCount: i32 = 0;
  let coreVCount: i32 = 0;

  simdFillI32(U_TO_CORE, nU, -1);
  simdFillI32(V_TO_CORE, nV, -1);

  for (let u: i32 = 0; u < nU; u++) {
    const f = load<i32>(VIS_U_FWD + (<usize>u << 2));
    const r = load<i32>(VIS_U_REV + (<usize>u << 2));
    if (f != 0 && r != 0) return false; // Must be disjoint
    if (f != 0) {
      store<i32>(DM_U + (<usize>u << 2), 1);
      lastUnderU++;
    } else if (r != 0) {
      store<i32>(DM_U + (<usize>u << 2), 2);
      lastOverU++;
    } else {
      store<i32>(DM_U + (<usize>u << 2), 0);
      store<i32>(U_TO_CORE + (<usize>u << 2), coreUCount);
      store<i32>(CORE_U_LIST + (<usize>coreUCount << 2), u);
      const pv = load<i32>(PAIR_U + (<usize>u << 2));
      if (pv == -1) return false;
      store<i32>(V_TO_CORE + (<usize>pv << 2), coreUCount);
      coreUCount++;
    }
  }

  for (let v: i32 = 0; v < nV; v++) {
    const f = load<i32>(VIS_V_FWD + (<usize>v << 2));
    const r = load<i32>(VIS_V_REV + (<usize>v << 2));
    if (f != 0 && r != 0) return false;
    if (f != 0) {
      store<i32>(DM_V + (<usize>v << 2), 1);
      lastUnderV++;
    } else if (r != 0) {
      store<i32>(DM_V + (<usize>v << 2), 2);
      lastOverV++;
    } else {
      store<i32>(DM_V + (<usize>v << 2), 0);
      if (load<i32>(V_TO_CORE + (<usize>v << 2)) == -1) return false;
      coreVCount++;
    }
  }

  if (coreUCount != coreVCount) return false;
  lastCorePairs = coreUCount;

  // Verify DM boundary isolation: no edge from H_U to (S_V union V_V), no edge from (S_U union H_U) to V_V
  for (let u: i32 = 0; u < nU; u++) {
    const dmu = load<i32>(DM_U + (<usize>u << 2));
    const start = load<i32>(OFF_U + (<usize>u << 2));
    const end = load<i32>(OFF_U + (<usize>(u + 1) << 2));
    for (let e: i32 = start; e < end; e++) {
      const v = load<i32>(EDGES_U + (<usize>e << 2));
      const dmv = load<i32>(DM_V + (<usize>v << 2));
      if (dmu == 1 && dmv != 1) return false;
      if (dmv == 2 && dmu != 2) return false;
    }
  }

  // 5. Fine DM Decomposition: Iterative Tarjan SCC on core matched pairs
  simdFillI32(DISC, coreUCount, -1);
  simdFillI32(LOW, coreUCount, 0);
  simdFillI32(ON_STACK, coreUCount, 0);
  simdFillI32(CORE_SCC, coreUCount, -1);

  let timer: i32 = 0;
  let tTop: i32 = 0;
  let sccCount: i32 = 0;
  let maxScc: i32 = 0;

  for (let root: i32 = 0; root < coreUCount; root++) {
    if (load<i32>(DISC + (<usize>root << 2)) != -1) continue;

    let dTop: i32 = 0;
    const uRoot = load<i32>(CORE_U_LIST + (<usize>root << 2));
    store<i32>(DISC + (<usize>root << 2), timer);
    store<i32>(LOW + (<usize>root << 2), timer);
    timer++;
    store<i32>(ON_STACK + (<usize>root << 2), 1);
    store<i32>(T_STACK + (<usize>tTop << 2), root);
    tTop++;

    store<i32>(DFS_NODE + (<usize>dTop << 2), root);
    store<i32>(DFS_EDGE + (<usize>dTop << 2), load<i32>(OFF_U + (<usize>uRoot << 2)));
    dTop++;

    while (dTop > 0) {
      const frame = dTop - 1;
      const c = load<i32>(DFS_NODE + (<usize>frame << 2));
      const u = load<i32>(CORE_U_LIST + (<usize>c << 2));
      const eIdx = load<i32>(DFS_EDGE + (<usize>frame << 2));
      const eEnd = load<i32>(OFF_U + (<usize>(u + 1) << 2));

      if (eIdx < eEnd) {
        store<i32>(DFS_EDGE + (<usize>frame << 2), eIdx + 1);
        const v = load<i32>(EDGES_U + (<usize>eIdx << 2));
        const nxt = load<i32>(V_TO_CORE + (<usize>v << 2));
        if (nxt != -1 && nxt != c) {
          const nxtDisc = load<i32>(DISC + (<usize>nxt << 2));
          if (nxtDisc == -1) {
            const uNxt = load<i32>(CORE_U_LIST + (<usize>nxt << 2));
            store<i32>(DISC + (<usize>nxt << 2), timer);
            store<i32>(LOW + (<usize>nxt << 2), timer);
            timer++;
            store<i32>(ON_STACK + (<usize>nxt << 2), 1);
            store<i32>(T_STACK + (<usize>tTop << 2), nxt);
            tTop++;

            store<i32>(DFS_NODE + (<usize>dTop << 2), nxt);
            store<i32>(DFS_EDGE + (<usize>dTop << 2), load<i32>(OFF_U + (<usize>uNxt << 2)));
            dTop++;
          } else if (load<i32>(ON_STACK + (<usize>nxt << 2)) != 0) {
            const lowC = load<i32>(LOW + (<usize>c << 2));
            if (nxtDisc < lowC) {
              store<i32>(LOW + (<usize>c << 2), nxtDisc);
            }
          }
        }
      } else {
        dTop--;
        if (dTop > 0) {
          const parent = load<i32>(DFS_NODE + (<usize>(dTop - 1) << 2));
          const lowP = load<i32>(LOW + (<usize>parent << 2));
          const lowC = load<i32>(LOW + (<usize>c << 2));
          if (lowC < lowP) {
            store<i32>(LOW + (<usize>parent << 2), lowC);
          }
        }
        if (load<i32>(LOW + (<usize>c << 2)) == load<i32>(DISC + (<usize>c << 2))) {
          let sz: i32 = 0;
          while (true) {
            tTop--;
            const w = load<i32>(T_STACK + (<usize>tTop << 2));
            store<i32>(ON_STACK + (<usize>w << 2), 0);
            store<i32>(CORE_SCC + (<usize>w << 2), sccCount);
            sz++;
            if (w == c) break;
          }
          if (sz > maxScc) maxScc = sz;
          sccCount++;
        }
      }
    }
  }

  lastSccCount = sccCount;
  lastMaxSccSize = maxScc;
  return true;
}
