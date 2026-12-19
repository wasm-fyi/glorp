// Static arena-backed Lee-Preparata sweep-line y-monotone decomposer (zero allocations, Wasm 1.0 MVP)

const MAX_VERTS: i32 = 512;
const MAX_DIAGS: i32 = 512;
const MAX_HALFEDGES: i32 = 2048;

const VTYPE_START: i32 = 0;
const VTYPE_END: i32 = 1;
const VTYPE_REGULAR: i32 = 2;
const VTYPE_SPLIT: i32 = 3;
const VTYPE_MERGE: i32 = 4;

// Vertex arrays
const vXPtr: usize = memory.data(512 * 8);
const vYPtr: usize = memory.data(512 * 8);
const vPrevPtr: usize = memory.data(512 * 4);
const vNextPtr: usize = memory.data(512 * 4);
const vTypePtr: usize = memory.data(512 * 4);

// Edge helper map & treap status tree arrays (indexed by edgeId = upper vertex index)
const edgeHelperPtr: usize = memory.data(512 * 4);
const treeLeftPtr: usize = memory.data(512 * 4);
const treeRightPtr: usize = memory.data(512 * 4);
const treePrioPtr: usize = memory.data(512 * 4);
const treeInSetPtr: usize = memory.data(512 * 4);

// Event priority queue (min-heap of vertex indices ordered by y desc, x asc)
const heapPtr: usize = memory.data(512 * 4);

// Output diagonals
const diagAPtr: usize = memory.data(512 * 4);
const diagBPtr: usize = memory.data(512 * 4);

// DCEL half-edges for face extraction & y-monotonicity verification
const heOrigPtr: usize = memory.data(2048 * 4);
const heDestPtr: usize = memory.data(2048 * 4);
const heTwinPtr: usize = memory.data(2048 * 4);
const heNextPtr: usize = memory.data(2048 * 4);
const heVisitedPtr: usize = memory.data(2048 * 4);
const heAnglePtr: usize = memory.data(2048 * 8);

// Per-vertex outgoing half-edge list for angular sorting
const vOutHeadPtr: usize = memory.data(512 * 4);
const vOutListPtr: usize = memory.data(2048 * 4);
const vOutCountPtr: usize = memory.data(512 * 4);

// Scratch ring buffer for polygon builders (zero heap allocation)
const tmpXPtr: usize = memory.data(128 * 8);
const tmpYPtr: usize = memory.data(128 * 8);

@inline function getVX(i: i32): f64 { return load<f64>(vXPtr + (<usize>i << 3)); }
@inline function setVX(i: i32, v: f64): void { store<f64>(vXPtr + (<usize>i << 3), v); }
@inline function getVY(i: i32): f64 { return load<f64>(vYPtr + (<usize>i << 3)); }
@inline function setVY(i: i32, v: f64): void { store<f64>(vYPtr + (<usize>i << 3), v); }
@inline function getVPrev(i: i32): i32 { return load<i32>(vPrevPtr + (<usize>i << 2)); }
@inline function setVPrev(i: i32, v: i32): void { store<i32>(vPrevPtr + (<usize>i << 2), v); }
@inline function getVNext(i: i32): i32 { return load<i32>(vNextPtr + (<usize>i << 2)); }
@inline function setVNext(i: i32, v: i32): void { store<i32>(vNextPtr + (<usize>i << 2), v); }
@inline function getVType(i: i32): i32 { return load<i32>(vTypePtr + (<usize>i << 2)); }
@inline function setVType(i: i32, v: i32): void { store<i32>(vTypePtr + (<usize>i << 2), v); }

