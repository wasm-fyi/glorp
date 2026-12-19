import {
  allocI32,
  getI32,
  setI32,
  zeroI32,
} from "./arena";
import { dagN, dagInDeg, dagOutDeg, dagFwdHead, dagFwdCol, dagRevHead, dagRevCol } from "./dag";

let thOutOff: usize = 0;
let thOutLen: usize = 0;
let thOutHubs: usize = 0;

let thInOff: usize = 0;
let thInLen: usize = 0;
let thInHubs: usize = 0;

export let thTotalLabels: i32 = 0;

@inline
function pushInLabel(v: i32, hubRank: i32): void {
  const len = getI32(thInLen, v);
  const off = getI32(thInOff, v);
  setI32(thInHubs, off + len, hubRank);
  setI32(thInLen, v, len + 1);
  thTotalLabels++;
}

@inline
function pushOutLabel(u: i32, hubRank: i32): void {
  const len = getI32(thOutLen, u);
  const off = getI32(thOutOff, u);
  setI32(thOutHubs, off + len, hubRank);
  setI32(thOutLen, u, len + 1);
  thTotalLabels++;
}

@inline
export function twoHopQuery(u: i32, v: i32): bool {
  if (u == v) return true;
  const uOff = getI32(thOutOff, u);
  const uEnd = uOff + getI32(thOutLen, u);
  const vOff = getI32(thInOff, v);
  const vEnd = vOff + getI32(thInLen, v);

  let i = uOff;
  let j = vOff;
  while (i < uEnd && j < vEnd) {
    const hu = getI32(thOutHubs, i);
    const hv = getI32(thInHubs, j);
    if (hu == hv) return true;
    if (hu < hv) i++;
    else j++;
  }
  return false;
}

export function buildTwoHopIndex(): void {
  const n = dagN;
  thOutOff = allocI32(n);
  thOutLen = allocI32(n);
  thOutHubs = allocI32(n * n);

  thInOff = allocI32(n);
  thInLen = allocI32(n);
  thInHubs = allocI32(n * n);
  thTotalLabels = 0;

  for (let i: i32 = 0; i < n; i++) {
    setI32(thOutOff, i, i * n);
    setI32(thOutLen, i, 0);
    setI32(thInOff, i, i * n);
    setI32(thInLen, i, 0);
  }

  const hubOrder = allocI32(n);
  const hubScore = allocI32(n);
  const rankOf = allocI32(n);

  for (let i: i32 = 0; i < n; i++) {
    setI32(hubOrder, i, i);
    const score = (getI32(dagInDeg, i) + 1) * (getI32(dagOutDeg, i) + 1);
    setI32(hubScore, i, score);
  }

  for (let i: i32 = 1; i < n; i++) {
    const key = getI32(hubOrder, i);
    const keyScore = getI32(hubScore, key);
    let j = i - 1;
    while (j >= 0) {
      const cur = getI32(hubOrder, j);
      const curScore = getI32(hubScore, cur);
      if (curScore > keyScore || (curScore == keyScore && cur < key)) break;
      setI32(hubOrder, j + 1, cur);
      j--;
    }
    setI32(hubOrder, j + 1, key);
  }

  for (let r: i32 = 0; r < n; r++) {
    setI32(rankOf, getI32(hubOrder, r), r);
  }

  const visited = allocI32(n);
  zeroI32(visited, n);
  const queue = allocI32(n);
  let stamp: i32 = 1;

  for (let r: i32 = 0; r < n; r++) {
    const h = getI32(hubOrder, r);

    // 1. Forward pruned BFS from hub h -> populate inLabels
    stamp++;
    let qh: i32 = 0;
    let qt: i32 = 0;
    setI32(visited, h, stamp);
    setI32(queue, qt, h);
    qt++;

    while (qh < qt) {
      const u = getI32(queue, qh);
      qh++;
      if (u != h && twoHopQuery(h, u)) {
        continue;
      }
      pushInLabel(u, r);

      const fs = getI32(dagFwdHead, u);
      const fe = getI32(dagFwdHead, u + 1);
      for (let e: i32 = fs; e < fe; e++) {
        const v = getI32(dagFwdCol, e);
        if (getI32(visited, v) != stamp && getI32(rankOf, v) > r) {
          setI32(visited, v, stamp);
          setI32(queue, qt, v);
          qt++;
        }
      }
    }

    // 2. Reverse pruned BFS from hub h -> populate outLabels
    stamp++;
    qh = 0;
    qt = 0;
    setI32(visited, h, stamp);
    setI32(queue, qt, h);
    qt++;

    while (qh < qt) {
      const v = getI32(queue, qh);
      qh++;
      if (v != h && twoHopQuery(v, h)) {
        continue;
      }
      pushOutLabel(v, r);

      const rs = getI32(dagRevHead, v);
      const re = getI32(dagRevHead, v + 1);
      for (let e: i32 = rs; e < re; e++) {
        const u = getI32(dagRevCol, e);
        if (getI32(visited, u) != stamp && getI32(rankOf, u) > r) {
          setI32(visited, u, stamp);
          setI32(queue, qt, u);
          qt++;
        }
      }
    }
  }
}
