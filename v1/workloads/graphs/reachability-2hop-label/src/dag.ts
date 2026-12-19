import {
  allocI32,
  allocU64,
  getI32,
  setI32,
  getU64,
  setU64,
  zeroI32,
  zeroU64,
  splitmix64,
} from "./arena";

export let dagN: i32 = 0;
export let dagM: i32 = 0;
export let dagFwdHead: usize = 0;
export let dagFwdCol: usize = 0;
export let dagRevHead: usize = 0;
export let dagRevCol: usize = 0;
export let dagInDeg: usize = 0;
export let dagOutDeg: usize = 0;
export let dagTopoRank: usize = 0;
export let dagTopoOrder: usize = 0;
export let dagTcStride: i32 = 0;
export let dagTcBits: usize = 0;

@inline
export function exactReachable(u: i32, v: i32): bool {
  const wordIdx = u * dagTcStride + (v >> 6);
  const mask: u64 = (<u64>1) << (v & 63);
  return (getU64(dagTcBits, wordIdx) & mask) != 0;
}

export function buildDag(n: i32, maxOutDeg: i32, seed: u64): void {
  const rngPtr = allocU64(1);
  store<u64>(rngPtr, seed);

  const perm = allocI32(n);
  for (let i: i32 = 0; i < n; i++) {
    setI32(perm, i, i);
  }
  for (let i: i32 = n - 1; i > 0; i--) {
    const j = <i32>(splitmix64(rngPtr) % (<u64>(i + 1)));
    const tmp = getI32(perm, i);
    setI32(perm, i, getI32(perm, j));
    setI32(perm, j, tmp);
  }

  const maxEdges = n * maxOutDeg;
  const edgeU = allocI32(maxEdges);
  const edgeV = allocI32(maxEdges);
  const used = allocI32(n);
  zeroI32(used, n);

  let m: i32 = 0;
  for (let rankU: i32 = 0; rankU < n - 1; rankU++) {
    const u = getI32(perm, rankU);
    const remain = n - 1 - rankU;
    let deg = 1 + <i32>(splitmix64(rngPtr) % (<u64>maxOutDeg));
    if (deg > remain) deg = remain;

    const stamp = rankU + 1;
    for (let d: i32 = 0; d < deg; d++) {
      let rankV: i32;
      if (d == 0) {
        rankV = rankU + 1 + <i32>(splitmix64(rngPtr) % (<u64>(remain < 4 ? remain : 4)));
      } else {
        rankV = rankU + 1 + <i32>(splitmix64(rngPtr) % (<u64>remain));
      }
      const v = getI32(perm, rankV);
      if (getI32(used, v) != stamp) {
        setI32(used, v, stamp);
        setI32(edgeU, m, u);
        setI32(edgeV, m, v);
        m++;
      }
    }
  }

  dagN = n;
  dagM = m;
  dagFwdHead = allocI32(n + 1);
  dagFwdCol = allocI32(m);
  dagRevHead = allocI32(n + 1);
  dagRevCol = allocI32(m);
  dagInDeg = allocI32(n);
  dagOutDeg = allocI32(n);
  dagTopoRank = allocI32(n);
  dagTopoOrder = allocI32(n);
  dagTcStride = (n + 63) >> 6;
  dagTcBits = allocU64(n * dagTcStride);

  zeroI32(dagInDeg, n);
  zeroI32(dagOutDeg, n);

  for (let i: i32 = 0; i < m; i++) {
    const u = getI32(edgeU, i);
    const v = getI32(edgeV, i);
    setI32(dagOutDeg, u, getI32(dagOutDeg, u) + 1);
    setI32(dagInDeg, v, getI32(dagInDeg, v) + 1);
  }

  let fSum: i32 = 0;
  let rSum: i32 = 0;
  const fCur = allocI32(n);
  const rCur = allocI32(n);
  for (let i: i32 = 0; i < n; i++) {
    setI32(dagFwdHead, i, fSum);
    setI32(fCur, i, fSum);
    fSum += getI32(dagOutDeg, i);

    setI32(dagRevHead, i, rSum);
    setI32(rCur, i, rSum);
    rSum += getI32(dagInDeg, i);
  }
  setI32(dagFwdHead, n, fSum);
  setI32(dagRevHead, n, rSum);

  for (let i: i32 = 0; i < m; i++) {
    const u = getI32(edgeU, i);
    const v = getI32(edgeV, i);
    const fp = getI32(fCur, u);
    setI32(dagFwdCol, fp, v);
    setI32(fCur, u, fp + 1);

    const rp = getI32(rCur, v);
    setI32(dagRevCol, rp, u);
    setI32(rCur, v, rp + 1);
  }

  // Kahn topological sort & rank
  const remIn = allocI32(n);
  const queue = allocI32(n);
  let qh: i32 = 0;
  let qt: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    const deg = getI32(dagInDeg, i);
    setI32(remIn, i, deg);
    if (deg == 0) {
      setI32(queue, qt, i);
      qt++;
    }
  }

  let tIdx: i32 = 0;
  while (qh < qt) {
    const u = getI32(queue, qh);
    qh++;
    setI32(dagTopoOrder, tIdx, u);
    setI32(dagTopoRank, u, tIdx);
    tIdx++;

    const fs = getI32(dagFwdHead, u);
    const fe = getI32(dagFwdHead, u + 1);
    for (let e: i32 = fs; e < fe; e++) {
      const v = getI32(dagFwdCol, e);
      const d = getI32(remIn, v) - 1;
      setI32(remIn, v, d);
      if (d == 0) {
        setI32(queue, qt, v);
        qt++;
      }
    }
  }

  // Exact bitset transitive closure via reverse topological order DP
  const stride = dagTcStride;
  zeroU64(dagTcBits, n * stride);
  for (let k: i32 = n - 1; k >= 0; k--) {
    const u = getI32(dagTopoOrder, k);
    const uOff = u * stride;
    setU64(dagTcBits, uOff + (u >> 6), getU64(dagTcBits, uOff + (u >> 6)) | ((<u64>1) << (u & 63)));

    const fs = getI32(dagFwdHead, u);
    const fe = getI32(dagFwdHead, u + 1);
    for (let e: i32 = fs; e < fe; e++) {
      const v = getI32(dagFwdCol, e);
      const vOff = v * stride;
      for (let w: i32 = 0; w < stride; w++) {
        setU64(dagTcBits, uOff + w, getU64(dagTcBits, uOff + w) | getU64(dagTcBits, vOff + w));
      }
    }
  }
}
