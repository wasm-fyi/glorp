import {
  NUM_RECTS,
  MAX_NODES,
  MAX_CANON_RECS,
  MAX_DEPTH,
  LEAF_CAP,
  COORD_MAX,
} from "./types";
import { simdStab4, simdWindowOverlap4, simdScoreRectTag } from "./simd_ops";

// Base rectangle geometry
export const RECT_X0 = memory.data(NUM_RECTS * 4);
export const RECT_Y0 = memory.data(NUM_RECTS * 4);
export const RECT_X1 = memory.data(NUM_RECTS * 4);
export const RECT_Y1 = memory.data(NUM_RECTS * 4);
export const RECT_TAGS = memory.data(NUM_RECTS * 16);
export const QUERY_PERM = memory.data(16);
export const QUERY_WT = memory.data(16);

// Packed canonical/leaf rectangle slices aligned for 4-wide SIMD scans (SoA)
const PACK_X0 = memory.data(MAX_CANON_RECS * 4);
const PACK_Y0 = memory.data(MAX_CANON_RECS * 4);
const PACK_X1 = memory.data(MAX_CANON_RECS * 4);
const PACK_Y1 = memory.data(MAX_CANON_RECS * 4);
const PACK_ID = memory.data(MAX_CANON_RECS * 4);

// Tree node metadata (SoA)
const NODE_AXIS = memory.data(MAX_NODES);        // 0 = X split, 1 = Y split
const NODE_SPLIT = memory.data(MAX_NODES * 4);   // i32 split coordinate
const NODE_LEFT = memory.data(MAX_NODES * 4);    // i32 child index or -1
const NODE_RIGHT = memory.data(MAX_NODES * 4);   // i32 child index or -1
const NODE_START = memory.data(MAX_NODES * 4);   // start offset in PACK_*
const NODE_LEN = memory.data(MAX_NODES * 4);     // number of rects in node's list

// Scratch workspace for recursive build & epoch deduplication
const SCRATCH_IDS = memory.data(MAX_CANON_RECS * 4);
const MEDIAN_BUF = memory.data(NUM_RECTS * 2 * 4);
const VISITED_EPOCH = memory.data(NUM_RECTS * 4);

export let nodeCount: i32 = 0;
export let packCount: i32 = 0;
let curEpoch: i32 = 0;
let rngState: u64 = 0;

@inline
function nextRng(): u64 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

export function resetAndGenerateRects(): void {
  rngState = 0x4B445F5345475F31;
  nodeCount = 0;
  packCount = 0;
  curEpoch = 0;
  memory.fill(VISITED_EPOCH, 0, <usize>NUM_RECTS * 4);

  for (let i: i32 = 0; i < 16; i++) {
    store<u8>(QUERY_PERM + <usize>i, <u8>((i * 5 + 3) & 15));
    store<i8>(QUERY_WT + <usize>i, <i8>(((i * 7 + 1) % 61) + 1));
  }

  for (let i: i32 = 0; i < NUM_RECTS; i++) {
    const r1 = nextRng();
    const r2 = nextRng();
    const x0: i32 = <i32>(r1 % <u64>(COORD_MAX - 100));
    const y0: i32 = <i32>((r1 >> 20) % <u64>(COORD_MAX - 100));

    let w: i32;
    let h: i32;
    if ((i % 13) == 0) {
      // Wide horizontal or vertical slab-spanning rectangle
      w = <i32>(r2 % 24000) + 4000;
      h = <i32>((r2 >> 16) % 2400) + 50;
    } else if ((i % 17) == 0) {
      w = <i32>(r2 % 2400) + 50;
      h = <i32>((r2 >> 16) % 24000) + 4000;
    } else {
      w = <i32>(r2 % 3500) + 40;
      h = <i32>((r2 >> 16) % 3500) + 40;
    }
    let x1 = x0 + w;
    let y1 = y0 + h;
    if (x1 > COORD_MAX) x1 = COORD_MAX;
    if (y1 > COORD_MAX) y1 = COORD_MAX;

    const off = <usize>i * 4;
    store<i32>(RECT_X0 + off, x0);
    store<i32>(RECT_Y0 + off, y0);
    store<i32>(RECT_X1 + off, x1);
    store<i32>(RECT_Y1 + off, y1);

    const tagBase = RECT_TAGS + <usize>i * 16;
    for (let j: i32 = 0; j < 16; j++) {
      store<i8>(tagBase + <usize>j, <i8>(((<i32>(nextRng() >> 8)) & 0x7F) - 64));
    }
  }
}

