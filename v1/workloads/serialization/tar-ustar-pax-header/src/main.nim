{.push checks: off.}

import ustar, pax

const
  MAX_ARCHIVE_BYTES = 32768
  MAX_ENTRIES = 16

type
  ArchiveEntry = object
    path: array[384, uint8]
    pathLen: int32
    linkpath: array[256, uint8]
    linkLen: int32
    mode: uint32
    uid: uint32
    gid: uint32
    size: uint64
    mtimeSec: uint64
    mtimeNsec: uint32
    typeflag: uint8
    xattrHash: array[32, uint8]
    xattrLen: int32
    dataOff: int32

var
  gArchiveA: array[MAX_ARCHIVE_BYTES, uint8]
  gArchiveB: array[MAX_ARCHIVE_BYTES, uint8]
  gPaxPayload: array[2048, uint8]
  gDataPool: array[8192, uint8]
  gEntriesA: array[MAX_ENTRIES, ArchiveEntry]
  gEntriesB: array[MAX_ENTRIES, ArchiveEntry]
  gGlobalPax: PaxMap
  gFilePax: PaxMap

proc fnv1a64(h: uint64, data: openArray[uint8], off: int, length: int): uint64 =
  var acc = h
  for i in 0 ..< length:
    acc = acc xor uint64(data[off + i])
    acc = acc * 0x100000001b3'u64
  acc