@inline function getHelper(e: i32): i32 { return load<i32>(edgeHelperPtr + (<usize>e << 2)); }
@inline function setHelper(e: i32, h: i32): void { store<i32>(edgeHelperPtr + (<usize>e << 2), h); }
@inline function getTLeft(e: i32): i32 { return load<i32>(treeLeftPtr + (<usize>e << 2)); }
@inline function setTLeft(e: i32, c: i32): void { store<i32>(treeLeftPtr + (<usize>e << 2), c); }
@inline function getTRight(e: i32): i32 { return load<i32>(treeRightPtr + (<usize>e << 2)); }
@inline function setTRight(e: i32, c: i32): void { store<i32>(treeRightPtr + (<usize>e << 2), c); }
@inline function getTPrio(e: i32): u32 { return load<u32>(treePrioPtr + (<usize>e << 2)); }
@inline function setTPrio(e: i32, p: u32): void { store<u32>(treePrioPtr + (<usize>e << 2), p); }
@inline function getInSet(e: i32): i32 { return load<i32>(treeInSetPtr + (<usize>e << 2)); }
@inline function setInSet(e: i32, v: i32): void { store<i32>(treeInSetPtr + (<usize>e << 2), v); }

@inline function above(a: i32, b: i32): bool {
  const ay = getVY(a);
  const by = getVY(b);
  if (ay > by) return true;
  if (ay < by) return false;
  return getVX(a) < getVX(b);
}

@inline function cross2(ax: f64, ay: f64, bx: f64, by: f64, cx: f64, cy: f64): f64 {
  return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
}

// Compute x-coordinate of edge e = (e -> next(e)) at sweep line y
function edgeXAtY(e: i32, sweepY: f64): f64 {
  const u = e;
  const v = getVNext(e);
  const ux = getVX(u);
  const uy = getVY(u);
  const vx = getVX(v);
  const vy = getVY(v);
  const dy = uy - vy;
  if (Math.abs(dy) < 1e-14) {
    return ux < vx ? ux : vx;
  }
  return ux + (vx - ux) * ((uy - sweepY) / dy);
}

// Compare two active edges a, b at current sweepY
function edgeLess(a: i32, b: i32, sweepY: f64): bool {
  const xa = edgeXAtY(a, sweepY);
  const xb = edgeXAtY(b, sweepY);
  if (Math.abs(xa - xb) > 1e-11) {
    return xa < xb;
  }
  // Tie-break at shared upper vertex using slightly lower y
  const epsY = sweepY - 1e-4;
  const xa2 = edgeXAtY(a, epsY);
  const xb2 = edgeXAtY(b, epsY);
  if (Math.abs(xa2 - xb2) > 1e-12) {
    return xa2 < xb2;
  }
  return a < b;
}

// Treap active-edge status structure
let treeRoot: i32 = -1;
let sweepY: f64 = 0.0;

function rotateRight(y: i32): i32 {
  const x = getTLeft(y);
  setTLeft(y, getTRight(x));
  setTRight(x, y);
  return x;
}

function rotateLeft(x: i32): i32 {
  const y = getTRight(x);
  setTRight(x, getTLeft(y));
  setTLeft(y, x);
  return y;
}

function treapInsert(node: i32, e: i32): i32 {
  if (node == -1) {
    setTLeft(e, -1);
    setTRight(e, -1);
    setInSet(e, 1);
    return e;
  }
  if (edgeLess(e, node, sweepY)) {
    const l = treapInsert(getTLeft(node), e);
    setTLeft(node, l);
    if (getTPrio(l) < getTPrio(node)) {
      return rotateRight(node);
    }
  } else {
    const r = treapInsert(getTRight(node), e);
    setTRight(node, r);
    if (getTPrio(r) < getTPrio(node)) {
      return rotateLeft(node);
    }
  }
  return node;
}

function treapDelete(node: i32, e: i32): i32 {
  if (node == -1) return -1;
  if (node == e) {
    const l = getTLeft(node);
    const r = getTRight(node);
    if (l == -1) {
      setInSet(e, 0);
      return r;
    }
    if (r == -1) {
      setInSet(e, 0);
      return l;
    }
    if (getTPrio(l) < getTPrio(r)) {
      const nr = rotateRight(node);
      setTRight(nr, treapDelete(getTRight(nr), e));
      return nr;
    } else {
      const nr = rotateLeft(node);
      setTLeft(nr, treapDelete(getTLeft(nr), e));
      return nr;
    }
  }
  if (edgeLess(e, node, sweepY)) {
    setTLeft(node, treapDelete(getTLeft(node), e));
  } else {
    setTRight(node, treapDelete(getTRight(node), e));
  }
  return node;
}

