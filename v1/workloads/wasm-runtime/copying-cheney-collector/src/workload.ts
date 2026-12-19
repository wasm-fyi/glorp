import {
  allocObj,
  collect,
  getObjMeta,
  getPtrField,
  getRoot,
  getScalarField,
  inFromSpace,
  popRoots,
  pushRoot,
  resetCollector,
  setPtrField,
  setRoot,
  setScalarField,
  statAllocObjs,
  statCollections,
  statEvacuatedBytes,
  statEvacuatedObjs,
  statForwardHits,
  fromBase,
} from "./cheney";

const TAG_NODE: u32 = 1;
const TAG_LEAF: u32 = 2;
const TAG_CYCLE: u32 = 3;
const TAG_BLOB: u32 = 4;

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function verifyCheneyKat(): bool {
  // 1. Diamond DAG sharing test: two roots share a common child
  const shared = allocObj(TAG_LEAF, 0, 2, 0x1111);
  if (shared == 0) return false;
  setScalarField(shared, 0, 42);
  setScalarField(shared, 1, 99);
  const rShared = pushRoot(shared);

  const left = allocObj(TAG_NODE, 1, 1, 0x2222);
  setPtrField(left, 0, getRoot(rShared));
  setScalarField(left, 0, 100);
  const rLeft = pushRoot(left);

  const right = allocObj(TAG_NODE, 1, 1, 0x3333);
  setPtrField(right, 0, getRoot(rShared));
  setScalarField(right, 0, 200);
  const rRight = pushRoot(right);

  // Drop direct root to shared so it is only reachable via left and right
  setRoot(rShared, 0);

  // 2. 3-node cycle A -> B -> C -> A
  const cA = allocObj(TAG_CYCLE, 1, 1, 0xA001);
  const rA = pushRoot(cA);
  const cB = allocObj(TAG_CYCLE, 1, 1, 0xB002);
  const rB = pushRoot(cB);
  const cC = allocObj(TAG_CYCLE, 1, 1, 0xC003);
  setPtrField(getRoot(rA), 0, cB);
  setPtrField(getRoot(rB), 0, cC);
  setPtrField(cC, 0, getRoot(rA));
  setScalarField(getRoot(rA), 0, 7);
  setScalarField(getRoot(rB), 0, 11);
  setScalarField(cC, 0, 13);
  // Keep only rA rooted
  setRoot(rB, 0);

  collect();

  const newLeft = getRoot(rLeft);
  const newRight = getRoot(rRight);
  if (!inFromSpace(newLeft) || !inFromSpace(newRight)) return false;

  const s1 = getPtrField(newLeft, 0);
  const s2 = getPtrField(newRight, 0);
  if (s1 == 0 || s1 != s2) return false;
  if (getScalarField(s1, 0) != 42 || getScalarField(s1, 1) != 99) return false;

  const newA = getRoot(rA);
  const newB = getPtrField(newA, 0);
  const newC = getPtrField(newB, 0);
  if (getPtrField(newC, 0) != newA) return false;
  if (getScalarField(newA, 0) != 7 || getScalarField(newB, 0) != 11 || getScalarField(newC, 0) != 13) {
    return false;
  }

  popRoots(0);
  return true;
}

function buildTree(depth: u32, seed: u32): usize {
  if (depth == 0) {
    const leaf = allocObj(TAG_LEAF, 0, 2, seed);
    if (leaf == 0) return 0;
    setScalarField(leaf, 0, seed ^ 0x55AA55AA);
    setScalarField(leaf, 1, seed * 2654435761);
    return leaf;
  }
  const left = buildTree(depth - 1, seed * 3 + 1);
  const rLeft = pushRoot(left);
  const right = buildTree(depth - 1, seed * 3 + 2);
  const rRight = pushRoot(right);

  const node = allocObj(TAG_NODE, 2, 1, seed);
  if (node != 0) {
    setPtrField(node, 0, getRoot(rLeft));
    setPtrField(node, 1, getRoot(rRight));
    setScalarField(node, 0, depth);
  }
  popRoots(rLeft);
  return node;
}

