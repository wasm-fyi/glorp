export const ALPHABET: i32 = 16;
export const MAX_TEXT: i32 = 1024;
export const MAX_NODES: i32 = MAX_TEXT + 4;

// Static buffers for zero-allocation idempotent execution
export const textBuf = new StaticArray<u8>(MAX_TEXT + 32);
const nextTable = new StaticArray<i32>(MAX_NODES * ALPHABET);
const nodeLen = new StaticArray<i32>(MAX_NODES);
const nodeLink = new StaticArray<i32>(MAX_NODES);
const nodeOcc = new StaticArray<i32>(MAX_NODES);
const nodeEndPos = new StaticArray<i32>(MAX_NODES);

export class EertreeResult {
  distinctCount: i32 = 0;
  totalOccurrences: i64 = 0;
  maxLen: i32 = 0;
  maxNode: i32 = 0;
  checksum: u64 = 0;
}

export function buildAndAnalyzeEertree(textLen: i32): EertreeResult {
  const totalSlots = (textLen + 4) * ALPHABET;
  memory.fill(changetype<usize>(nextTable), 0, <usize>(totalSlots * 4));
  memory.fill(changetype<usize>(nodeOcc), 0, <usize>((textLen + 4) * 4));

  // Node 0: odd root (len = -1, link = 0)
  // Node 1: even root (len = 0, link = 0)
  unchecked((nodeLen[0] = -1));
  unchecked((nodeLink[0] = 0));
  unchecked((nodeEndPos[0] = -1));

  unchecked((nodeLen[1] = 0));
  unchecked((nodeLink[1] = 0));
  unchecked((nodeEndPos[1] = -1));

  let numNodes: i32 = 2;
  let last: i32 = 1;

  for (let pos: i32 = 0; pos < textLen; pos++) {
    const ch: i32 = <i32>unchecked(textBuf[pos]);
    let cur = last;
    while (true) {
      const curLen = unchecked(nodeLen[cur]);
      const mirrorIdx = pos - 1 - curLen;
      if (mirrorIdx >= 0 && <i32>unchecked(textBuf[mirrorIdx]) == ch) {
        break;
      }
      cur = unchecked(nodeLink[cur]);
    }

    const edgeIdx = cur * ALPHABET + ch;
    let nxt = unchecked(nextTable[edgeIdx]);
    if (nxt != 0) {
      last = nxt;
      unchecked((nodeOcc[last] = nodeOcc[last] + 1));
      continue;
    }

    const created = numNodes++;
    unchecked((nextTable[edgeIdx] = created));
    const newLen = unchecked(nodeLen[cur]) + 2;
    unchecked((nodeLen[created] = newLen));
    unchecked((nodeEndPos[created] = pos));
    unchecked((nodeOcc[created] = 1));

    if (newLen == 1) {
      unchecked((nodeLink[created] = 1));
    } else {
      let f = unchecked(nodeLink[cur]);
      while (true) {
        const fLen = unchecked(nodeLen[f]);
        const mirrorIdx = pos - 1 - fLen;
        if (mirrorIdx >= 0 && <i32>unchecked(textBuf[mirrorIdx]) == ch) {
          unchecked((nodeLink[created] = nextTable[f * ALPHABET + ch]));
          break;
        }
        f = unchecked(nodeLink[f]);
      }
    }
    last = created;
  }

  // Propagate lazy frequencies in reverse creation order
  for (let v: i32 = numNodes - 1; v >= 2; v--) {
    const p = unchecked(nodeLink[v]);
    unchecked((nodeOcc[p] = nodeOcc[p] + nodeOcc[v]));
  }

  // SIMD128 reduction over nodeOcc[0..numNodes) (aligned 4-lane sum)
  let sumVec = i32x4.splat(0);
  const occPtr = changetype<usize>(nodeOcc);
  let v: i32 = 2;
  // Align first 2 lanes (indices 2, 3) scalarly, then process 4-wide SIMD from index 4
  let scalarOcc: i64 = 0;
  while (v < numNodes && (v & 3) != 0) {
    scalarOcc += <i64>unchecked(nodeOcc[v]);
    v++;
  }
  while (v + 4 <= numNodes) {
    const vec = v128.load(occPtr + <usize>(v * 4));
    sumVec = i32x4.add(sumVec, vec);
    v += 4;
  }
  while (v < numNodes) {
    scalarOcc += <i64>unchecked(nodeOcc[v]);
    v++;
  }
  const totalOcc: i64 = scalarOcc +
    <i64>i32x4.extract_lane(sumVec, 0) +
    <i64>i32x4.extract_lane(sumVec, 1) +
    <i64>i32x4.extract_lane(sumVec, 2) +
    <i64>i32x4.extract_lane(sumVec, 3);

  let maxLen: i32 = 0;
  let maxNode: i32 = 1;
  let h: u64 = 14695981039346656037;
  for (let i: i32 = 2; i < numNodes; i++) {
    const l = unchecked(nodeLen[i]);
    const o = unchecked(nodeOcc[i]);
    if (l > maxLen) {
      maxLen = l;
      maxNode = i;
    }
    h = (h ^ <u64>l) * 1099511628211;
    h = (h ^ <u64>o) * 1099511628211;
    h = (h ^ <u64>unchecked(nodeLink[i])) * 1099511628211;
  }

  const res = new EertreeResult();
  res.distinctCount = numNodes - 2;
  res.totalOccurrences = totalOcc;
  res.maxLen = maxLen;
  res.maxNode = maxNode;
  res.checksum = h;
  return res;
}

export function verifyPalindromeSimd(endPos: i32, len: i32): bool {
  if (len <= 1) return true;
  const start = endPos - len + 1;
  const basePtr = changetype<usize>(textBuf);
  let l: i32 = start;
  let r: i32 = endPos;

  // Compare 16 bytes at a time from both ends using i8x16.shuffle reverse
  while (r - l + 1 >= 32) {
    const leftVec = v128.load(basePtr + <usize>l);
    const rightRaw = v128.load(basePtr + <usize>(r - 15));
    const rightRev = i8x16.shuffle(
      rightRaw,
      rightRaw,
      15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0
    );
    const eq = i8x16.eq(leftVec, rightRev);
    if (i8x16.bitmask(eq) != 0xFFFF) {
      return false;
    }
    l += 16;
    r -= 16;
  }

  while (l < r) {
    if (unchecked(textBuf[l]) != unchecked(textBuf[r])) {
      return false;
    }
    l++;
    r--;
  }
  return true;
}

export function getNodeLen(nodeId: i32): i32 {
  return unchecked(nodeLen[nodeId]);
}

export function getNodeEndPos(nodeId: i32): i32 {
  return unchecked(nodeEndPos[nodeId]);
}
