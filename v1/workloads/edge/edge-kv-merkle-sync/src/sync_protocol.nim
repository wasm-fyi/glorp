{.push checks: off.}

import b3hash
import kv_store
import merkle16

const
  MAX_SYNC_RANGES* = 1024

type
  SyncRange* = object
    startBucket*: int32
    endBucket*: int32 # inclusive

  SyncStats* = object
    nodesInspected*: uint32
    hashesExchanged*: uint32
    divergentBuckets*: uint32
    rangesEmitted*: uint32
    keysCompared*: uint32
    keysTransferred*: uint32
    bytesExchanged*: uint32

  SyncWorkspace* = object
    ranges*: array[MAX_SYNC_RANGES, SyncRange]
    rangeCount*: int32
    divBuckets*: array[NUM_BUCKETS, int32]
    divCount*: int32

proc appendBucketToRanges(ws: var SyncWorkspace; b: int32) =
  if ws.divCount < NUM_BUCKETS:
    ws.divBuckets[ws.divCount] = b
    ws.divCount += 1
  if ws.rangeCount > 0 and ws.ranges[ws.rangeCount - 1].endBucket + 1 == b:
    ws.ranges[ws.rangeCount - 1].endBucket = b
  elif ws.rangeCount < MAX_SYNC_RANGES:
    ws.ranges[ws.rangeCount].startBucket = b
    ws.ranges[ws.rangeCount].endBucket = b
    ws.rangeCount += 1

proc findDivergentRanges*(
  treeA, treeB: Merkle16Tree;
  ws: var SyncWorkspace;
  stats: var SyncStats
) =
  ws.rangeCount = 0
  ws.divCount = 0

  stats.nodesInspected += 1
  stats.hashesExchanged += 1
  if hashEq(treeA.nodes[L0_OFFSET], treeB.nodes[L0_OFFSET]):
    return

  # Level 1 (16 children of root)
  for i1 in 0 ..< 16'i32:
    let idx1 = L1_OFFSET + i1
    stats.nodesInspected += 1
    stats.hashesExchanged += 1
    if hashEq(treeA.nodes[idx1], treeB.nodes[idx1]):
      continue

    # Level 2 (16 children of node i1)
    for c2 in 0 ..< 16'i32:
      let i2 = i1 * 16 + c2
      let idx2 = L2_OFFSET + i2
      stats.nodesInspected += 1
      stats.hashesExchanged += 1
      if hashEq(treeA.nodes[idx2], treeB.nodes[idx2]):
        continue

      # Level 3 (16 leaf buckets of node i2)
      for c3 in 0 ..< 16'i32:
        let b = i2 * 16 + c3
        let idx3 = L3_OFFSET + b
        stats.nodesInspected += 1
        stats.hashesExchanged += 1
        if not hashEq(treeA.nodes[idx3], treeB.nodes[idx3]):
          stats.divergentBuckets += 1
          appendBucketToRanges(ws, b)

  stats.rangesEmitted += uint32(ws.rangeCount)

proc syncBucketOneWay(src: KvStore; dst: var KvStore; bucketIdx: int32; stats: var SyncStats) =
  var cur = src.bucketHead[bucketIdx]
  while cur >= 0:
    stats.keysCompared += 1
    # Metadata digest header: keyHash(8) + version(8) + valDigest(16) + tombstone(1) = 33 bytes
    stats.bytesExchanged += 33'u32
    var e = src.entries[cur]
    if kvPutRaw(
      dst,
      e.keyHash,
      addr e.keyBytes[0], int(e.keyLen),
      addr e.valBytes[0], int(e.valLen),
      e.valDigest,
      e.version,
      e.tombstone
    ):
      stats.keysTransferred += 1
      stats.bytesExchanged += uint32(e.keyLen) + uint32(e.valLen)
    cur = e.nextInBucket

proc syncBidirectional*(
  storeA: var KvStore; treeA: var Merkle16Tree;
  storeB: var KvStore; treeB: var Merkle16Tree;
  ws: var SyncWorkspace
): SyncStats =
  var stats: SyncStats
  discard merkleUpdateDirty(treeA, storeA)
  discard merkleUpdateDirty(treeB, storeB)

  findDivergentRanges(treeA, treeB, ws, stats)

  for rIdx in 0 ..< ws.rangeCount:
    let rng = ws.ranges[rIdx]
    for b in rng.startBucket .. rng.endBucket:
      syncBucketOneWay(storeA, storeB, b, stats)
      syncBucketOneWay(storeB, storeA, b, stats)

  discard merkleUpdateDirty(treeA, storeA)
  discard merkleUpdateDirty(treeB, storeB)
  stats