function sortI32(ptr: usize, n: i32): void {
  for (let i: i32 = 1; i < n; i++) {
    const key = load<i32>(ptr + <usize>i * 4);
    let j = i - 1;
    while (j >= 0 && load<i32>(ptr + <usize>j * 4) > key) {
      store<i32>(ptr + <usize>(j + 1) * 4, load<i32>(ptr + <usize>j * 4));
      j--;
    }
    store<i32>(ptr + <usize>(j + 1) * 4, key);
  }
}

function emitPackEntry(rectId: i32): void {
  if (packCount >= MAX_CANON_RECS) return;
  const srcOff = <usize>rectId * 4;
  const dstOff = <usize>packCount * 4;
  store<i32>(PACK_X0 + dstOff, load<i32>(RECT_X0 + srcOff));
  store<i32>(PACK_Y0 + dstOff, load<i32>(RECT_Y0 + srcOff));
  store<i32>(PACK_X1 + dstOff, load<i32>(RECT_X1 + srcOff));
  store<i32>(PACK_Y1 + dstOff, load<i32>(RECT_Y1 + srcOff));
  store<i32>(PACK_ID + dstOff, rectId);
  packCount++;
}

function buildNode(
  scratchBase: i32,
  count: i32,
  slabX0: i32,
  slabY0: i32,
  slabX1: i32,
  slabY1: i32,
  depth: i32
): i32 {
  if (count <= 0 || nodeCount >= MAX_NODES) return -1;

  const nid = nodeCount++;
  const axis: i32 = depth & 1;
  store<u8>(NODE_AXIS + <usize>nid, <u8>axis);
  store<i32>(NODE_LEFT + <usize>nid * 4, -1);
  store<i32>(NODE_RIGHT + <usize>nid * 4, -1);

  const slabLo = axis == 0 ? slabX0 : slabY0;
  const slabHi = axis == 0 ? slabX1 : slabY1;

  // Leaf cutoff
  if (count <= LEAF_CAP || depth >= MAX_DEPTH || slabHi - slabLo <= 2) {
    // Pad packCount to 4-element boundary for aligned-stride SIMD scanning
    const alignedStart = (packCount + 3) & ~3;
    packCount = alignedStart;
    store<i32>(NODE_START + <usize>nid * 4, alignedStart);
    store<i32>(NODE_LEN + <usize>nid * 4, count);
    store<i32>(NODE_SPLIT + <usize>nid * 4, slabLo);
    for (let i: i32 = 0; i < count; i++) {
      emitPackEntry(load<i32>(SCRATCH_IDS + <usize>(scratchBase + i) * 4));
    }
    return nid;
  }

  // Partition into canonical slab-spanning rects vs remaining rects
  const canonStart = (packCount + 3) & ~3;
  packCount = canonStart;
  let canonLen: i32 = 0;
  let remCount: i32 = 0;
  const remBase = scratchBase + count;

  for (let i: i32 = 0; i < count; i++) {
    const rid = load<i32>(SCRATCH_IDS + <usize>(scratchBase + i) * 4);
    const off = <usize>rid * 4;
    const rLo = axis == 0 ? load<i32>(RECT_X0 + off) : load<i32>(RECT_Y0 + off);
    const rHi = axis == 0 ? load<i32>(RECT_X1 + off) : load<i32>(RECT_Y1 + off);
    if (rLo <= slabLo && rHi >= slabHi) {
      emitPackEntry(rid);
      canonLen++;
    } else {
      if (remBase + remCount < MAX_CANON_RECS) {
        store<i32>(SCRATCH_IDS + <usize>(remBase + remCount) * 4, rid);
        remCount++;
      }
    }
  }

  store<i32>(NODE_START + <usize>nid * 4, canonStart);
  store<i32>(NODE_LEN + <usize>nid * 4, canonLen);

  if (remCount == 0) {
    store<i32>(NODE_SPLIT + <usize>nid * 4, (slabLo + slabHi) >> 1);
    return nid;
  }

  // Choose median split coordinate from remaining endpoints inside (slabLo, slabHi)
  let epCount: i32 = 0;
  for (let i: i32 = 0; i < remCount && epCount < NUM_RECTS * 2 - 2; i++) {
    const rid = load<i32>(SCRATCH_IDS + <usize>(remBase + i) * 4);
    const off = <usize>rid * 4;
    const rLo = axis == 0 ? load<i32>(RECT_X0 + off) : load<i32>(RECT_Y0 + off);
    const rHi = axis == 0 ? load<i32>(RECT_X1 + off) : load<i32>(RECT_Y1 + off);
    if (rLo > slabLo && rLo < slabHi) {
      store<i32>(MEDIAN_BUF + <usize>epCount * 4, rLo);
      epCount++;
    }
    if (rHi > slabLo && rHi < slabHi) {
      store<i32>(MEDIAN_BUF + <usize>epCount * 4, rHi);
      epCount++;
    }
  }

  let splitVal: i32 = (slabLo + slabHi) >> 1;
  if (epCount > 0) {
    if (epCount <= 256) {
      sortI32(MEDIAN_BUF, epCount);
      splitVal = load<i32>(MEDIAN_BUF + <usize>(epCount >> 1) * 4);
    } else {
      // Sampled 64-element median for fast O(1) pivot selection
      const step = epCount / 64;
      for (let k: i32 = 0; k < 64; k++) {
        store<i32>(
          MEDIAN_BUF + <usize>k * 4,
          load<i32>(MEDIAN_BUF + <usize>(k * step) * 4)
        );
      }
      sortI32(MEDIAN_BUF, 64);
      splitVal = load<i32>(MEDIAN_BUF + 32 * 4);
    }
    if (splitVal <= slabLo) splitVal = slabLo + 1;
    if (splitVal >= slabHi) splitVal = slabHi - 1;
  }
  store<i32>(NODE_SPLIT + <usize>nid * 4, splitVal);

  // Left child covers [slabLo, splitVal - 1] (points < splitVal),
  // Right child covers [splitVal, slabHi] (points >= splitVal)
  const leftBase = remBase + remCount;
  let leftCount: i32 = 0;
  for (let i: i32 = 0; i < remCount; i++) {
    const rid = load<i32>(SCRATCH_IDS + <usize>(remBase + i) * 4);
    const off = <usize>rid * 4;
    const rLo = axis == 0 ? load<i32>(RECT_X0 + off) : load<i32>(RECT_Y0 + off);
    if (rLo < splitVal && leftBase + leftCount < MAX_CANON_RECS) {
      store<i32>(SCRATCH_IDS + <usize>(leftBase + leftCount) * 4, rid);
      leftCount++;
    }
  }
  const leftId =
    axis == 0
      ? buildNode(leftBase, leftCount, slabX0, slabY0, splitVal - 1, slabY1, depth + 1)
      : buildNode(leftBase, leftCount, slabX0, slabY0, slabX1, splitVal - 1, depth + 1);
  store<i32>(NODE_LEFT + <usize>nid * 4, leftId);

  const rightBase = remBase + remCount;
  let rightCount: i32 = 0;
  for (let i: i32 = 0; i < remCount; i++) {
    const rid = load<i32>(SCRATCH_IDS + <usize>(remBase + i) * 4);
    const off = <usize>rid * 4;
    const rHi = axis == 0 ? load<i32>(RECT_X1 + off) : load<i32>(RECT_Y1 + off);
    if (rHi >= splitVal && rightBase + rightCount < MAX_CANON_RECS) {
      store<i32>(SCRATCH_IDS + <usize>(rightBase + rightCount) * 4, rid);
      rightCount++;
    }
  }
  const rightId =
    axis == 0
      ? buildNode(rightBase, rightCount, splitVal, slabY0, slabX1, slabY1, depth + 1)
      : buildNode(rightBase, rightCount, slabX0, splitVal, slabX1, slabY1, depth + 1);
  store<i32>(NODE_RIGHT + <usize>nid * 4, rightId);

  return nid;
}