// Find rightmost active edge strictly to the left of point (qx, sweepY)
function findLeftEdge(qx: f64): i32 {
  let cur = treeRoot;
  let best = -1;
  while (cur != -1) {
    const ex = edgeXAtY(cur, sweepY);
    if (ex < qx - 1e-11) {
      best = cur;
      cur = getTRight(cur);
    } else {
      cur = getTLeft(cur);
    }
  }
  return best;
}

// Event priority queue (max-y, min-x)
let heapSize: i32 = 0;

function heapPush(v: i32): void {
  let i = heapSize++;
  store<i32>(heapPtr + (<usize>i << 2), v);
  while (i > 0) {
    const p = (i - 1) >> 1;
    const pv = load<i32>(heapPtr + (<usize>p << 2));
    const iv = load<i32>(heapPtr + (<usize>i << 2));
    if (above(iv, pv)) {
      store<i32>(heapPtr + (<usize>p << 2), iv);
      store<i32>(heapPtr + (<usize>i << 2), pv);
      i = p;
    } else {
      break;
    }
  }
}

function heapPop(): i32 {
  const top = load<i32>(heapPtr);
  heapSize--;
  if (heapSize > 0) {
    store<i32>(heapPtr, load<i32>(heapPtr + (<usize>heapSize << 2)));
    let i = 0;
    while (true) {
      const l = i * 2 + 1;
      const r = l + 1;
      let best = i;
      if (l < heapSize && above(load<i32>(heapPtr + (<usize>l << 2)), load<i32>(heapPtr + (<usize>best << 2)))) {
        best = l;
      }
      if (r < heapSize && above(load<i32>(heapPtr + (<usize>r << 2)), load<i32>(heapPtr + (<usize>best << 2)))) {
        best = r;
      }
      if (best == i) break;
      const bv = load<i32>(heapPtr + (<usize>best << 2));
      const iv = load<i32>(heapPtr + (<usize>i << 2));
      store<i32>(heapPtr + (<usize>i << 2), bv);
      store<i32>(heapPtr + (<usize>best << 2), iv);
      i = best;
    }
  }
  return top;
}

let numVerts: i32 = 0;
let numDiags: i32 = 0;

function resetEngine(): void {
  numVerts = 0;
  numDiags = 0;
  treeRoot = -1;
  heapSize = 0;
  for (let i = 0; i < MAX_VERTS; i++) {
    setHelper(i, -1);
    setTLeft(i, -1);
    setTRight(i, -1);
    setInSet(i, 0);
    // Deterministic treap priority hash
    let p: u32 = <u32>i * 2654435761;
    p ^= p >> 16;
    p *= 2246822519;
    setTPrio(i, p);
  }
}

function addTmpRing(count: i32, angle: f64): void {
  const c = angle == 0.0 ? 1.0 : Math.cos(angle);
  const s = angle == 0.0 ? 0.0 : Math.sin(angle);
  const base = numVerts;
  for (let i = 0; i < count; i++) {
    const x = load<f64>(tmpXPtr + (<usize>i << 3));
    const y = load<f64>(tmpYPtr + (<usize>i << 3));
    const idx = base + i;
    setVX(idx, x * c - y * s);
    setVY(idx, x * s + y * c);
    setVPrev(idx, base + ((i + count - 1) % count));
    setVNext(idx, base + ((i + 1) % count));
  }
  numVerts += count;
}

@inline function setTmp(i: i32, x: f64, y: f64): void {
  store<f64>(tmpXPtr + (<usize>i << 3), x);
  store<f64>(tmpYPtr + (<usize>i << 3), y);
}