proc splitmix64(state: var uint64): uint64 =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc formatU64Dec(v: uint64, dst: var openArray[uint8], off: int): int =
  if v == 0'u64:
    dst[off] = uint8('0')
    return 1
  var tmp: array[24, uint8]
  var x = v
  var n = 0
  while x > 0'u64:
    tmp[n] = uint8(ord('0') + int(x mod 10'u64))
    x = x div 10'u64
    inc n
  for i in 0 ..< n:
    dst[off + i] = tmp[n - 1 - i]
  n

proc formatMtimePax(sec: uint64, nsec: uint32, dst: var openArray[uint8]): int =
  var pos = formatU64Dec(sec, dst, 0)
  if nsec > 0'u32:
    dst[pos] = uint8('.')
    inc pos
    var d = 100000000'u32
    var rem = nsec
    for _ in 0 ..< 9:
      let q = rem div d
      dst[pos] = uint8(ord('0') + int(q))
      inc pos
      rem = rem mod d
      d = d div 10'u32
  pos

proc parseMtimePax(src: openArray[uint8], length: int, sec: var uint64, nsec: var uint32): bool =
  var i = 0
  var s = 0'u64
  while i < length and src[i] != uint8('.'):
    if src[i] < uint8('0') or src[i] > uint8('9'):
      return false
    s = s * 10'u64 + uint64(src[i] - uint8('0'))
    inc i
  sec = s
  nsec = 0'u32
  if i < length and src[i] == uint8('.'):
    inc i
    var mult = 100000000'u32
    while i < length and mult > 0'u32:
      if src[i] < uint8('0') or src[i] > uint8('9'):
        return false
      nsec += uint32(src[i] - uint8('0')) * mult
      mult = mult div 10'u32
      inc i
  true

proc keyEquals(k: openArray[uint8], kLen: int, lit: string): bool =
  if kLen != lit.len:
    return false
  for i in 0 ..< kLen:
    if k[i] != uint8(lit[i]):
      return false
  true

proc setStrLit(dst: var openArray[uint8], dstLen: var int32, lit: string) =
  for i in 0 ..< lit.len:
    dst[i] = uint8(lit[i])
  dstLen = int32(lit.len)

proc padToBlock(buf: var openArray[uint8], pos: var int, byteLen: int): bool =
  let rem = byteLen mod TAR_BLOCK_SIZE
  if rem == 0:
    return true
  let pad = TAR_BLOCK_SIZE - rem
  if pos + pad > buf.len:
    return false
  for i in 0 ..< pad:
    buf[pos + i] = 0'u8
  pos += pad
  true

proc writeArchive(entries: openArray[ArchiveEntry], count: int, dataPool: openArray[uint8],
                  outBuf: var openArray[uint8], outLen: var int): bool =
  var pos = 0

  # Emit a global PAX header ('g') with archive generator metadata
  paxReset(gGlobalPax)
  var genVal: array[32, uint8]
  var genLen: int32
  setStrLit(genVal, genLen, "glorp-tar-1.0")
  if not paxSetStr(gGlobalPax, "COMMENT.generator", genVal, int(genLen)):
    return false
  var paxLen = 0
  if not encodePaxMap(gGlobalPax, gPaxPayload, paxLen):
    return false

  var ghdr: UstarHeader
  setStrLit(ghdr.name, ghdr.nameLen, "pax_global_header")
  ghdr.mode = 0o644'u32
  ghdr.size = uint64(paxLen)
  ghdr.typeflag = uint8('g')
  if pos + TAR_BLOCK_SIZE > outBuf.len: return false
  if not encodeUstarBlock(ghdr, outBuf, pos): return false
  pos += TAR_BLOCK_SIZE
  if pos + paxLen > outBuf.len: return false
  for i in 0 ..< paxLen:
    outBuf[pos + i] = gPaxPayload[i]
  pos += paxLen
  if not padToBlock(outBuf, pos, paxLen): return false

  for ei in 0 ..< count:
    let e = entries[ei]
    var hdr: UstarHeader
    hdr.mode = e.mode
    hdr.uid = e.uid
    hdr.gid = e.gid
    hdr.size = e.size
    hdr.mtime = e.mtimeSec
    hdr.typeflag = e.typeflag
    setStrLit(hdr.uname, hdr.unameLen, "builder")
    setStrLit(hdr.gname, hdr.gnameLen, "wheel")

    paxReset(gFilePax)
    var needPax = false

    if not splitUstarPath(e.path, int(e.pathLen), hdr.prefix, hdr.prefixLen, hdr.name, hdr.nameLen):
      needPax = true
      let fallback = if int(e.pathLen) < 99: int(e.pathLen) else: 99
      for k in 0 ..< fallback:
        hdr.name[k] = e.path[k]
      hdr.nameLen = int32(fallback)
      hdr.prefixLen = 0
      if not paxSetStr(gFilePax, "path", e.path, int(e.pathLen)):
        return false

    if e.linkLen > 0:
      if e.linkLen <= 100:
        for k in 0 ..< int(e.linkLen):
          hdr.linkname[k] = e.linkpath[k]
        hdr.linkLen = e.linkLen
      else:
        needPax = true
        for k in 0 ..< 99:
          hdr.linkname[k] = e.linkpath[k]
        hdr.linkLen = 99
        if not paxSetStr(gFilePax, "linkpath", e.linkpath, int(e.linkLen)):
          return false

    if e.mtimeNsec > 0'u32:
      needPax = true
      var mbuf: array[32, uint8]
      let mlen = formatMtimePax(e.mtimeSec, e.mtimeNsec, mbuf)
      if not paxSetStr(gFilePax, "mtime", mbuf, mlen):
        return false

    if e.xattrLen > 0:
      needPax = true
      if not paxSetStr(gFilePax, "SCHILY.xattr.user.hash", e.xattrHash, int(e.xattrLen)):
        return false

    if needPax:
      var fPaxLen = 0
      if not encodePaxMap(gFilePax, gPaxPayload, fPaxLen):
        return false
      var xhdr: UstarHeader
      setStrLit(xhdr.name, xhdr.nameLen, "PaxHeaders.0/entry")
      xhdr.mode = 0o644'u32
      xhdr.size = uint64(fPaxLen)
      xhdr.typeflag = uint8('x')
      if pos + TAR_BLOCK_SIZE > outBuf.len: return false
      if not encodeUstarBlock(xhdr, outBuf, pos): return false
      pos += TAR_BLOCK_SIZE
      if pos + fPaxLen > outBuf.len: return false
      for k in 0 ..< fPaxLen:
        outBuf[pos + k] = gPaxPayload[k]
      pos += fPaxLen
      if not padToBlock(outBuf, pos, fPaxLen): return false

    if pos + TAR_BLOCK_SIZE > outBuf.len: return false
    if not encodeUstarBlock(hdr, outBuf, pos): return false
    pos += TAR_BLOCK_SIZE

    if e.typeflag == uint8('0') and e.size > 0'u64:
      let sz = int(e.size)
      if pos + sz > outBuf.len: return false
      for k in 0 ..< sz:
        outBuf[pos + k] = dataPool[int(e.dataOff) + k]
      pos += sz
      if not padToBlock(outBuf, pos, sz): return false

  # Two 512-byte zero EOF blocks
  if pos + 2 * TAR_BLOCK_SIZE > outBuf.len: return false
  zeroBlock(outBuf, pos)
  zeroBlock(outBuf, pos + TAR_BLOCK_SIZE)
  pos += 2 * TAR_BLOCK_SIZE
  outLen = pos
  true

proc readArchive(src: openArray[uint8], srcLen: int, outEntries: var openArray[ArchiveEntry],
                 outCount: var int): bool =
  var pos = 0
  outCount = 0
  paxReset(gGlobalPax)
  paxReset(gFilePax)
  var hasFilePax = false

  while pos + TAR_BLOCK_SIZE <= srcLen:
    if isZeroBlock(src, pos):
      # Must have at least one more zero block or EOF
      return true

    var hdr: UstarHeader
    if not decodeUstarBlock(src, pos, hdr):
      return false
    pos += TAR_BLOCK_SIZE

    let sz = int(hdr.size)
    let blocks = (sz + TAR_BLOCK_SIZE - 1) div TAR_BLOCK_SIZE
    if pos + blocks * TAR_BLOCK_SIZE > srcLen:
      return false

    if hdr.typeflag == uint8('g'):
      if not decodePaxRecords(src, pos, sz, gGlobalPax):
        return false
      pos += blocks * TAR_BLOCK_SIZE
      continue

    if hdr.typeflag == uint8('x'):
      paxReset(gFilePax)
      if not decodePaxRecords(src, pos, sz, gFilePax):
        return false
      hasFilePax = true
      pos += blocks * TAR_BLOCK_SIZE
      continue

    if outCount >= MAX_ENTRIES:
      return false

    var e = addr outEntries[outCount]
    e.mode = hdr.mode
    e.uid = hdr.uid
    e.gid = hdr.gid
    e.size = hdr.size
    e.mtimeSec = hdr.mtime
    e.mtimeNsec = 0'u32
    e.typeflag = hdr.typeflag
    e.xattrLen = 0
    e.dataOff = int32(pos)

    # Combine prefix + '/' + name
    if hdr.prefixLen > 0:
      for k in 0 ..< int(hdr.prefixLen):
        e.path[k] = hdr.prefix[k]
      e.path[int(hdr.prefixLen)] = uint8('/')
      for k in 0 ..< int(hdr.nameLen):
        e.path[int(hdr.prefixLen) + 1 + k] = hdr.name[k]
      e.pathLen = hdr.prefixLen + 1'i32 + hdr.nameLen
    else:
      for k in 0 ..< int(hdr.nameLen):
        e.path[k] = hdr.name[k]
      e.pathLen = hdr.nameLen

    for k in 0 ..< int(hdr.linkLen):
      e.linkpath[k] = hdr.linkname[k]
    e.linkLen = hdr.linkLen

    if hasFilePax:
      for pi in 0 ..< int(gFilePax.count):
        let rec = gFilePax.items[pi]
        if keyEquals(rec.key, int(rec.keyLen), "path"):
          for k in 0 ..< int(rec.valLen):
            e.path[k] = rec.val[k]
          e.pathLen = rec.valLen
        elif keyEquals(rec.key, int(rec.keyLen), "linkpath"):
          for k in 0 ..< int(rec.valLen):
            e.linkpath[k] = rec.val[k]
          e.linkLen = rec.valLen
        elif keyEquals(rec.key, int(rec.keyLen), "mtime"):
          if not parseMtimePax(rec.val, int(rec.valLen), e.mtimeSec, e.mtimeNsec):
            return false
        elif keyEquals(rec.key, int(rec.keyLen), "SCHILY.xattr.user.hash"):
          for k in 0 ..< int(rec.valLen):
            e.xattrHash[k] = rec.val[k]
          e.xattrLen = rec.valLen
      hasFilePax = false

    inc outCount
    pos += blocks * TAR_BLOCK_SIZE

  false

proc verifyCanonicalVectors(): bool =
  # 1. Self-referential PAX length boundary check:
  # key="a" (1), val="12345" (5) -> bodyLen=9 -> 1+9=10 (2 digits) -> 2+9=11 -> "11 a=12345\n"
  var rec: PaxRecord
  rec.key[0] = uint8('a')
  rec.keyLen = 1
  for i in 0 ..< 5:
    rec.val[i] = uint8(ord('1') + i)
  rec.valLen = 5
  var tmp: array[32, uint8]
  var pos = 0
  if not formatPaxRecord(rec, tmp, pos, tmp.len): return false
  if pos != 11 or tmp[0] != uint8('1') or tmp[1] != uint8('1') or tmp[10] != uint8('\n'):
    return false

  # 2. Corrupted ustar checksum must be rejected
  var blk: array[512, uint8]
  var hdr: UstarHeader
  setStrLit(hdr.name, hdr.nameLen, "hello.txt")
  hdr.mode = 0o644'u32
  hdr.size = 5'u64
  hdr.typeflag = uint8('0')
  if not encodeUstarBlock(hdr, blk, 0): return false
  var decoded: UstarHeader
  if not decodeUstarBlock(blk, 0, decoded): return false
  blk[10] = blk[10] xor 1'u8 # corrupt name without updating checksum
  if decodeUstarBlock(blk, 0, decoded): return false

  true

proc benchmark*(): uint64 {.exportc.} =
  if not verifyCanonicalVectors():
    return 0'u64

  var checksum = 14695981039346656037'u64
  var rng = 0x5441525f55535441'u64

  for round in 0 ..< 48:
    let entryCount = 4 + (round mod 5)
    var dataOff = 0

    for ei in 0 ..< entryCount:
      var e = addr gEntriesA[ei]
      e.mode = if (ei and 1) == 0: 0o644'u32 else: 0o755'u32
      e.uid = uint32(1000 + ei)
      e.gid = 100'u32
      e.mtimeSec = 1700000000'u64 + uint64(round * 60 + ei)
      e.mtimeNsec = if (ei mod 2) == 1: uint32((splitmix64(rng) mod 999999999'u64) + 1'u64) else: 0'u32

      # Mix short paths, ustar prefix+name split paths (~180 chars), and long PAX paths (~310 chars)
      let pmode = (round + ei) mod 3
      var plen = 0
      if pmode == 0:
        let segs = 2
        for s in 0 ..< segs:
          for c in 0 ..< 8:
            e.path[plen] = uint8(ord('a') + int((splitmix64(rng) + uint64(c)) mod 26'u64))
            inc plen
          if s + 1 < segs:
            e.path[plen] = uint8('/')
            inc plen
      elif pmode == 1:
        # 180-byte path with '/' split fitting ustar prefix(<=155)+name(<=100)
        for c in 0 ..< 110:
          e.path[plen] = uint8(ord('a') + int((c + ei) mod 26))
          inc plen
        e.path[plen] = uint8('/')
        inc plen
        for c in 0 ..< 69:
          e.path[plen] = uint8(ord('0') + int((c + round) mod 10))
          inc plen
      else:
        # 310-byte path requiring PAX extended header
        for seg in 0 ..< 10:
          for c in 0 ..< 30:
            e.path[plen] = uint8(ord('a') + int((splitmix64(rng) + uint64(seg + c)) mod 26'u64))
            inc plen
          if seg < 9:
            e.path[plen] = uint8('/')
            inc plen
      e.pathLen = int32(plen)

      if ei == entryCount - 1:
        # Symlink with long PAX linkpath
        e.typeflag = uint8('2')
        e.size = 0'u64
        let lLen = 140 + (round mod 64)
        for c in 0 ..< lLen:
          e.linkpath[c] = if (c mod 20) == 19: uint8('/') else: uint8(ord('a') + ((c + round) mod 26))
        e.linkLen = int32(lLen)
      else:
        e.typeflag = uint8('0')
        e.linkLen = 0
        let fsz = 128 + int((splitmix64(rng) mod 640'u64))
        e.size = uint64(fsz)
        e.dataOff = int32(dataOff)
        for b in 0 ..< fsz:
          gDataPool[dataOff + b] = uint8((splitmix64(rng) shr 8) and 0xff'u64)
        dataOff += fsz

      if (ei mod 2) == 0:
        for x in 0 ..< 16:
          e.xattrHash[x] = uint8(ord('a') + int((splitmix64(rng) + uint64(x)) mod 6'u64))
        e.xattrLen = 16
      else:
        e.xattrLen = 0

    var arcLen = 0
    if not writeArchive(gEntriesA, entryCount, gDataPool, gArchiveA, arcLen):
      return 0'u64

    var decCount = 0
    if not readArchive(gArchiveA, arcLen, gEntriesB, decCount):
      return 0'u64
    if decCount != entryCount:
      return 0'u64

    # Verify decoded metadata + payload bytes match, and check re-serialization round-trip
    for ei in 0 ..< entryCount:
      let a = addr gEntriesA[ei]
      let b = addr gEntriesB[ei]
      if a.pathLen != b.pathLen or a.size != b.size or a.mtimeSec != b.mtimeSec or
         a.mtimeNsec != b.mtimeNsec or a.typeflag != b.typeflag:
        return 0'u64
      for k in 0 ..< int(a.pathLen):
        if a.path[k] != b.path[k]: return 0'u64
      if a.typeflag == uint8('0'):
        for k in 0 ..< int(a.size):
          if gDataPool[int(a.dataOff) + k] != gArchiveA[int(b.dataOff) + k]:
            return 0'u64

    # Re-encode from decoded entries into gArchiveB and compare byte-for-byte
    var arcLenB = 0
    for ei in 0 ..< decCount:
      if gEntriesB[ei].typeflag == uint8('0'):
        let srcOff = int(gEntriesB[ei].dataOff)
        let dstOff = int(gEntriesA[ei].dataOff)
        for k in 0 ..< int(gEntriesB[ei].size):
          gDataPool[dstOff + k] = gArchiveA[srcOff + k]
        gEntriesB[ei].dataOff = int32(dstOff)
    if not writeArchive(gEntriesB, decCount, gDataPool, gArchiveB, arcLenB):
      return 0'u64
    if arcLenB != arcLen:
      return 0'u64
    for k in 0 ..< arcLen:
      if gArchiveA[k] != gArchiveB[k]:
        return 0'u64

    checksum = fnv1a64(checksum, gArchiveB, 0, arcLenB)

  checksum
