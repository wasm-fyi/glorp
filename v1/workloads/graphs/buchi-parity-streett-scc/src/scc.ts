import { MAX_V, HEAD_PTR, TO_PTR, numVerts } from "./graph";

// Iterative Tarjan SCC state in static memory
export const ALLOWED_TAG_PTR: usize = memory.data(512 * 4);
const TIN_PTR: usize = memory.data(512 * 4);
const LOW_PTR: usize = memory.data(512 * 4);
const ON_STACK_PTR: usize = memory.data(512);
const TARJAN_STK_PTR: usize = memory.data(512 * 4);

// Explicit DFS call stack (vertex, current edge index)
const DFS_V_PTR: usize = memory.data(512 * 4);
const DFS_E_PTR: usize = memory.data(512 * 4);

// Output SCC vertex slices: SCC_VERTS stores flattened SCC vertices; SCC_OFFS/SCC_LENS store each SCC slice
export const SCC_VERTS_PTR: usize = memory.data(512 * 4);
export const SCC_OFFS_PTR: usize = memory.data(512 * 4);
export const SCC_LENS_PTR: usize = memory.data(512 * 4);

export let numSccs: i32 = 0;

export function clearAllowedTags(): void {
  for (let i: i32 = 0; i < MAX_V; i++) {
    store<i32>(ALLOWED_TAG_PTR + <usize>(i << 2), 0);
  }
}

// Runs iterative Tarjan SCC on the subset of vertices `subVerts[0..subLen)` that have `ALLOWED_TAG == tag`.
export function computeSubgraphSccs(subVertsPtr: usize, subStart: i32, subLen: i32, tag: i32): i32 {
  for (let i: i32 = 0; i < subLen; i++) {
    const v = load<i32>(subVertsPtr + <usize>((subStart + i) << 2));
    store<i32>(TIN_PTR + <usize>(v << 2), 0);
    store<i32>(LOW_PTR + <usize>(v << 2), 0);
    store<u8>(ON_STACK_PTR + <usize>v, 0);
  }

  let timer: i32 = 0;
  let tStkTop: i32 = 0;
  let dStkTop: i32 = 0;
  let outVertCount: i32 = 0;
  numSccs = 0;

  for (let i: i32 = 0; i < subLen; i++) {
    const root = load<i32>(subVertsPtr + <usize>((subStart + i) << 2));
    if (load<i32>(TIN_PTR + <usize>(root << 2)) != 0) continue;

    timer++;
    store<i32>(TIN_PTR + <usize>(root << 2), timer);
    store<i32>(LOW_PTR + <usize>(root << 2), timer);
    store<i32>(TARJAN_STK_PTR + <usize>(tStkTop << 2), root);
    tStkTop++;
    store<u8>(ON_STACK_PTR + <usize>root, 1);

    store<i32>(DFS_V_PTR + <usize>(dStkTop << 2), root);
    store<i32>(DFS_E_PTR + <usize>(dStkTop << 2), load<i32>(HEAD_PTR + <usize>(root << 2)));
    dStkTop++;

    while (dStkTop > 0) {
      const top = dStkTop - 1;
      const u = load<i32>(DFS_V_PTR + <usize>(top << 2));
      const eIdx = load<i32>(DFS_E_PTR + <usize>(top << 2));
      const eEnd = load<i32>(HEAD_PTR + <usize>((u + 1) << 2));

      if (eIdx < eEnd) {
        store<i32>(DFS_E_PTR + <usize>(top << 2), eIdx + 1);
        const w = load<i32>(TO_PTR + <usize>(eIdx << 2));
        if (load<i32>(ALLOWED_TAG_PTR + <usize>(w << 2)) != tag) continue;

        const wTin = load<i32>(TIN_PTR + <usize>(w << 2));
        if (wTin == 0) {
          timer++;
          store<i32>(TIN_PTR + <usize>(w << 2), timer);
          store<i32>(LOW_PTR + <usize>(w << 2), timer);
          store<i32>(TARJAN_STK_PTR + <usize>(tStkTop << 2), w);
          tStkTop++;
          store<u8>(ON_STACK_PTR + <usize>w, 1);

          store<i32>(DFS_V_PTR + <usize>(dStkTop << 2), w);
          store<i32>(DFS_E_PTR + <usize>(dStkTop << 2), load<i32>(HEAD_PTR + <usize>(w << 2)));
          dStkTop++;
        } else if (load<u8>(ON_STACK_PTR + <usize>w) != 0) {
          const uLow = load<i32>(LOW_PTR + <usize>(u << 2));
          if (wTin < uLow) {
            store<i32>(LOW_PTR + <usize>(u << 2), wTin);
          }
        }
      } else {
        dStkTop--;
        const uLow = load<i32>(LOW_PTR + <usize>(u << 2));
        const uTin = load<i32>(TIN_PTR + <usize>(u << 2));

        if (dStkTop > 0) {
          const p = load<i32>(DFS_V_PTR + <usize>((dStkTop - 1) << 2));
          const pLow = load<i32>(LOW_PTR + <usize>(p << 2));
          if (uLow < pLow) {
            store<i32>(LOW_PTR + <usize>(p << 2), uLow);
          }
        }

        if (uLow == uTin) {
          const sccStart = outVertCount;
          let sccLen: i32 = 0;
          while (tStkTop > 0) {
            tStkTop--;
            const w = load<i32>(TARJAN_STK_PTR + <usize>(tStkTop << 2));
            store<u8>(ON_STACK_PTR + <usize>w, 0);
            store<i32>(SCC_VERTS_PTR + <usize>(outVertCount << 2), w);
            outVertCount++;
            sccLen++;
            if (w == u) break;
          }
          store<i32>(SCC_OFFS_PTR + <usize>(numSccs << 2), sccStart);
          store<i32>(SCC_LENS_PTR + <usize>(numSccs << 2), sccLen);
          numSccs++;
        }
      }
    }
  }
  return numSccs;
}
