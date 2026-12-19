{.push checks: off.}

import b3hash
import kv_store
import merkle16
import sync_protocol

var
  gStoreA: KvStore
  gStoreB: KvStore
  gTreeA: Merkle16Tree
  gTreeB: Merkle16Tree
  gCheckTree: Merkle16Tree
  gWs: SyncWorkspace

proc mix64(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 1099511628211'u64
  h

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc formatKeyVal(
  keyBuf: var array[24, uint8]; valBuf: var array[48, uint8];
  idx: uint32; salt: uint64;
  kLen: var int; vLen: var int
) =
  const pfx = [byte('k'), byte('v'), byte(':'), byte('e'), byte('d'), byte('g'), byte('e'), byte(':')]
  for i in 0 ..< 8: keyBuf[i] = pfx[i]
  var v = idx
  for d in 0 ..< 6:
    keyBuf[8 + 5 - d] = uint8(ord('0') + int(v mod 10'u32))
    v = v div 10'u32
  keyBuf[14] = uint8(':')
  for b in 0 ..< 4:
    keyBuf[15 + b] = uint8(ord('a') + int((salt shr (b * 4)) and 15'u64))
  kLen = 19

  let bodyLen = 24 + int((salt shr 24) and 15'u64)
  var s = salt
  for i in 0 ..< bodyLen:
    s = splitmix64(s)
    valBuf[i] = uint8(0x20'u64 + (s and 0x5d'u64))
  vLen = bodyLen

proc hashStats(hIn: uint64; st: SyncStats): uint64 =
  var h = hIn
  h = mix64(h, uint64(st.nodesInspected))
  h = mix64(h, uint64(st.hashesExchanged))
  h = mix64(h, uint64(st.divergentBuckets))
  h = mix64(h, uint64(st.rangesEmitted))
  h = mix64(h, uint64(st.keysCompared))
  h = mix64(h, uint64(st.keysTransferred))
  h = mix64(h, uint64(st.bytesExchanged))
  h

proc hashRoot(hIn: uint64; root: Hash128): uint64 =
  var h = hIn
  for i in 0 ..< 16:
    h = mix64(h, uint64(root[i]))
  h

proc benchmark*(): uint64 {.exportc.} =
  if not verifyBlake3Vector():
    return 0xDEAD0001'u64

  kvInit(gStoreA)
  kvInit(gStoreB)

  var keyBuf: array[24, uint8]
  var valBuf: array[48, uint8]
  var kLen, vLen: int
  var rng = 0x4D45524B4C453136'u64

  # Phase 1: Populate 3072 identical KV pairs on both replicas
  for i in 0 ..< 3072'u32:
    let salt = splitmix64(rng)
    formatKeyVal(keyBuf, valBuf, i, salt, kLen, vLen)
    let ver = 1000'u64 + uint64(i)
    discard kvPut(gStoreA, addr keyBuf[0], kLen, addr valBuf[0], vLen, ver, 0'u8)
    discard kvPut(gStoreB, addr keyBuf[0], kLen, addr valBuf[0], vLen, ver, 0'u8)

  merkleBuildFull(gTreeA, gStoreA)
  merkleBuildFull(gTreeB, gStoreB)

  if not hashEq(merkleRoot(gTreeA), merkleRoot(gTreeB)):
    return 0xDEAD0002'u64

  # Verify O(1) fast-path when identical
  let stIdentical = syncBidirectional(gStoreA, gTreeA, gStoreB, gTreeB, gWs)
  if stIdentical.nodesInspected != 1'u32 or stIdentical.rangesEmitted != 0'u32:
    return 0xDEAD0003'u64

  var checksum = 14695981039346656037'u64
  checksum = hashRoot(checksum, merkleRoot(gTreeA))

  # Phase 2: Localized hot-range write burst on Replica A across contiguous buckets 512..535
  for bOff in 0 ..< 24'i32:
    let bucket = 512'i32 + bOff
    for j in 0 ..< 4'u32:
      let salt = splitmix64(rng)
      let keyId = 5000'u32 + uint32(bOff) * 4'u32 + j
      formatKeyVal(keyBuf, valBuf, keyId, salt, kLen, vLen)
      discard kvPutWithBucketHint(gStoreA, bucket, addr keyBuf[0], kLen, addr valBuf[0], vLen, 5000'u64 + uint64(keyId), 0'u8)

  let stBurst = syncBidirectional(gStoreA, gTreeA, gStoreB, gTreeB, gWs)
  if not hashEq(merkleRoot(gTreeA), merkleRoot(gTreeB)):
    return 0xDEAD0004'u64
  # Coalescing check: 24 contiguous buckets should collapse into 1 range!
  if stBurst.divergentBuckets != 24'u32 or stBurst.rangesEmitted != 1'u32:
    return 0xDEAD0005'u64
  if stBurst.keysTransferred != 96'u32:
    return 0xDEAD0006'u64

  checksum = hashStats(checksum, stBurst)
  checksum = hashRoot(checksum, merkleRoot(gTreeA))

  # Phase 3: Multi-epoch asymmetric writes, LWW overwrites, and tombstones across both replicas
  for epoch in 0 ..< 3'u32:
    for op in 0 ..< 300'u32:
      let r = splitmix64(rng)
      let keyId = uint32(r mod 3200'u64)
      let salt = splitmix64(rng)
      formatKeyVal(keyBuf, valBuf, keyId, salt, kLen, vLen)
      let ver = 20000'u64 + uint64(epoch) * 1000'u64 + uint64(op)
      let tomb = if ((r shr 16) and 7'u64) == 0'u64: 1'u8 else: 0'u8

      if (op and 1'u32) == 0'u32:
        discard kvPut(gStoreA, addr keyBuf[0], kLen, addr valBuf[0], vLen, ver, tomb)
      else:
        discard kvPut(gStoreB, addr keyBuf[0], kLen, addr valBuf[0], vLen, ver, tomb)

      # Inject concurrent updates on same keyId with different versions to test LWW merge
      if (op mod 17'u32) == 0'u32:
        let s2 = splitmix64(rng)
        formatKeyVal(keyBuf, valBuf, keyId, s2, kLen, vLen)
        discard kvPut(gStoreA, addr keyBuf[0], kLen, addr valBuf[0], vLen, ver + 5'u64, 0'u8)

    let stEpoch = syncBidirectional(gStoreA, gTreeA, gStoreB, gTreeB, gWs)
    if not hashEq(merkleRoot(gTreeA), merkleRoot(gTreeB)):
      return 0xDEAD0007'u64

    # Verify full-rebuild matches incremental tree on both replicas
    merkleBuildFull(gCheckTree, gStoreA)
    if not hashEq(merkleRoot(gCheckTree), merkleRoot(gTreeA)):
      return 0xDEAD0008'u64

    checksum = hashStats(checksum, stEpoch)
    checksum = hashRoot(checksum, merkleRoot(gTreeA))

  checksum = mix64(checksum, uint64(gStoreA.entryCount))
  checksum = mix64(checksum, uint64(gStoreB.entryCount))
  checksum