export function buildKdSegmentTree(): i32 {
  for (let i: i32 = 0; i < NUM_RECTS; i++) {
    store<i32>(SCRATCH_IDS + <usize>i * 4, i);
  }
  return buildNode(0, NUM_RECTS, 0, 0, COORD_MAX, COORD_MAX, 0);
}

export function queryPointStab(root: i32, qx: i32, qy: i32): u64 {
  let nid = root;
  let count: u64 = 0;
  let xorId: u64 = 0;
  let scoreSum: i64 = 0;

  while (nid >= 0) {
    const start = load<i32>(NODE_START + <usize>nid * 4);
    const len = load<i32>(NODE_LEN + <usize>nid * 4);
    let i: i32 = 0;
    while (i + 4 <= len) {
      const idx = start + i;
      const off = <usize>idx * 4;
      const mask = simdStab4(
        PACK_X0 + off,
        PACK_Y0 + off,
        PACK_X1 + off,
        PACK_Y1 + off,
        qx,
        qy
      );
      if (mask != 0) {
        for (let k: i32 = 0; k < 4; k++) {
          if ((mask & (1 << k)) != 0) {
            const rid = load<i32>(PACK_ID + <usize>(idx + k) * 4);
            count++;
            xorId ^= <u64>(rid + 1) * 0x9e3779b97f4a7c15;
            scoreSum += <i64>simdScoreRectTag(RECT_TAGS + <usize>rid * 16, QUERY_PERM, QUERY_WT);
          }
        }
      }
      i += 4;
    }
    while (i < len) {
      const idx = start + i;
      const off = <usize>idx * 4;
      const x0 = load<i32>(PACK_X0 + off);
      const y0 = load<i32>(PACK_Y0 + off);
      const x1 = load<i32>(PACK_X1 + off);
      const y1 = load<i32>(PACK_Y1 + off);
      if (x0 <= qx && qx <= x1 && y0 <= qy && qy <= y1) {
        const rid = load<i32>(PACK_ID + off);
        count++;
        xorId ^= <u64>(rid + 1) * 0x9e3779b97f4a7c15;
        scoreSum += <i64>simdScoreRectTag(RECT_TAGS + <usize>rid * 16, QUERY_PERM, QUERY_WT);
      }
      i++;
    }

    const axis = load<u8>(NODE_AXIS + <usize>nid);
    const splitVal = load<i32>(NODE_SPLIT + <usize>nid * 4);
    const qCoord = axis == 0 ? qx : qy;
    nid =
      qCoord < splitVal
        ? load<i32>(NODE_LEFT + <usize>nid * 4)
        : load<i32>(NODE_RIGHT + <usize>nid * 4);
  }

  return (count << 40) ^ xorId ^ (<u64>scoreSum * 0x100000001b3);
}

