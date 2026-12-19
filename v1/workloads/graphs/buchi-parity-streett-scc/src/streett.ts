import {
  MAX_V, REV_HEAD_PTR, REV_TO_PTR, HAS_SELF_LOOP_PTR, BAD_MASK_PTR, GOOD_MASK_PTR,
  numVerts, numPairs
} from "./graph";
import {
  ALLOWED_TAG_PTR, SCC_VERTS_PTR, SCC_OFFS_PTR, SCC_LENS_PTR,
  clearAllowedTags, computeSubgraphSccs
} from "./scc";

// Worklist of subgraph vertex slices (total recursive slice storage <= 8192 ints)
const WORK_VERTS_PTR: usize = memory.data(8192 * 4);
const WORK_START_PTR: usize = memory.data(1024 * 4);
const WORK_LEN_PTR: usize = memory.data(1024 * 4);

export const FAIR_STATE_PTR: usize = memory.data(512);
export const REACH_FAIR_PTR: usize = memory.data(512);
const BFS_Q_PTR: usize = memory.data(512 * 4);

export let acceptingSccCount: i32 = 0;
export let fairCoreStates: i32 = 0;
export let fairReachStates: i32 = 0;
export let pruningSteps: i32 = 0;
export let initAccepts: bool = false;

function computeBackwardAttractor(n: i32): i32 {
  let qh: i32 = 0;
  let qt: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    if (load<u8>(FAIR_STATE_PTR + <usize>i) != 0) {
      store<u8>(REACH_FAIR_PTR + <usize>i, 1);
      store<i32>(BFS_Q_PTR + <usize>(qt << 2), i);
      qt++;
    } else {
      store<u8>(REACH_FAIR_PTR + <usize>i, 0);
    }
  }
  while (qh < qt) {
    const v = load<i32>(BFS_Q_PTR + <usize>(qh << 2));
    qh++;
    const rStart = load<i32>(REV_HEAD_PTR + <usize>(v << 2));
    const rEnd = load<i32>(REV_HEAD_PTR + <usize>((v + 1) << 2));
    for (let e: i32 = rStart; e < rEnd; e++) {
      const u = load<i32>(REV_TO_PTR + <usize>(e << 2));
      if (load<u8>(REACH_FAIR_PTR + <usize>u) == 0) {
        store<u8>(REACH_FAIR_PTR + <usize>u, 1);
        store<i32>(BFS_Q_PTR + <usize>(qt << 2), u);
        qt++;
      }
    }
  }
  return qt;
}

