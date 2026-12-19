import { MAX_OBS_POINTS, OBS_X, OBS_Y, OBS_Z } from "./pointcloud";

// Flat KD-tree node arrays (one node per point in median-split KD-tree)
const TREE_PERM: usize = memory.data(MAX_OBS_POINTS * 4);
const NODE_POINT: usize = memory.data(MAX_OBS_POINTS * 4);
const NODE_AXIS: usize = memory.data(MAX_OBS_POINTS);
const NODE_LEFT: usize = memory.data(MAX_OBS_POINTS * 4);
const NODE_RIGHT: usize = memory.data(MAX_OBS_POINTS * 4);
const NODE_SPLIT: usize = memory.data(MAX_OBS_POINTS * 4);

// Explicit build stack and radius-search traversal stack
const BUILD_LO: usize = memory.data(MAX_OBS_POINTS * 4);
const BUILD_HI: usize = memory.data(MAX_OBS_POINTS * 4);
const BUILD_PARENT: usize = memory.data(MAX_OBS_POINTS * 4);
const BUILD_SIDE: usize = memory.data(MAX_OBS_POINTS);

const SEARCH_STACK: usize = memory.data(256 * 4);

export const QUERY_NEIGHBORS: usize = memory.data(MAX_OBS_POINTS * 4);

@inline
function getCoord(ptIdx: i32, axis: i32): f32 {
  const off = <usize>ptIdx << 2;
  if (axis == 0) return load<f32>(OBS_X + off);
  if (axis == 1) return load<f32>(OBS_Y + off);
  return load<f32>(OBS_Z + off);
}

@inline
function swapPerm(a: i32, b: i32): void {
  const oa = <usize>a << 2;
  const ob = <usize>b << 2;
  const va = load<i32>(TREE_PERM + oa);
  store<i32>(TREE_PERM + oa, load<i32>(TREE_PERM + ob));
  store<i32>(TREE_PERM + ob, va);
}

function quickselect(lo: i32, hi: i32, k: i32, axis: i32): void {
  let l = lo;
  let r = hi;
  while (l < r) {
    const mid = l + ((r - l) >> 1);
    swapPerm(mid, r);
    const pivot = getCoord(load<i32>(TREE_PERM + (<usize>r << 2)), axis);
    let storeIdx = l;
    for (let i = l; i < r; i++) {
      const pi = load<i32>(TREE_PERM + (<usize>i << 2));
      if (getCoord(pi, axis) < pivot) {
        swapPerm(storeIdx, i);
        storeIdx++;
      }
    }
    swapPerm(storeIdx, r);
    if (storeIdx == k) return;
    if (storeIdx < k) l = storeIdx + 1;
    else r = storeIdx - 1;
  }
}

function chooseSplitAxis(lo: i32, hi: i32): i32 {
  let minX: f32 = 1e9, maxX: f32 = -1e9;
  let minY: f32 = 1e9, maxY: f32 = -1e9;
  let minZ: f32 = 1e9, maxZ: f32 = -1e9;

  for (let i = lo; i <= hi; i++) {
    const pt = load<i32>(TREE_PERM + (<usize>i << 2));
    const off = <usize>pt << 2;
    const x = load<f32>(OBS_X + off);
    const y = load<f32>(OBS_Y + off);
    const z = load<f32>(OBS_Z + off);
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
    if (z < minZ) minZ = z;
    if (z > maxZ) maxZ = z;
  }
  const sx = maxX - minX;
  const sy = maxY - minY;
  const sz = maxZ - minZ;
  if (sx >= sy && sx >= sz) return 0;
  if (sy >= sz) return 1;
  return 2;
}