function addDiagonal(a: i32, b: i32): void {
  if (a == b || a < 0 || b < 0) return;
  if (getVNext(a) == b || getVPrev(a) == b) return;
  for (let i = 0; i < numDiags; i++) {
    const da = load<i32>(diagAPtr + (<usize>i << 2));
    const db = load<i32>(diagBPtr + (<usize>i << 2));
    if ((da == a && db == b) || (da == b && db == a)) return;
  }
  const idx = numDiags++;
  store<i32>(diagAPtr + (<usize>idx << 2), a);
  store<i32>(diagBPtr + (<usize>idx << 2), b);
}

function classifyVertices(): void {
  for (let i = 0; i < numVerts; i++) {
    const p = getVPrev(i);
    const n = getVNext(i);
    const pAbove = above(p, i);
    const nAbove = above(n, i);
    const cr = cross2(getVX(p), getVY(p), getVX(i), getVY(i), getVX(n), getVY(n));

    if (!pAbove && !nAbove) {
      setVType(i, cr > 0.0 ? VTYPE_START : VTYPE_SPLIT);
    } else if (pAbove && nAbove) {
      setVType(i, cr > 0.0 ? VTYPE_END : VTYPE_MERGE);
    } else {
      setVType(i, VTYPE_REGULAR);
    }
    heapPush(i);
  }
}

function makeMonotone(): void {
  classifyVertices();
  while (heapSize > 0) {
    const v = heapPop();
    sweepY = getVY(v);
    const vx = getVX(v);
    const t = getVType(v);
    const ePrev = getVPrev(v);

    if (t == VTYPE_START) {
      treeRoot = treapInsert(treeRoot, v);
      setHelper(v, v);
    } else if (t == VTYPE_END) {
      const h = getHelper(ePrev);
      if (h != -1 && getVType(h) == VTYPE_MERGE) {
        addDiagonal(v, h);
      }
      if (getInSet(ePrev) != 0) {
        treeRoot = treapDelete(treeRoot, ePrev);
      }
    } else if (t == VTYPE_SPLIT) {
      const ej = findLeftEdge(vx);
      if (ej != -1) {
        const hj = getHelper(ej);
        if (hj != -1) addDiagonal(v, hj);
        setHelper(ej, v);
      }
      treeRoot = treapInsert(treeRoot, v);
      setHelper(v, v);
    } else if (t == VTYPE_MERGE) {
      const hPrev = getHelper(ePrev);
      if (hPrev != -1 && getVType(hPrev) == VTYPE_MERGE) {
        addDiagonal(v, hPrev);
      }
      if (getInSet(ePrev) != 0) {
        treeRoot = treapDelete(treeRoot, ePrev);
      }
      const ej = findLeftEdge(vx);
      if (ej != -1) {
        const hj = getHelper(ej);
        if (hj != -1 && getVType(hj) == VTYPE_MERGE) {
          addDiagonal(v, hj);
        }
        setHelper(ej, v);
      }
    } else {
      // VTYPE_REGULAR: check if interior lies to the right (prev is above v)
      if (above(ePrev, v)) {
        const hPrev = getHelper(ePrev);
        if (hPrev != -1 && getVType(hPrev) == VTYPE_MERGE) {
          addDiagonal(v, hPrev);
        }
        if (getInSet(ePrev) != 0) {
          treeRoot = treapDelete(treeRoot, ePrev);
        }
        treeRoot = treapInsert(treeRoot, v);
        setHelper(v, v);
      } else {
        const ej = findLeftEdge(vx);
        if (ej != -1) {
          const hj = getHelper(ej);
          if (hj != -1 && getVType(hj) == VTYPE_MERGE) {
            addDiagonal(v, hj);
          }
          setHelper(ej, v);
        }
      }
    }
  }
}

