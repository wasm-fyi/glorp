import { arenaAllocBytes } from "./arena";

// Flat arena-backed 2D Quadtree node layout (48 bytes = 12 x 4-byte slots per node):
//  0: cx (f32)
//  4: cy (f32)
//  8: halfSize (f32)
// 12: mass (f32)
// 16: comX (f32)
// 20: comY (f32)
// 24: pointIdx (i32, -1 if internal/empty, >=0 if leaf with 1+ coincident points)
// 28: isLeaf (i32, 1 if leaf, 0 if internal)
// 32: child0 (NW, i32)
// 36: child1 (NE, i32)
// 40: child2 (SW, i32)
// 44: child3 (SE, i32)
const NODE_STRIDE: usize = 48;
const MAX_TREE_DEPTH: i32 = 20;

export class Quadtree2D {
  basePtr: usize;
  nodeCount: i32;
  maxNodes: i32;

  constructor(maxNodes: i32) {
    this.maxNodes = maxNodes;
    this.basePtr = arenaAllocBytes(<usize>maxNodes * NODE_STRIDE);
    this.nodeCount = 0;
  }

  @inline
  private ptr(idx: i32): usize {
    return this.basePtr + <usize>idx * NODE_STRIDE;
  }

  private allocNode(cx: f32, cy: f32, halfSize: f32): i32 {
    if (this.nodeCount >= this.maxNodes) {
      return -1;
    }
    const idx = this.nodeCount++;
    const p = this.ptr(idx);
    store<f32>(p, cx);
    store<f32>(p + 4, cy);
    store<f32>(p + 8, halfSize);
    store<f32>(p + 12, 0.0);
    store<f32>(p + 16, 0.0);
    store<f32>(p + 20, 0.0);
    store<i32>(p + 24, -1);
    store<i32>(p + 28, 1);
    store<i32>(p + 32, -1);
    store<i32>(p + 36, -1);
    store<i32>(p + 40, -1);
    store<i32>(p + 44, -1);
    return idx;
  }

  private insert(nodeIdx: i32, pIdx: i32, px: f32, py: f32, yX: usize, yY: usize, depth: i32): void {
    const p = this.ptr(nodeIdx);
    const curMass = load<f32>(p + 12);
    const oldComX = load<f32>(p + 16);
    const oldComY = load<f32>(p + 20);
    const newMass = curMass + 1.0;

    store<f32>(p + 12, newMass);
    store<f32>(p + 16, (oldComX * curMass + px) / newMass);
    store<f32>(p + 20, (oldComY * curMass + py) / newMass);

    const isLeaf = load<i32>(p + 28);
    if (isLeaf == 1) {
      const existing = load<i32>(p + 24);
      if (existing < 0) {
        store<i32>(p + 24, pIdx);
        return;
      }
      if (depth >= MAX_TREE_DEPTH) {
        // Coincident points at max depth remain aggregated in this leaf
        return;
      }
      // Subdivide leaf into 4 quadrants and re-insert existing point
      store<i32>(p + 28, 0);
      store<i32>(p + 24, -1);
      const ex = load<f32>(yX + <usize>(existing << 2));
      const ey = load<f32>(yY + <usize>(existing << 2));
      this.insertIntoChild(nodeIdx, existing, ex, ey, yX, yY, depth);
      this.insertIntoChild(nodeIdx, pIdx, px, py, yX, yY, depth);
    } else {
      this.insertIntoChild(nodeIdx, pIdx, px, py, yX, yY, depth);
    }
  }

  private insertIntoChild(
    nodeIdx: i32,
    pIdx: i32,
    px: f32,
    py: f32,
    yX: usize,
    yY: usize,
    depth: i32
  ): void {
    const p = this.ptr(nodeIdx);
    const cx = load<f32>(p);
    const cy = load<f32>(p + 4);
    const hs = load<f32>(p + 8) * 0.5;
    const quad = (px >= cx ? 1 : 0) | (py >= cy ? 2 : 0);
    const childSlot = p + 32 + <usize>(quad << 2);
    let childIdx = load<i32>(childSlot);
    if (childIdx < 0) {
      const ncx = (quad & 1) != 0 ? cx + hs : cx - hs;
      const ncy = (quad & 2) != 0 ? cy + hs : cy - hs;
      childIdx = this.allocNode(ncx, ncy, hs);
      if (childIdx < 0) return;
      store<i32>(childSlot, childIdx);
    }
    this.insert(childIdx, pIdx, px, py, yX, yY, depth + 1);
  }

  build(yX: usize, yY: usize, n: i32): void {
    this.nodeCount = 0;
    let minX: f32 = 1.0e30;
    let maxX: f32 = -1.0e30;
    let minY: f32 = 1.0e30;
    let maxY: f32 = -1.0e30;

    for (let i: i32 = 0; i < n; i++) {
      const x = load<f32>(yX + <usize>(i << 2));
      const y = load<f32>(yY + <usize>(i << 2));
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }

    const cx: f32 = <f32>0.5 * (minX + maxX);
    const cy: f32 = <f32>0.5 * (minY + maxY);
    let halfSize: f32 = <f32>0.5 * Mathf.max(maxX - minX, maxY - minY) + <f32>1.0e-4;
    if (halfSize < <f32>1.0e-3) halfSize = <f32>1.0e-3;

    this.allocNode(cx, cy, halfSize);
    for (let i: i32 = 0; i < n; i++) {
      const x = load<f32>(yX + <usize>(i << 2));
      const y = load<f32>(yY + <usize>(i << 2));
      this.insert(0, i, x, y, yX, yY, 0);
    }
  }

  /**
   * Traverses the Barnes-Hut quadtree for query point `(qx, qy)` with opening threshold
   * `theta2 = theta^2`. Writes `[repX, repY, zPart]` to `out3Ptr`.
   */
  accumulateRepulsive(
    nodeIdx: i32,
    selfIdx: i32,
    qx: f32,
    qy: f32,
    theta2: f32,
    out3Ptr: usize
  ): void {
    const p = this.ptr(nodeIdx);
    const mass = load<f32>(p + 12);
    if (mass <= 0.0) return;

    const isLeaf = load<i32>(p + 28);
    const pIdx = load<i32>(p + 24);
    if (isLeaf == 1 && pIdx == selfIdx) return;

    const dx = qx - load<f32>(p + 16);
    const dy = qy - load<f32>(p + 20);
    const dist2 = dx * dx + dy * dy;
    const width = load<f32>(p + 8) * 2.0;

    if (isLeaf == 1 || (width * width < theta2 * dist2 && dist2 > 1.0e-12)) {
      const q: f32 = <f32>1.0 / (<f32>1.0 + dist2);
      const mult: f32 = mass * q * q;
      store<f32>(out3Ptr, load<f32>(out3Ptr) + mult * dx);
      store<f32>(out3Ptr + 4, load<f32>(out3Ptr + 4) + mult * dy);
      store<f32>(out3Ptr + 8, load<f32>(out3Ptr + 8) + mass * q);
      return;
    }

    for (let q: i32 = 0; q < 4; q++) {
      const child = load<i32>(p + 32 + <usize>(q << 2));
      if (child >= 0) {
        this.accumulateRepulsive(child, selfIdx, qx, qy, theta2, out3Ptr);
      }
    }
  }
}