export function kdBuild(numPoints: i32): i32 {
  if (numPoints <= 0) return -1;

  for (let i: i32 = 0; i < numPoints; i++) {
    store<i32>(TREE_PERM + (<usize>i << 2), i);
  }
  memory.fill(NODE_LEFT, 0xFF, <usize>numPoints * 4);
  memory.fill(NODE_RIGHT, 0xFF, <usize>numPoints * 4);

  let nextNode: i32 = 0;
  let sp: i32 = 0;
  store<i32>(BUILD_LO, 0);
  store<i32>(BUILD_HI, numPoints - 1);
  store<i32>(BUILD_PARENT, -1);
  store<u8>(BUILD_SIDE, 0);
  sp++;

  let root: i32 = -1;

  while (sp > 0) {
    sp--;
    const sOff = <usize>sp << 2;
    const lo = load<i32>(BUILD_LO + sOff);
    const hi = load<i32>(BUILD_HI + sOff);
    const parent = load<i32>(BUILD_PARENT + sOff);
    const side = load<u8>(BUILD_SIDE + <usize>sp);

    const axis = chooseSplitAxis(lo, hi);
    const mid = lo + ((hi - lo) >> 1);
    quickselect(lo, hi, mid, axis);

    const ptIdx = load<i32>(TREE_PERM + (<usize>mid << 2));
    const nodeId = nextNode++;
    const nOff = <usize>nodeId << 2;

    store<i32>(NODE_POINT + nOff, ptIdx);
    store<u8>(NODE_AXIS + <usize>nodeId, <u8>axis);
    store<f32>(NODE_SPLIT + nOff, getCoord(ptIdx, axis));

    if (parent < 0) {
      root = nodeId;
    } else if (side == 0) {
      store<i32>(NODE_LEFT + (<usize>parent << 2), nodeId);
    } else {
      store<i32>(NODE_RIGHT + (<usize>parent << 2), nodeId);
    }

    if (mid + 1 <= hi) {
      const pOff = <usize>sp << 2;
      store<i32>(BUILD_LO + pOff, mid + 1);
      store<i32>(BUILD_HI + pOff, hi);
      store<i32>(BUILD_PARENT + pOff, nodeId);
      store<u8>(BUILD_SIDE + <usize>sp, 1);
      sp++;
    }
    if (lo <= mid - 1) {
      const pOff = <usize>sp << 2;
      store<i32>(BUILD_LO + pOff, lo);
      store<i32>(BUILD_HI + pOff, mid - 1);
      store<i32>(BUILD_PARENT + pOff, nodeId);
      store<u8>(BUILD_SIDE + <usize>sp, 0);
      sp++;
    }
  }

  return root;
}

export function kdRadiusSearch(root: i32, qx: f32, qy: f32, qz: f32, radius: f32): i32 {
  if (root < 0) return 0;
  const r2 = radius * radius;
  let count: i32 = 0;
  let sp: i32 = 0;
  store<i32>(SEARCH_STACK, root);
  sp++;

  while (sp > 0) {
    sp--;
    const node = load<i32>(SEARCH_STACK + (<usize>sp << 2));
    const nOff = <usize>node << 2;
    const ptIdx = load<i32>(NODE_POINT + nOff);
    const pOff = <usize>ptIdx << 2;

    const px = load<f32>(OBS_X + pOff);
    const py = load<f32>(OBS_Y + pOff);
    const pz = load<f32>(OBS_Z + pOff);

    const dx = qx - px;
    const dy = qy - py;
    const dz = qz - pz;
    const d2 = dx * dx + dy * dy + dz * dz;
    if (d2 <= r2) {
      store<i32>(QUERY_NEIGHBORS + (<usize>count << 2), ptIdx);
      count++;
    }

    const axis = <i32>load<u8>(NODE_AXIS + <usize>node);
    const splitVal = load<f32>(NODE_SPLIT + nOff);
    const qVal = axis == 0 ? qx : (axis == 1 ? qy : qz);
    const diff = qVal - splitVal;

    const left = load<i32>(NODE_LEFT + nOff);
    const right = load<i32>(NODE_RIGHT + nOff);

    const nearChild = diff <= <f32>0.0 ? left : right;
    const farChild = diff <= <f32>0.0 ? right : left;

    if (farChild >= 0 && diff * diff <= r2 && sp < 255) {
      store<i32>(SEARCH_STACK + (<usize>sp << 2), farChild);
      sp++;
    }
    if (nearChild >= 0 && sp < 255) {
      store<i32>(SEARCH_STACK + (<usize>sp << 2), nearChild);
      sp++;
    }
  }

  return count;
}