function walkWindow(
  nid: i32,
  wx0: i32,
  wy0: i32,
  wx1: i32,
  wy1: i32,
  epoch: i32
): u64 {
  if (nid < 0) return 0;

  let hitCount: u64 = 0;
  let xorId: u64 = 0;

  const start = load<i32>(NODE_START + <usize>nid * 4);
  const len = load<i32>(NODE_LEN + <usize>nid * 4);
  let i: i32 = 0;
  while (i + 4 <= len) {
    const idx = start + i;
    const off = <usize>idx * 4;
    const mask = simdWindowOverlap4(
      PACK_X0 + off,
      PACK_Y0 + off,
      PACK_X1 + off,
      PACK_Y1 + off,
      wx0,
      wy0,
      wx1,
      wy1
    );
    if (mask != 0) {
      for (let k: i32 = 0; k < 4; k++) {
        if ((mask & (1 << k)) != 0) {
          const rid = load<i32>(PACK_ID + <usize>(idx + k) * 4);
          if (load<i32>(VISITED_EPOCH + <usize>rid * 4) != epoch) {
            store<i32>(VISITED_EPOCH + <usize>rid * 4, epoch);
            hitCount++;
            xorId ^= <u64>(rid + 1) * 0x9e3779b97f4a7c15;
          }
        }
      }
    }
    i += 4;
  }
  while (i < len) {
    const idx = start + i;
    const off = <usize>idx * 4;
    const x0 = load<i32>(PACK_X0 + off);
    const y0 = load<i32>(PACK_Y0 + off);
    const x1 = load<i32>(PACK_X1 + off);
    const y1 = load<i32>(PACK_Y1 + off);
    if (x0 <= wx1 && x1 >= wx0 && y0 <= wy1 && y1 >= wy0) {
      const rid = load<i32>(PACK_ID + off);
      if (load<i32>(VISITED_EPOCH + <usize>rid * 4) != epoch) {
        store<i32>(VISITED_EPOCH + <usize>rid * 4, epoch);
        hitCount++;
        xorId ^= <u64>(rid + 1) * 0x9e3779b97f4a7c15;
      }
    }
    i++;
  }

  const axis = load<u8>(NODE_AXIS + <usize>nid);
  const splitVal = load<i32>(NODE_SPLIT + <usize>nid * 4);
  const wLo = axis == 0 ? wx0 : wy0;
  const wHi = axis == 0 ? wx1 : wy1;

  let res = (hitCount << 40) ^ xorId;
  if (wLo < splitVal) {
    const leftId = load<i32>(NODE_LEFT + <usize>nid * 4);
    if (leftId >= 0) {
      res += walkWindow(leftId, wx0, wy0, wx1, wy1, epoch);
    }
  }
  if (wHi >= splitVal) {
    const rightId = load<i32>(NODE_RIGHT + <usize>nid * 4);
    if (rightId >= 0) {
      res += walkWindow(rightId, wx0, wy0, wx1, wy1, epoch);
    }
  }
  return res;
}

export function queryWindowIntersect(
  root: i32,
  wx0: i32,
  wy0: i32,
  wx1: i32,
  wy1: i32
): u64 {
  curEpoch++;
  return walkWindow(root, wx0, wy0, wx1, wy1, curEpoch);
}

export function brutePointStabHash(qx: i32, qy: i32): u64 {
  let count: u64 = 0;
  let xorId: u64 = 0;
  let scoreSum: i64 = 0;
  for (let i: i32 = 0; i < NUM_RECTS; i++) {
    const off = <usize>i * 4;
    const x0 = load<i32>(RECT_X0 + off);
    const y0 = load<i32>(RECT_Y0 + off);
    const x1 = load<i32>(RECT_X1 + off);
    const y1 = load<i32>(RECT_Y1 + off);
    if (x0 <= qx && qx <= x1 && y0 <= qy && qy <= y1) {
      count++;
      xorId ^= <u64>(i + 1) * 0x9e3779b97f4a7c15;
      scoreSum += <i64>simdScoreRectTag(RECT_TAGS + <usize>i * 16, QUERY_PERM, QUERY_WT);
    }
  }
  return (count << 40) ^ xorId ^ (<u64>scoreSum * 0x100000001b3);
}
