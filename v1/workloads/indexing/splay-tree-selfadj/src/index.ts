// Self-adjusting Splay Tree benchmark: split/join, order statistics, erase, and working-set locality.
// Pure Wasm 1.0 MVP, zero host imports, 100% idempotent.

import {
  NIL,
  lastFoundNode,
  lastWalkDepth,
  nodeKey,
  nodeSize,
  nodeVal,
  splayErase,
  splayFind,
  splayInsert,
  splayJoin,
  splayKth,
  splayResetPool,
  splaySplit,
  splayVerify,
  totalRotations
} from "./splay";

const SPLIT_PAIR_PTR: usize = memory.data(8);
const HOT_KEYS_PTR: usize = memory.data(16 * 8);

@inline
function fnv1aU64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

@inline
function splitmix64(s: u64): u64 {
  let z = s + 0x9E3779B97F4A7C15;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

export function benchmark(): u64 {
  let hash: u64 = 14695981039346656037;

  for (let pass: i32 = 0; pass < 3; pass++) {
    splayResetPool();
    let root: i32 = NIL;
    const nKeys: i32 = 640 + pass * 192;
    let rng: u64 = 0x517CC1B727220A95 + <u64>pass * 0x9E3779B97F4A7C15;

    // 1. Insert keys in scrambled permutation order
    for (let i: i32 = 0; i < nKeys; i++) {
      rng = splitmix64(rng);
      const key: i64 = <i64>((<u64>i * 47 + 19) ^ (rng & 3)) + 100;
      const val: u64 = rng ^ <u64>i;
      root = splayInsert(root, key, val);
    }
    if (!splayVerify(root)) return 0xDEAD0001;
    const initialCount = nodeSize(root);
    hash = fnv1aU64(hash, <u64>initialCount);

    // 2. Working-set temporal locality test: 16 hot keys probed repeatedly
    for (let hIdx: i32 = 0; hIdx < 16; hIdx++) {
      root = splayKth(root, <u32>((hIdx * 37) % <i32>initialCount));
      store<i64>(HOT_KEYS_PTR + <usize>hIdx * 8, nodeKey(root));
    }

    let hotDepthSum: u64 = 0;
    for (let q: i32 = 0; q < 2048; q++) {
      rng = splitmix64(rng);
      let queryKey: i64 = 0;
      if ((q & 7) != 0) {
        // 87.5% working-set hot hit
        const hIdx = <i32>(rng & 15);
        queryKey = load<i64>(HOT_KEYS_PTR + <usize>hIdx * 8);
        root = splayFind(root, queryKey);
        if (lastFoundNode == NIL) return 0xDEAD0002;
        hotDepthSum += <u64>lastWalkDepth;
        hash = fnv1aU64(hash, nodeVal(root));
      } else {
        // 12.5% cold probe (mix of hits and misses)
        queryKey = <i64>(rng % 40000);
        root = splayFind(root, queryKey);
        hash = fnv1aU64(hash, lastFoundNode != NIL ? nodeVal(root) : <u64>nodeKey(root));
      }
    }
    // Working set of 16 keys should keep average hot walk depth well below tree size
    if (hotDepthSum == 0 || hotDepthSum > 2048 * 16) return 0xDEAD0003;

    // 3. Split around median key and verify both halves, then join back
    root = splayKth(root, initialCount >> 1);
    const pivotKey = nodeKey(root);
    splaySplit(root, pivotKey, SPLIT_PAIR_PTR);
    const leftTree = load<i32>(SPLIT_PAIR_PTR);
    const rightTree = load<i32>(SPLIT_PAIR_PTR + 4);
    if (!splayVerify(leftTree) || !splayVerify(rightTree)) return 0xDEAD0004;
    if (nodeSize(leftTree) + nodeSize(rightTree) != initialCount) return 0xDEAD0005;

    root = splayJoin(leftTree, rightTree);
    if (!splayVerify(root) || nodeSize(root) != initialCount) return 0xDEAD0006;

    // 4. Erase every 4th order-statistic key, verify, and reinsert
    const eraseCount = initialCount >> 2;
    for (let e: u32 = 0; e < eraseCount; e++) {
      root = splayKth(root, (e * 3) % nodeSize(root));
      const kDel = nodeKey(root);
      root = splayErase(root, kDel);
    }
    if (!splayVerify(root) || nodeSize(root) != initialCount - eraseCount) return 0xDEAD0007;

    for (let e: u32 = 0; e < eraseCount; e++) {
      const kNew: i64 = 1000000 + <i64>e * 13 + <i64>pass;
      root = splayInsert(root, kNew, <u64>kNew * 31);
    }
    if (!splayVerify(root) || nodeSize(root) != initialCount) return 0xDEAD0008;

    hash = fnv1aU64(hash, hotDepthSum);
    hash = fnv1aU64(hash, totalRotations);
    hash = fnv1aU64(hash, <u64>nodeKey(root));
  }

  return hash;
}