// Build DCEL from boundary edges + inserted diagonals, extract faces, and verify y-monotonicity & area
function verifyAndHashMonotoneFaces(): u64 {
  let heCount: i32 = 0;

  // Add original directed boundary edges (and their exterior twin)
  for (let i = 0; i < numVerts; i++) {
    const j = getVNext(i);
    const dx = getVX(j) - getVX(i);
    const dy = getVY(j) - getVY(i);
    const h0 = heCount++;
    const h1 = heCount++;
    store<i32>(heOrigPtr + (<usize>h0 << 2), i);
    store<i32>(heDestPtr + (<usize>h0 << 2), j);
    store<i32>(heTwinPtr + (<usize>h0 << 2), h1);
    store<i32>(heVisitedPtr + (<usize>h0 << 2), 0);
    store<f64>(heAnglePtr + (<usize>h0 << 3), Math.atan2(dy, dx));

    store<i32>(heOrigPtr + (<usize>h1 << 2), j);
    store<i32>(heDestPtr + (<usize>h1 << 2), i);
    store<i32>(heTwinPtr + (<usize>h1 << 2), h0);
    store<i32>(heVisitedPtr + (<usize>h1 << 2), 1); // Mark exterior boundary side visited
    store<f64>(heAnglePtr + (<usize>h1 << 3), Math.atan2(-dy, -dx));
  }

  // Add diagonal twin pairs (both sides are interior)
  for (let d = 0; d < numDiags; d++) {
    const a = load<i32>(diagAPtr + (<usize>d << 2));
    const b = load<i32>(diagBPtr + (<usize>d << 2));
    const dx = getVX(b) - getVX(a);
    const dy = getVY(b) - getVY(a);
    const h0 = heCount++;
    const h1 = heCount++;

    store<i32>(heOrigPtr + (<usize>h0 << 2), a);
    store<i32>(heDestPtr + (<usize>h0 << 2), b);
    store<i32>(heTwinPtr + (<usize>h0 << 2), h1);
    store<i32>(heVisitedPtr + (<usize>h0 << 2), 0);
    store<f64>(heAnglePtr + (<usize>h0 << 3), Math.atan2(dy, dx));

    store<i32>(heOrigPtr + (<usize>h1 << 2), b);
    store<i32>(heDestPtr + (<usize>h1 << 2), a);
    store<i32>(heTwinPtr + (<usize>h1 << 2), h0);
    store<i32>(heVisitedPtr + (<usize>h1 << 2), 0);
    store<f64>(heAnglePtr + (<usize>h1 << 3), Math.atan2(-dy, -dx));
  }

  // Group outgoing half-edges per vertex and sort by polar angle
  for (let v = 0; v < numVerts; v++) {
    store<i32>(vOutCountPtr + (<usize>v << 2), 0);
  }
  for (let h = 0; h < heCount; h++) {
    const o = load<i32>(heOrigPtr + (<usize>h << 2));
    store<i32>(vOutCountPtr + (<usize>o << 2), load<i32>(vOutCountPtr + (<usize>o << 2)) + 1);
  }
  let off: i32 = 0;
  for (let v = 0; v < numVerts; v++) {
    store<i32>(vOutHeadPtr + (<usize>v << 2), off);
    off += load<i32>(vOutCountPtr + (<usize>v << 2));
    store<i32>(vOutCountPtr + (<usize>v << 2), 0);
  }
  for (let h = 0; h < heCount; h++) {
    const o = load<i32>(heOrigPtr + (<usize>h << 2));
    const head = load<i32>(vOutHeadPtr + (<usize>o << 2));
    const cnt = load<i32>(vOutCountPtr + (<usize>o << 2));
    store<i32>(vOutListPtr + (<usize>(head + cnt) << 2), h);
    store<i32>(vOutCountPtr + (<usize>o << 2), cnt + 1);
  }

  // Sort outgoing half-edges around each vertex by angle ascending
  for (let v = 0; v < numVerts; v++) {
    const head = load<i32>(vOutHeadPtr + (<usize>v << 2));
    const cnt = load<i32>(vOutCountPtr + (<usize>v << 2));
    for (let i = 1; i < cnt; i++) {
      const keyH = load<i32>(vOutListPtr + (<usize>(head + i) << 2));
      const keyA = load<f64>(heAnglePtr + (<usize>keyH << 3));
      let j = i - 1;
      while (j >= 0) {
        const curH = load<i32>(vOutListPtr + (<usize>(head + j) << 2));
        if (load<f64>(heAnglePtr + (<usize>curH << 3)) > keyA) {
          store<i32>(vOutListPtr + (<usize>(head + j + 1) << 2), curH);
          j--;
        } else break;
      }
      store<i32>(vOutListPtr + (<usize>(head + j + 1) << 2), keyH);
    }

    // Link twin(he).next = previous half-edge in CCW order around vertex v
    for (let i = 0; i < cnt; i++) {
      const hOut = load<i32>(vOutListPtr + (<usize>(head + i) << 2));
      const hTwin = load<i32>(heTwinPtr + (<usize>hOut << 2));
      const prevIdx = (i + cnt - 1) % cnt;
      const hNext = load<i32>(vOutListPtr + (<usize>(head + prevIdx) << 2));
      store<i32>(heNextPtr + (<usize>hTwin << 2), hNext);
    }
  }

  // Walk all unvisited interior faces
  let faceCount: i32 = 0;
  let totalArea: f64 = 0.0;
  let hash: u64 = 14695981039346656037;

  for (let h = 0; h < heCount; h++) {
    if (load<i32>(heVisitedPtr + (<usize>h << 2)) != 0) continue;
    let cur = h;
    let len: i32 = 0;
    let area2: f64 = 0.0;
    let localMax: i32 = 0;
    let localMin: i32 = 0;

    // Collect face loop (up to numVerts)
    while (load<i32>(heVisitedPtr + (<usize>cur << 2)) == 0 && len <= numVerts) {
      store<i32>(heVisitedPtr + (<usize>cur << 2), 1);
      const u = load<i32>(heOrigPtr + (<usize>cur << 2));
      const w = load<i32>(heDestPtr + (<usize>cur << 2));
      const nxt = load<i32>(heNextPtr + (<usize>cur << 2));
      const z = load<i32>(heDestPtr + (<usize>nxt << 2));

      area2 += getVX(u) * getVY(w) - getVX(w) * getVY(u);
      if (above(w, u) && above(w, z)) localMax++;
      if (!above(w, u) && !above(w, z)) localMin++;

      hash = (hash ^ <u64>u) * 1099511628211;
      cur = nxt;
      len++;
    }

    if (len >= 3) {
      faceCount++;
      totalArea += 0.5 * area2;
      // Every y-monotone polygon has exactly 1 local maximum and 1 local minimum
      if (localMax != 1 || localMin != 1) {
        return 0xDEAD0001;
      }
      hash = (hash ^ <u64>len) * 1099511628211;
    }
  }

  // Expected input signed area (outer CCW - holes CW)
  let expectedArea2: f64 = 0.0;
  for (let i = 0; i < numVerts; i++) {
    const j = getVNext(i);
    expectedArea2 += getVX(i) * getVY(j) - getVX(j) * getVY(i);
  }
  const expectedArea = 0.5 * expectedArea2;
  if (Math.abs(totalArea - expectedArea) > 1e-4) {
    return 0xDEAD0002;
  }

  hash = (hash ^ <u64>faceCount) * 1099511628211;
  hash = (hash ^ <u64>numDiags) * 1099511628211;
  const qArea: i64 = <i64>Math.round(totalArea * 10000.0);
  hash = (hash ^ <u64>qArea) * 1099511628211;
  return hash;
}

