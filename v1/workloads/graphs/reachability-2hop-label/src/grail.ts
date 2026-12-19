import {
  allocI32,
  allocU64,
  allocU8,
  getI32,
  setI32,
  getU8,
  setU8,
  zeroU8,
  splitmix64,
} from "./arena";
import { dagN, dagM, dagFwdHead, dagFwdCol, dagTopoRank } from "./dag";

let grailDims: i32 = 0;
let grailMinPost: usize = 0;
let grailMaxPost: usize = 0;

@inline
export function grailMayReach(u: i32, v: i32): bool {
  if (getI32(dagTopoRank, u) > getI32(dagTopoRank, v)) {
    return false;
  }
  const n = dagN;
  for (let d: i32 = 0; d < grailDims; d++) {
    const base = d * n;
    const uMin = getI32(grailMinPost, base + u);
    const uMax = getI32(grailMaxPost, base + u);
    const vMin = getI32(grailMinPost, base + v);
    const vMax = getI32(grailMaxPost, base + v);
    if (vMin < uMin || vMax > uMax) {
      return false;
    }
  }
  return true;
}

export function buildGrailIndex(dims: i32, seed: u64): void {
  const n = dagN;
  grailDims = dims;
  grailMinPost = allocI32(dims * n);
  grailMaxPost = allocI32(dims * n);

  const rngPtr = allocU64(1);
  store<u64>(rngPtr, seed);

  const rootOrder = allocI32(n);
  const visited = allocU8(n);
  const stackNode = allocI32(n);
  const stackEdge = allocI32(n);
  const stackEnd = allocI32(n);
  const nbrShuffle = allocI32(dagM + n);

  for (let d: i32 = 0; d < dims; d++) {
    for (let i: i32 = 0; i < n; i++) {
      setI32(rootOrder, i, i);
    }
    for (let i: i32 = n - 1; i > 0; i--) {
      const j = <i32>(splitmix64(rngPtr) % (<u64>(i + 1)));
      const t = getI32(rootOrder, i);
      setI32(rootOrder, i, getI32(rootOrder, j));
      setI32(rootOrder, j, t);
    }

    for (let u: i32 = 0; u < n; u++) {
      const fs = getI32(dagFwdHead, u);
      const fe = getI32(dagFwdHead, u + 1);
      for (let e: i32 = fs; e < fe; e++) {
        setI32(nbrShuffle, e, getI32(dagFwdCol, e));
      }
      const len = fe - fs;
      for (let i: i32 = len - 1; i > 0; i--) {
        const j = <i32>(splitmix64(rngPtr) % (<u64>(i + 1)));
        const t = getI32(nbrShuffle, fs + i);
        setI32(nbrShuffle, fs + i, getI32(nbrShuffle, fs + j));
        setI32(nbrShuffle, fs + j, t);
      }
    }

    zeroU8(visited, n);
    let postTimer: i32 = 1;
    const base = d * n;

    for (let rIdx: i32 = 0; rIdx < n; rIdx++) {
      const root = getI32(rootOrder, rIdx);
      if (getU8(visited, root) != 0) continue;

      let sp: i32 = 0;
      setU8(visited, root, 1);
      setI32(stackNode, 0, root);
      setI32(stackEdge, 0, getI32(dagFwdHead, root));
      setI32(stackEnd, 0, getI32(dagFwdHead, root + 1));

      while (sp >= 0) {
        const u = getI32(stackNode, sp);
        const curE = getI32(stackEdge, sp);
        const endE = getI32(stackEnd, sp);
        if (curE < endE) {
          setI32(stackEdge, sp, curE + 1);
          const v = getI32(nbrShuffle, curE);
          if (getU8(visited, v) == 0) {
            setU8(visited, v, 1);
            sp++;
            setI32(stackNode, sp, v);
            setI32(stackEdge, sp, getI32(dagFwdHead, v));
            setI32(stackEnd, sp, getI32(dagFwdHead, v + 1));
          }
        } else {
          let mn = postTimer;
          const fs = getI32(dagFwdHead, u);
          const fe = getI32(dagFwdHead, u + 1);
          for (let e: i32 = fs; e < fe; e++) {
            const v = getI32(dagFwdCol, e);
            const vMin = getI32(grailMinPost, base + v);
            if (vMin < mn) mn = vMin;
          }
          setI32(grailMinPost, base + u, mn);
          setI32(grailMaxPost, base + u, postTimer);
          postTimer++;
          sp--;
        }
      }
    }
  }
}
