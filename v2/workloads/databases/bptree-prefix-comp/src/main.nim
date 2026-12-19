{.push checks: off, boundChecks: off, overflowChecks: off.}

import page
import bptree

var gTree: BptTree

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var res = h
  var s = 0
  while s < 64:
    res = (res xor ((v shr s) and 0xFF'u64)) * 1099511628211'u64
    s += 8
  res

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc buildCompositeKey(outBuf: ptr uint8, tenant: uint32, tableTag: uint8, seqId: uint32, subId: uint32): uint32 =
  # 36-byte key with long shared hierarchical prefix:
  # "db/tenant_XXXX/tbl_Y/idx_pk/" (28 bytes) + big-endian seqId(4B) + subId(4B)
  let p = cast[ptr UncheckedArray[uint8]](outBuf)
  p[0] = uint8('d'); p[1] = uint8('b'); p[2] = uint8('/')
  p[3] = uint8('t'); p[4] = uint8('e'); p[5] = uint8('n'); p[6] = uint8('a')
  p[7] = uint8('n'); p[8] = uint8('t'); p[9] = uint8('_')
  let hex = [uint8('0'), uint8('1'), uint8('2'), uint8('3'), uint8('4'), uint8('5'), uint8('6'), uint8('7'),
             uint8('8'), uint8('9'), uint8('a'), uint8('b'), uint8('c'), uint8('d'), uint8('e'), uint8('f')]
  p[10] = hex[(tenant shr 12) and 0xF'u32]
  p[11] = hex[(tenant shr 8) and 0xF'u32]
  p[12] = hex[(tenant shr 4) and 0xF'u32]
  p[13] = hex[tenant and 0xF'u32]
  p[14] = uint8('/'); p[15] = uint8('t'); p[16] = uint8('b'); p[17] = uint8('l'); p[18] = uint8('_')
  p[19] = uint8('0') + (tableTag and 7'u8)
  p[20] = uint8('/'); p[21] = uint8('i'); p[22] = uint8('d'); p[23] = uint8('x')
  p[24] = uint8('_'); p[25] = uint8('p'); p[26] = uint8('k'); p[27] = uint8('/')
  p[28] = uint8((seqId shr 24) and 0xFF'u32)
  p[29] = uint8((seqId shr 16) and 0xFF'u32)
  p[30] = uint8((seqId shr 8) and 0xFF'u32)
  p[31] = uint8(seqId and 0xFF'u32)
  p[32] = uint8((subId shr 24) and 0xFF'u32)
  p[33] = uint8((subId shr 16) and 0xFF'u32)
  p[34] = uint8((subId shr 8) and 0xFF'u32)
  p[35] = uint8(subId and 0xFF'u32)
  36'u32

proc verifyKat(): uint64 =
  initTree(gTree)
  var kbuf: array[MaxKeyLen, uint8]

  # Insert 360 keys sharing a 28-byte prefix to force multiple leaf & inner page splits + prefix compression
  for i in 0'u32 ..< 360'u32:
    let perm = (i * 101'u32 + 17'u32) mod 360'u32
    let klen = buildCompositeKey(addr kbuf[0], 42'u32, 1'u8, perm, perm * 7'u32)
    if not insert(gTree, addr kbuf[0], klen, uint64(perm) * 1000'u64 + 9'u64):
      return 0xDEAD2001'u64

  if gTree.entryCount != 360'u32 or gTree.height < 2'u32 or gTree.stats.prefixBytesSaved == 0'u64:
    return 0xDEAD2002'u64

  # Verify every inserted key
  for i in 0'u32 ..< 360'u32:
    let klen = buildCompositeKey(addr kbuf[0], 42'u32, 1'u8, i, i * 7'u32)
    var val = 0'u64
    if not lookup(gTree, addr kbuf[0], klen, val):
      return 0xDEAD2003'u64
    if val != uint64(i) * 1000'u64 + 9'u64:
      return 0xDEAD2004'u64

  # Verify range scan [50 .. 249]
  var lowKey, highKey: array[MaxKeyLen, uint8]
  let lLen = buildCompositeKey(addr lowKey[0], 42'u32, 1'u8, 50'u32, 50'u32 * 7'u32)
  let hLen = buildCompositeKey(addr highKey[0], 42'u32, 1'u8, 249'u32, 249'u32 * 7'u32)
  var cnt = 0'u32
  var sum = 0'u64
  var ok = false
  rangeScan(gTree, addr lowKey[0], lLen, addr highKey[0], hLen, cnt, sum, ok)
  if not ok or cnt != 200'u32:
    return 0xDEAD2005'u64

  # Delete 80 keys and re-verify
  for i in 0'u32 ..< 80'u32:
    let klen = buildCompositeKey(addr kbuf[0], 42'u32, 1'u8, i * 3'u32, i * 21'u32)
    if not erase(gTree, addr kbuf[0], klen):
      return 0xDEAD2006'u64

  for i in 0'u32 ..< 80'u32:
    let klen = buildCompositeKey(addr kbuf[0], 42'u32, 1'u8, i * 3'u32, i * 21'u32)
    var val = 0'u64
    if lookup(gTree, addr kbuf[0], klen, val):
      return 0xDEAD2007'u64
  0'u64

proc runBptWorkload(): uint64 =
  initTree(gTree)
  var h = 14695981039346656037'u64
  var rng = 0x736f6d6570736575'u64
  var kbuf: array[MaxKeyLen, uint8]

  # Bulk-insert 3200 records across 8 tenants and 4 tables (heavy prefix sharing + multi-level splits)
  for i in 0'u32 ..< 3200'u32:
    let perm = (i * 499'u32 + 131'u32) mod 3200'u32
    let tenant = perm div 400'u32
    let tbl = uint8((perm div 100'u32) and 3'u32)
    let seqId = perm mod 100'u32
    let subId = uint32(splitmix64(rng) and 0xFFFF'u64)
    let klen = buildCompositeKey(addr kbuf[0], tenant, tbl, seqId, subId)
    let val = splitmix64(rng)
    discard insert(gTree, addr kbuf[0], klen, val)

  # Point lookup + update pass
  var hits = 0'u32
  var misses = 0'u32
  for q in 0'u32 ..< 2400'u32:
    let tenant = (q * 7'u32) mod 8'u32
    let tbl = uint8((q * 3'u32) mod 4'u32)
    let seqId = (q * 13'u32) mod 110'u32
    let subId = uint32(splitmix64(rng) and 0x3'u64)
    let klen = buildCompositeKey(addr kbuf[0], tenant, tbl, seqId, subId)
    var val = 0'u64
    if lookup(gTree, addr kbuf[0], klen, val):
      inc hits
      h = fnv1a64(h, val)
    else:
      inc misses
      if (q and 7'u32) == 0'u32:
        discard insert(gTree, addr kbuf[0], klen, splitmix64(rng))

  # Range scans across tenants
  var lowKey, highKey: array[MaxKeyLen, uint8]
  for tId in 0'u32 ..< 8'u32:
    let lLen = buildCompositeKey(addr lowKey[0], tId, 0'u8, 10'u32, 0'u32)
    let hLen = buildCompositeKey(addr highKey[0], tId, 2'u8, 85'u32, 0xFFFFFFFF'u32)
    var cnt = 0'u32
    var sum = 0'u64
    var ok = false
    rangeScan(gTree, addr lowKey[0], lLen, addr highKey[0], hLen, cnt, sum, ok)
    if not ok:
      return 0xDEAD2008'u64
    h = fnv1a64(h, sum)
    h = fnv1a64(h, uint64(cnt))

  h = fnv1a64(h, uint64(hits) or (uint64(misses) shl 32))
  h = fnv1a64(h, uint64(gTree.height) or (uint64(gTree.entryCount) shl 16) or (uint64(gTree.stats.splits) shl 40))
  h = fnv1a64(h, gTree.stats.prefixBytesSaved)
  h = fnv1a64(h, uint64(gTree.stats.hintLookups) or (uint64(gTree.stats.simdScans) shl 32))
  h

proc benchmark*(): uint64 {.exportc.} =
  let kat = verifyKat()
  if kat != 0'u64:
    return kat
  runBptWorkload()

{.pop.}