function runStarWithHoles(): u64 {
  resetEngine();
  // 24-vertex outer star-gear (CCW)
  const nOuter: i32 = 24;
  for (let i = 0; i < nOuter; i++) {
    const a = (<f64>i / <f64>nOuter) * 2.0 * Math.PI + 0.13;
    const r = (i & 1) == 0 ? 20.0 : 12.5;
    setTmp(i, r * Math.cos(a), r * Math.sin(a));
  }
  addTmpRing(nOuter, 0.0);

  // Two CW diamond/concave holes (top -> right -> bottom -> left)
  setTmp(0, -5.0, 4.0);
  setTmp(1, -2.5, 0.0);
  setTmp(2, -5.0, -4.0);
  setTmp(3, -7.0, 0.0);
  addTmpRing(4, 0.19);

  setTmp(0, 4.0, 5.0);
  setTmp(1, 5.2, 2.5);
  setTmp(2, 7.0, -1.0);
  setTmp(3, 4.5, -5.0);
  setTmp(4, 2.0, -1.0);
  addTmpRing(5, -0.23);

  makeMonotone();
  return verifyAndHashMonotoneFaces();
}

function runFjordWithThreeHoles(): u64 {
  resetEngine();
  // 48-vertex irregular concave fjord boundary (CCW)
  const nOuter: i32 = 48;
  for (let i = 0; i < nOuter; i++) {
    const a = (<f64>i / <f64>nOuter) * 2.0 * Math.PI + 0.07;
    const r = 30.0 + 9.0 * Math.sin(a * 4.0) + 5.0 * Math.cos(a * 7.0);
    setTmp(i, r * Math.cos(a), r * Math.sin(a));
  }
  addTmpRing(nOuter, 0.0);

  // 3 CW holes placed safely inside radius <= 16
  for (let h = 0; h < 3; h++) {
    const cx = (h == 0) ? -8.5 : ((h == 1) ? 8.5 : 0.0);
    const cy = (h == 2) ? 7.5 : -4.5;
    const hn: i32 = 6;
    for (let k = 0; k < hn; k++) {
      // CW orientation: negative angle step
      const a = -(<f64>k / <f64>hn) * 2.0 * Math.PI + 0.31 * <f64>(h + 1);
      const r = (k & 1) == 0 ? 4.2 : 2.1;
      setTmp(k, cx + r * Math.cos(a), cy + r * Math.sin(a));
    }
    addTmpRing(hn, 0.0);
  }

  makeMonotone();
  return verifyAndHashMonotoneFaces();
}

