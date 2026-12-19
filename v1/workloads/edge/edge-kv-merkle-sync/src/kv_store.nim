{.push checks: off.}

import b3hash

const
  NUM_BUCKETS* = 4096      # 16^3 leaf buckets
  BUCKET_MASK* = 4095'u64
  MAX_ENTRIES* = 8192
  MAX_BUCKET_ITEMS* = 32
  KEY_CAP* = 24
  VAL_CAP* = 48

type
  KvEntry* = object
    keyHash*: uint64
    version*: uint64
    valDigest*: Hash128
    keyBytes*: array[KEY_CAP, uint8]
    valBytes*: array[VAL_CAP, uint8]
    keyLen*: uint8
    valLen*: uint8
    tombstone*: uint8
    inUse*: uint8
    nextInBucket*: int32

  KvStore* = object
    entries*: array[MAX_ENTRIES, KvEntry]
    entryCount*: int32
    bucketHead*: array[NUM_BUCKETS, int32]
    bucketSize*: array[NUM_BUCKETS, uint16]
    dirty*: array[NUM_BUCKETS, uint8]

proc fnv1a64Key*(key: ptr uint8; len: int): uint64 =
  var h = 14695981039346656037'u64
  for i in 0 ..< len:
    h = h xor uint64(cast[ptr UncheckedArray[uint8]](key)[i])
    h *= 1099511628211'u64
  h

proc kvInit*(s: var KvStore) =
  s.entryCount = 0
  for b in 0 ..< NUM_BUCKETS:
    s.bucketHead[b] = -1'i32
    s.bucketSize[b] = 0'u16
    s.dirty[b] = 1'u8

proc kvMarkAllClean*(s: var KvStore) =
  for b in 0 ..< NUM_BUCKETS:
    s.dirty[b] = 0'u8

proc copyBytes(dst, src: ptr uint8; n: int) {.inline.} =
  let d = cast[ptr UncheckedArray[uint8]](dst)
  let s = cast[ptr UncheckedArray[uint8]](src)
  for i in 0 ..< n:
    d[i] = s[i]

proc keysMatch(e: KvEntry; key: ptr uint8; keyLen: int): bool {.inline.} =
  if int(e.keyLen) != keyLen: return false
  let k = cast[ptr UncheckedArray[uint8]](key)
  for i in 0 ..< keyLen:
    if e.keyBytes[i] != k[i]: return false
  true

proc kvPutRaw*(
  s: var KvStore;
  keyHash: uint64;
  key: ptr uint8; keyLen: int;
  val: ptr uint8; valLen: int;
  valDigest: Hash128;
  version: uint64;
  tombstone: uint8
): bool =
  let bIdx = int32(keyHash and BUCKET_MASK)
  var cur = s.bucketHead[bIdx]
  while cur >= 0:
    if s.entries[cur].keyHash == keyHash and keysMatch(s.entries[cur], key, keyLen):
      # LWW conflict resolution: higher version wins; on exact tie, tombstone loses (add-wins).
      if version > s.entries[cur].version or
         (version == s.entries[cur].version and tombstone < s.entries[cur].tombstone):
        s.entries[cur].version = version
        s.entries[cur].tombstone = tombstone
        let vl = if valLen > int(VAL_CAP): int(VAL_CAP) else: valLen
        s.entries[cur].valLen = uint8(vl)
        if vl > 0 and val != nil:
          copyBytes(addr s.entries[cur].valBytes[0], val, vl)
        s.entries[cur].valDigest = valDigest
        s.dirty[bIdx] = 1'u8
        return true
      return false
    cur = s.entries[cur].nextInBucket

  if s.entryCount >= MAX_ENTRIES:
    return false

  let idx = s.entryCount
  s.entryCount += 1
  let kl = if keyLen > int(KEY_CAP): int(KEY_CAP) else: keyLen
  let vl = if valLen > int(VAL_CAP): int(VAL_CAP) else: valLen

  s.entries[idx].keyHash = keyHash
  s.entries[idx].version = version
  s.entries[idx].tombstone = tombstone
  s.entries[idx].inUse = 1'u8
  s.entries[idx].keyLen = uint8(kl)
  s.entries[idx].valLen = uint8(vl)
  if kl > 0 and key != nil:
    copyBytes(addr s.entries[idx].keyBytes[0], key, kl)
  if vl > 0 and val != nil:
    copyBytes(addr s.entries[idx].valBytes[0], val, vl)
  s.entries[idx].valDigest = valDigest
  s.entries[idx].nextInBucket = s.bucketHead[bIdx]
  s.bucketHead[bIdx] = idx
  s.bucketSize[bIdx] = s.bucketSize[bIdx] + 1'u16
  s.dirty[bIdx] = 1'u8
  true

