// Bottom-up Sleator-Tarjan Splay Tree in a static node pool with parent pointers.

export const NIL: i32 = 0;
export const MAX_NODES: i32 = 2048;

// Node layout (32 bytes):
// +0: left (i32), +4: right (i32), +8: parent (i32), +12: size (u32)
// +16: key (i64), +24: val (u64)
const NODE_STRIDE: usize = 32;
const NODES_PTR: usize = memory.data(2048 * 32);

// Free-list stack for node reclamation on erase
const FREE_STACK_PTR: usize = memory.data(2048 * 4);

let allocCursor: i32 = 1;
let freeTop: i32 = 0;

export let totalRotations: u64 = 0;
export let lastFoundNode: i32 = 0;
export let lastWalkDepth: u32 = 0;

@inline export function nodeLeft(n: i32): i32 { return load<i32>(NODES_PTR + <usize>n * NODE_STRIDE); }
@inline export function nodeRight(n: i32): i32 { return load<i32>(NODES_PTR + <usize>n * NODE_STRIDE + 4); }
@inline export function nodeParent(n: i32): i32 { return load<i32>(NODES_PTR + <usize>n * NODE_STRIDE + 8); }
@inline export function nodeSize(n: i32): u32 { return load<u32>(NODES_PTR + <usize>n * NODE_STRIDE + 12); }
@inline export function nodeKey(n: i32): i64 { return load<i64>(NODES_PTR + <usize>n * NODE_STRIDE + 16); }
@inline export function nodeVal(n: i32): u64 { return load<u64>(NODES_PTR + <usize>n * NODE_STRIDE + 24); }

@inline function setLeft(n: i32, c: i32): void { store<i32>(NODES_PTR + <usize>n * NODE_STRIDE, c); }
@inline function setRight(n: i32, c: i32): void { store<i32>(NODES_PTR + <usize>n * NODE_STRIDE + 4, c); }
@inline function setParent(n: i32, p: i32): void { store<i32>(NODES_PTR + <usize>n * NODE_STRIDE + 8, p); }
@inline function setSize(n: i32, s: u32): void { store<u32>(NODES_PTR + <usize>n * NODE_STRIDE + 12, s); }
@inline function setKey(n: i32, k: i64): void { store<i64>(NODES_PTR + <usize>n * NODE_STRIDE + 16, k); }
@inline function setVal(n: i32, v: u64): void { store<u64>(NODES_PTR + <usize>n * NODE_STRIDE + 24, v); }

export function splayResetPool(): void {
  allocCursor = 1;
  freeTop = 0;
  totalRotations = 0;
  lastFoundNode = NIL;
  lastWalkDepth = 0;
  setLeft(NIL, NIL);
  setRight(NIL, NIL);
  setParent(NIL, NIL);
  setSize(NIL, 0);
  setKey(NIL, 0);
  setVal(NIL, 0);
}

function allocNode(key: i64, val: u64): i32 {
  let idx: i32 = NIL;
  if (freeTop > 0) {
    freeTop -= 1;
    idx = load<i32>(FREE_STACK_PTR + <usize>freeTop * 4);
  } else if (allocCursor < MAX_NODES) {
    idx = allocCursor;
    allocCursor += 1;
  } else {
    return NIL;
  }
  setLeft(idx, NIL);
  setRight(idx, NIL);
  setParent(idx, NIL);
  setSize(idx, 1);
  setKey(idx, key);
  setVal(idx, val);
  return idx;
}

function freeNode(n: i32): void {
  if (n != NIL) {
    store<i32>(FREE_STACK_PTR + <usize>freeTop * 4, n);
    freeTop += 1;
  }
}

@inline
function pullUp(n: i32): void {
  if (n != NIL) {
    setSize(n, 1 + nodeSize(nodeLeft(n)) + nodeSize(nodeRight(n)));
  }
}

function rotateLeft(x: i32): void {
  const y = nodeRight(x);
  if (y == NIL) return;
  const p = nodeParent(x);
  const b = nodeLeft(y);

  setRight(x, b);
  if (b != NIL) setParent(b, x);

  setParent(y, p);
  if (p != NIL) {
    if (nodeLeft(p) == x) setLeft(p, y);
    else setRight(p, y);
  }

  setLeft(y, x);
  setParent(x, y);

  pullUp(x);
  pullUp(y);
  totalRotations += 1;
}

function rotateRight(x: i32): void {
  const y = nodeLeft(x);
  if (y == NIL) return;
  const p = nodeParent(x);
  const b = nodeRight(y);

  setLeft(x, b);
  if (b != NIL) setParent(b, x);

  setParent(y, p);
  if (p != NIL) {
    if (nodeLeft(p) == x) setLeft(p, y);
    else setRight(p, y);
  }

  setRight(y, x);
  setParent(x, y);

  pullUp(x);
  pullUp(y);
  totalRotations += 1;
}

// Bottom-up Sleator-Tarjan splay of node x to the root of its tree.
export function splay(x: i32): i32 {
  if (x == NIL) return NIL;
  while (nodeParent(x) != NIL) {
    const p = nodeParent(x);
    const g = nodeParent(p);
    if (g == NIL) {
      // Zig step
      if (nodeLeft(p) == x) rotateRight(p);
      else rotateLeft(p);
    } else if (nodeLeft(g) == p && nodeLeft(p) == x) {
      // Zig-zig (left-left)
      rotateRight(g);
      rotateRight(p);
    } else if (nodeRight(g) == p && nodeRight(p) == x) {
      // Zig-zig (right-right)
      rotateLeft(g);
      rotateLeft(p);
    } else if (nodeLeft(g) == p && nodeRight(p) == x) {
      // Zig-zag (left-right)
      rotateLeft(p);
      rotateRight(g);
    } else {
      // Zig-zag (right-left)
      rotateRight(p);
      rotateLeft(g);
    }
  }
  return x;
}