function runCombPolygonWithHoles(): u64 {
  resetEngine();
  // Comb / sawtooth polygon (CCW) with upward and downward teeth
  const nOuter: i32 = 34;
  let idx = 0;
  // Bottom edge with 8 teeth pointing inward
  for (let i = 0; i < 8; i++) {
    const x0 = -24.0 + <f64>i * 6.0;
    setTmp(idx++, x0, -12.0);
    setTmp(idx++, x0 + 3.0, -3.0);
  }
  setTmp(idx++, 24.0, -12.0);
  // Top edge with 8 teeth pointing inward
  for (let i = 7; i >= 0; i--) {
    const x1 = -24.0 + <f64>i * 6.0 + 6.0;
    setTmp(idx++, x1, 12.0);
    setTmp(idx++, x1 - 3.0, 3.0);
  }
  setTmp(idx++, -24.0, 12.0);
  addTmpRing(nOuter, 0.11);

  // 2 CW rectangular holes inside the middle band
  setTmp(0, -16.0, 1.5);
  setTmp(1, -6.0, 1.5);
  setTmp(2, -6.0, -1.5);
  setTmp(3, -16.0, -1.5);
  addTmpRing(4, 0.11);

  setTmp(0, 6.0, 1.5);
  setTmp(1, 16.0, 1.5);
  setTmp(2, 16.0, -1.5);
  setTmp(3, 6.0, -1.5);
  addTmpRing(4, 0.11);

  makeMonotone();
  return verifyAndHashMonotoneFaces();
}

export function benchmark(): u64 {
  let acc: u64 = 14695981039346656037;

  const h1 = runStarWithHoles();
  if ((h1 >> 16) == 0xDEAD) return h1;
  acc = (acc ^ h1) * 1099511628211;

  const h2 = runFjordWithThreeHoles();
  if ((h2 >> 16) == 0xDEAD) return h2;
  acc = (acc ^ h2) * 1099511628211;

  const h3 = runCombPolygonWithHoles();
  if ((h3 >> 16) == 0xDEAD) return h3;
  acc = (acc ^ h3) * 1099511628211;

  return acc;
}