proc kvPut*(s: var KvStore; key: ptr uint8; keyLen: int; val: ptr uint8; valLen: int; version: uint64; tombstone: uint8): bool =
  let kh = fnv1a64Key(key, keyLen)
  var vd: Hash128
  if tombstone != 0'u8 or valLen <= 0:
    zeroHash(vd)
  else:
    b3Hash128(val, valLen, vd)
  kvPutRaw(s, kh, key, keyLen, val, valLen, vd, version, tombstone)

proc kvPutWithBucketHint*(
  s: var KvStore;
  bucketIdx: int32;
  key: ptr uint8; keyLen: int;
  val: ptr uint8; valLen: int;
  version: uint64;
  tombstone: uint8
): bool =
  ## Forces keyHash low 12 bits to match `bucketIdx` for localized range-burst testing.
  let raw = fnv1a64Key(key, keyLen)
  let kh = (raw and (not BUCKET_MASK)) or (uint64(bucketIdx) and BUCKET_MASK)
  var vd: Hash128
  if tombstone != 0'u8 or valLen <= 0:
    zeroHash(vd)
  else:
    b3Hash128(val, valLen, vd)
  kvPutRaw(s, kh, key, keyLen, val, valLen, vd, version, tombstone)

proc kvComputeBucketHash*(s: var KvStore; bucketIdx: int32; outH: var Hash128) =
  var ids: array[MAX_BUCKET_ITEMS, int32]
  var cnt = 0'i32
  var cur = s.bucketHead[bucketIdx]
  while cur >= 0 and cnt < MAX_BUCKET_ITEMS:
    ids[cnt] = cur
    cnt += 1
    cur = s.entries[cur].nextInBucket

  # Deterministic insertion sort by (keyHash, keyLen, keyBytes)
  for i in 1 ..< cnt:
    let kIdx = ids[i]
    let kh = s.entries[kIdx].keyHash
    var j = i - 1
    while j >= 0 and s.entries[ids[j]].keyHash > kh:
      ids[j + 1] = ids[j]
      j -= 1
    ids[j + 1] = kIdx

  var h: Blake3Hasher
  blake3Init(addr h)
  var tag = [0x00'u8, uint8(bucketIdx and 0xff), uint8((bucketIdx shr 8) and 0xff)]
  blake3Update(addr h, addr tag[0], csize_t(3))

  for i in 0 ..< cnt:
    let eIdx = ids[i]
    blake3Update(addr h, addr s.entries[eIdx].keyHash, csize_t(8))
    blake3Update(addr h, addr s.entries[eIdx].version, csize_t(8))
    blake3Update(addr h, addr s.entries[eIdx].tombstone, csize_t(1))
    blake3Update(addr h, addr s.entries[eIdx].keyLen, csize_t(1))
    if s.entries[eIdx].keyLen > 0'u8:
      blake3Update(addr h, addr s.entries[eIdx].keyBytes[0], csize_t(s.entries[eIdx].keyLen))
    blake3Update(addr h, addr s.entries[eIdx].valDigest[0], csize_t(16))

  blake3Finalize(addr h, addr outH[0], csize_t(16))