export function splayFind(root: i32, key: i64): i32 {
  lastFoundNode = NIL;
  lastWalkDepth = 0;
  if (root == NIL) return NIL;
  let cur = root;
  let last = root;
  while (cur != NIL) {
    last = cur;
    lastWalkDepth += 1;
    const k = nodeKey(cur);
    if (key == k) {
      lastFoundNode = cur;
      return splay(cur);
    }
    cur = key < k ? nodeLeft(cur) : nodeRight(cur);
  }
  return splay(last);
}

export function splayInsert(root: i32, key: i64, val: u64): i32 {
  if (root == NIL) {
    return allocNode(key, val);
  }
  let cur = root;
  let p = NIL;
  while (cur != NIL) {
    p = cur;
    const k = nodeKey(cur);
    if (key == k) {
      setVal(cur, val);
      return splay(cur);
    }
    cur = key < k ? nodeLeft(cur) : nodeRight(cur);
  }
  const n = allocNode(key, val);
  if (n == NIL) return root;
  setParent(n, p);
  if (key < nodeKey(p)) setLeft(p, n);
  else setRight(p, n);
  return splay(n);
}

function subtreeMax(n: i32): i32 {
  let cur = n;
  while (cur != NIL && nodeRight(cur) != NIL) {
    cur = nodeRight(cur);
  }
  return cur;
}

function subtreeMin(n: i32): i32 {
  let cur = n;
  while (cur != NIL && nodeLeft(cur) != NIL) {
    cur = nodeLeft(cur);
  }
  return cur;
}

export function splayJoin(leftRoot: i32, rightRoot: i32): i32 {
  if (leftRoot == NIL) {
    if (rightRoot != NIL) setParent(rightRoot, NIL);
    return rightRoot;
  }
  if (rightRoot == NIL) {
    setParent(leftRoot, NIL);
    return leftRoot;
  }
  const maxLeft = splay(subtreeMax(leftRoot));
  setRight(maxLeft, rightRoot);
  setParent(rightRoot, maxLeft);
  pullUp(maxLeft);
  return maxLeft;
}

// Split tree into (< pivotKey) at outPairPtr+0 and (>= pivotKey) at outPairPtr+4.
export function splaySplit(root: i32, pivotKey: i64, outPairPtr: usize): void {
  if (root == NIL) {
    store<i32>(outPairPtr, NIL);
    store<i32>(outPairPtr + 4, NIL);
    return;
  }
  const r = splayFind(root, pivotKey);
  if (nodeKey(r) < pivotKey) {
    const rightSub = nodeRight(r);
    setRight(r, NIL);
    if (rightSub != NIL) setParent(rightSub, NIL);
    pullUp(r);
    store<i32>(outPairPtr, r);
    store<i32>(outPairPtr + 4, rightSub);
  } else {
    const leftSub = nodeLeft(r);
    setLeft(r, NIL);
    if (leftSub != NIL) setParent(leftSub, NIL);
    pullUp(r);
    store<i32>(outPairPtr, leftSub);
    store<i32>(outPairPtr + 4, r);
  }
}

export function splayErase(root: i32, key: i64): i32 {
  if (root == NIL) return NIL;
  const r = splayFind(root, key);
  if (lastFoundNode == NIL) return r;
  const leftSub = nodeLeft(r);
  const rightSub = nodeRight(r);
  if (leftSub != NIL) setParent(leftSub, NIL);
  if (rightSub != NIL) setParent(rightSub, NIL);
  freeNode(r);
  return splayJoin(leftSub, rightSub);
}

// 0-based order statistic query; splays the k-th node to root.
export function splayKth(root: i32, k: u32): i32 {
  if (root == NIL || k >= nodeSize(root)) return root;
  let cur = root;
  let rem = k;
  while (cur != NIL) {
    const lSize = nodeSize(nodeLeft(cur));
    if (rem < lSize) {
      cur = nodeLeft(cur);
    } else if (rem == lSize) {
      lastFoundNode = cur;
      return splay(cur);
    } else {
      rem -= lSize + 1;
      cur = nodeRight(cur);
    }
  }
  return root;
}

export function splayVerify(root: i32): bool {
  if (root == NIL) return true;
  if (nodeParent(root) != NIL) return false;
  // Iterative Morris/stack-free or explicit static stack check
  return verifyRec(root, -0x7FFFFFFFFFFFFFFF, 0x7FFFFFFFFFFFFFFF);
}

function verifyRec(n: i32, minK: i64, maxK: i64): bool {
  if (n == NIL) return true;
  const k = nodeKey(n);
  if (k <= minK || k >= maxK) return false;
  const l = nodeLeft(n);
  const r = nodeRight(n);
  if (l != NIL && nodeParent(l) != n) return false;
  if (r != NIL && nodeParent(r) != n) return false;
  if (nodeSize(n) != 1 + nodeSize(l) + nodeSize(r)) return false;
  return verifyRec(l, minK, k) && verifyRec(r, k, maxK);
}

export function splaySubtreeMinKey(root: i32): i64 {
  const m = subtreeMin(root);
  return m == NIL ? 0 : nodeKey(m);
}
