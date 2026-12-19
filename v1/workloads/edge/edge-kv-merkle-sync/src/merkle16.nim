{.push checks: off.}

import b3hash
import kv_store

const
  FANOUT* = 16
  L0_OFFSET* = 0
  L1_OFFSET* = 1
  L2_OFFSET* = 17
  L3_OFFSET* = 273
  TOTAL_NODES* = 4369 # 1 + 16 + 256 + 4096

type
  Merkle16Tree* = object
    nodes*: array[TOTAL_NODES, Hash128]
    l2Dirty: array[256, uint8]
    l1Dirty: array[16, uint8]
    l0Dirty: uint8

proc recomputeInternal(tree: var Merkle16Tree; parentIdx: int32; firstChildIdx: int32; depth: uint8) =
  var h: Blake3Hasher
  blake3Init(addr h)
  var prefix = [0x01'u8, depth]
  blake3Update(addr h, addr prefix[0], csize_t(2))
  for c in 0 ..< FANOUT:
    blake3Update(addr h, addr tree.nodes[firstChildIdx + c][0], csize_t(16))
  blake3Finalize(addr h, addr tree.nodes[parentIdx][0], csize_t(16))

proc merkleBuildFull*(tree: var Merkle16Tree; store: var KvStore) =
  for b in 0 ..< NUM_BUCKETS:
    kvComputeBucketHash(store, b, tree.nodes[L3_OFFSET + b])
  for p2 in 0 ..< 256'i32:
    recomputeInternal(tree, L2_OFFSET + p2, L3_OFFSET + p2 * FANOUT, 2'u8)
    tree.l2Dirty[p2] = 0'u8
  for p1 in 0 ..< 16'i32:
    recomputeInternal(tree, L1_OFFSET + p1, L2_OFFSET + p1 * FANOUT, 1'u8)
    tree.l1Dirty[p1] = 0'u8
  recomputeInternal(tree, L0_OFFSET, L1_OFFSET, 0'u8)
  tree.l0Dirty = 0'u8
  kvMarkAllClean(store)

proc merkleUpdateDirty*(tree: var Merkle16Tree; store: var KvStore): int32 =
  ## Incrementally recomputes only dirty leaf buckets and affected ancestor nodes.
  ## Returns count of leaf buckets recomputed.
  var updatedLeaves = 0'i32
  for i in 0 ..< 256: tree.l2Dirty[i] = 0'u8
  for i in 0 ..< 16: tree.l1Dirty[i] = 0'u8
  tree.l0Dirty = 0'u8

  for b in 0 ..< NUM_BUCKETS:
    if store.dirty[b] != 0'u8:
      kvComputeBucketHash(store, b, tree.nodes[L3_OFFSET + b])
      store.dirty[b] = 0'u8
      let p2 = b shr 4
      tree.l2Dirty[p2] = 1'u8
      updatedLeaves += 1

  for p2 in 0 ..< 256'i32:
    if tree.l2Dirty[p2] != 0'u8:
      recomputeInternal(tree, L2_OFFSET + p2, L3_OFFSET + p2 * FANOUT, 2'u8)
      tree.l1Dirty[p2 shr 4] = 1'u8

  for p1 in 0 ..< 16'i32:
    if tree.l1Dirty[p1] != 0'u8:
      recomputeInternal(tree, L1_OFFSET + p1, L2_OFFSET + p1 * FANOUT, 1'u8)
      tree.l0Dirty = 1'u8

  if tree.l0Dirty != 0'u8:
    recomputeInternal(tree, L0_OFFSET, L1_OFFSET, 0'u8)

  updatedLeaves

proc merkleRoot*(tree: Merkle16Tree): Hash128 {.inline.} =
  tree.nodes[L0_OFFSET]