function hashTree(node: usize, h: u64, depthLimit: u32): u64 {
  if (node == 0 || depthLimit == 0) return h;
  let acc = fnv64(h, <u64>getObjMeta(node));
  acc = fnv64(acc, <u64>getScalarField(node, 0));
  const hdr = load<u32>(node);
  const nPtrs = (hdr >>> 24) & 0xFF;
  for (let i: u32 = 0; i < nPtrs; i++) {
    acc = hashTree(getPtrField(node, i), acc, depthLimit - 1);
  }
  return acc;
}

export function runCheneyBenchmark(): u64 {
  resetCollector();
  if (!verifyCheneyKat()) return 0xDEAD0001;

  let h: u64 = 14695981039346656037;

  // Keep 8 long-lived tree roots and 4 cyclic ring roots across heavy ephemeral churn
  const numTrees: usize = 8;
  const treeRootsBase = 0;
  for (let i: usize = 0; i < numTrees; i++) {
    const t = buildTree(4, 0x100 + <u32>i * 37);
    if (t == 0) return 0xDEAD0002;
    pushRoot(t);
  }

  // Build 4 cyclic 6-node rings
  for (let r: usize = 0; r < 4; r++) {
    const head = allocObj(TAG_CYCLE, 2, 2, 0x700 + <u32>r);
    const headSlot = pushRoot(head);
    let prev = getRoot(headSlot);
    for (let k: u32 = 1; k < 6; k++) {
      const pSlot = pushRoot(prev);
      const nxt = allocObj(TAG_CYCLE, 2, 2, 0x700 + <u32>r * 16 + k);
      prev = getRoot(pSlot);
      setPtrField(prev, 0, nxt);
      setPtrField(nxt, 1, prev);
      setScalarField(nxt, 0, k * 13);
      setScalarField(nxt, 1, (k ^ <u32>r) * 97);
      popRoots(pSlot);
      prev = nxt;
    }
    const curHead = getRoot(headSlot);
    setPtrField(prev, 0, curHead);
    setPtrField(curHead, 1, prev);
  }

  // Mutator rounds: allocate transient garbage blobs & subtrees, occasionally replace a live tree
  let rng: u32 = 0x13572468;
  for (let round: u32 = 0; round < 180; round++) {
    rng = rng * 1664525 + 1013904223;
    // Ephemeral garbage blobs (unreachable after scope)
    for (let g: u32 = 0; g < 10; g++) {
      const nScalars = 4 + ((rng >>> (g & 15)) & 31);
      const blob = allocObj(TAG_BLOB, 0, nScalars, round * 16 + g);
      if (blob == 0) return 0xDEAD0003;
      setScalarField(blob, 0, rng ^ g);
    }

    if ((round % 15) == 0) {
      const slot = treeRootsBase + <usize>((round / 15) % <u32>numTrees);
      const replacement = buildTree(4, rng ^ round);
      if (replacement == 0) return 0xDEAD0004;
      setRoot(slot, replacement);
    }

    // Periodically verify cyclic rings remain intact across GC flips
    if ((round % 20) == 19) {
      for (let r: usize = 0; r < 4; r++) {
        const ringHead = getRoot(numTrees + r);
        let cur = ringHead;
        for (let step: u32 = 0; step < 6; step++) {
          if (!inFromSpace(cur)) return 0xDEAD0005;
          h = fnv64(h, <u64>getObjMeta(cur));
          h = fnv64(h, <u64>getScalarField(cur, 0));
          cur = getPtrField(cur, 0);
        }
        if (cur != ringHead) return 0xDEAD0006;
      }
    }
  }

  // Force one final collection and hash all surviving trees + rings + collector stats
  collect();

  for (let i: usize = 0; i < numTrees; i++) {
    const root = getRoot(i);
    if (!inFromSpace(root)) return 0xDEAD0007;
    h = hashTree(root, h, 8);
    // Relative offset inside current from-space is 100% deterministic
    h = fnv64(h, <u64>(root - fromBase));
  }

  h = fnv64(h, <u64>statCollections);
  h = fnv64(h, <u64>statAllocObjs);
  h = fnv64(h, <u64>statEvacuatedObjs);
  h = fnv64(h, <u64>statEvacuatedBytes);
  h = fnv64(h, <u64>statForwardHits);
  return h;
}