// Solves Streett fair-cycle emptiness:
// A non-trivial SCC C is fair iff for all pairs i: (C intersect B_i != empty) => (C intersect G_i != empty).
// Otherwise prune C intersect (union of violated B_i) and recursively decompose C.
export function solveStreett(): void {
  const n = numVerts;
  const k = numPairs;
  clearAllowedTags();

  for (let i: i32 = 0; i < n; i++) {
    store<u8>(FAIR_STATE_PTR + <usize>i, 0);
    store<i32>(WORK_VERTS_PTR + <usize>(i << 2), i);
  }

  let workHead: i32 = 0;
  let workTail: i32 = 1;
  let vertCursor: i32 = n;
  store<i32>(WORK_START_PTR, 0);
  store<i32>(WORK_LEN_PTR, n);

  let tag: i32 = 1;
  acceptingSccCount = 0;
  fairCoreStates = 0;
  pruningSteps = 0;

  const pairMaskAll: u32 = k >= 32 ? 0xFFFFFFFF : ((<u32>1 << k) - 1);

  while (workHead < workTail) {
    const start = load<i32>(WORK_START_PTR + <usize>(workHead << 2));
    const len = load<i32>(WORK_LEN_PTR + <usize>(workHead << 2));
    workHead++;

    if (len <= 0) continue;
    tag++;
    for (let i: i32 = 0; i < len; i++) {
      const v = load<i32>(WORK_VERTS_PTR + <usize>((start + i) << 2));
      store<i32>(ALLOWED_TAG_PTR + <usize>(v << 2), tag);
    }

    const sccCnt = computeSubgraphSccs(WORK_VERTS_PTR, start, len, tag);
    for (let s: i32 = 0; s < sccCnt; s++) {
      const sOff = load<i32>(SCC_OFFS_PTR + <usize>(s << 2));
      const sLen = load<i32>(SCC_LENS_PTR + <usize>(s << 2));
      if (sLen == 1) {
        const onlyV = load<i32>(SCC_VERTS_PTR + <usize>(sOff << 2));
        if (load<u8>(HAS_SELF_LOOP_PTR + <usize>onlyV) == 0) continue;
      }

      let unionBad: u32 = 0;
      let unionGood: u32 = 0;
      for (let i: i32 = 0; i < sLen; i++) {
        const v = load<i32>(SCC_VERTS_PTR + <usize>((sOff + i) << 2));
        unionBad |= load<u32>(BAD_MASK_PTR + <usize>(v << 2));
        unionGood |= load<u32>(GOOD_MASK_PTR + <usize>(v << 2));
      }

      const violatedMask: u32 = (unionBad & ~unionGood) & pairMaskAll;
      if (violatedMask == 0) {
        // Fair Streett accepting SCC!
        acceptingSccCount++;
        for (let i: i32 = 0; i < sLen; i++) {
          const v = load<i32>(SCC_VERTS_PTR + <usize>((sOff + i) << 2));
          if (load<u8>(FAIR_STATE_PTR + <usize>v) == 0) {
            store<u8>(FAIR_STATE_PTR + <usize>v, 1);
            fairCoreStates++;
          }
        }
      } else {
        // Prune all vertices in C that belong to any violated B_i and push remaining vertices to worklist
        pruningSteps++;
        if (workTail < 1024 && vertCursor + sLen <= 8192) {
          const newStart = vertCursor;
          let kept: i32 = 0;
          for (let i: i32 = 0; i < sLen; i++) {
            const v = load<i32>(SCC_VERTS_PTR + <usize>((sOff + i) << 2));
            const bMask = load<u32>(BAD_MASK_PTR + <usize>(v << 2));
            if ((bMask & violatedMask) == 0) {
              store<i32>(WORK_VERTS_PTR + <usize>(vertCursor << 2), v);
              vertCursor++;
              kept++;
            }
          }
          if (kept > 0) {
            store<i32>(WORK_START_PTR + <usize>(workTail << 2), newStart);
            store<i32>(WORK_LEN_PTR + <usize>(workTail << 2), kept);
            workTail++;
          }
        }
      }
    }
  }

  fairReachStates = computeBackwardAttractor(n);
  initAccepts = n > 0 && load<u8>(REACH_FAIR_PTR) != 0;
}

// Companion Rabin acceptance check: exists pair i such that non-trivial SCC in (V \ U_i) intersects L_i.
// Here BAD_MASK holds L_i and GOOD_MASK holds U_i.
export function solveRabin(): i32 {
  const n = numVerts;
  const k = numPairs;
  clearAllowedTags();
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(FAIR_STATE_PTR + <usize>i, 0);
  }

  let rabinSccs: i32 = 0;
  let tag: i32 = 10000;

  for (let p: i32 = 0; p < k; p++) {
    const bit: u32 = <u32>1 << p;
    tag++;
    let subLen: i32 = 0;
    for (let v: i32 = 0; v < n; v++) {
      if ((load<u32>(GOOD_MASK_PTR + <usize>(v << 2)) & bit) == 0) {
        store<i32>(ALLOWED_TAG_PTR + <usize>(v << 2), tag);
        store<i32>(WORK_VERTS_PTR + <usize>(subLen << 2), v);
        subLen++;
      }
    }
    if (subLen == 0) continue;
    const sccCnt = computeSubgraphSccs(WORK_VERTS_PTR, 0, subLen, tag);
    for (let s: i32 = 0; s < sccCnt; s++) {
      const sOff = load<i32>(SCC_OFFS_PTR + <usize>(s << 2));
      const sLen = load<i32>(SCC_LENS_PTR + <usize>(s << 2));
      if (sLen == 1) {
        const onlyV = load<i32>(SCC_VERTS_PTR + <usize>(sOff << 2));
        if (load<u8>(HAS_SELF_LOOP_PTR + <usize>onlyV) == 0) continue;
      }
      let hasL = false;
      for (let i: i32 = 0; i < sLen; i++) {
        const v = load<i32>(SCC_VERTS_PTR + <usize>((sOff + i) << 2));
        if ((load<u32>(BAD_MASK_PTR + <usize>(v << 2)) & bit) != 0) {
          hasL = true;
          break;
        }
      }
      if (hasL) {
        rabinSccs++;
        for (let i: i32 = 0; i < sLen; i++) {
          const v = load<i32>(SCC_VERTS_PTR + <usize>((sOff + i) << 2));
          store<u8>(FAIR_STATE_PTR + <usize>v, 1);
        }
      }
    }
  }

  const reach = computeBackwardAttractor(n);
  return rabinSccs * 1024 + reach;
}
