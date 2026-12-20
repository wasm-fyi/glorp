{.push checks: off.}

const
  TAR_BLOCK_SIZE* = 512

type
  UstarHeader* = object
    name*: array[100, uint8]
    nameLen*: int32
    mode*: uint32
    uid*: uint32
    gid*: uint32
    size*: uint64
    mtime*: uint64
    typeflag*: uint8
    linkname*: array[100, uint8]
    linkLen*: int32
    uname*: array[32, uint8]
    unameLen*: int32
    gname*: array[32, uint8]
    gnameLen*: int32
    devmajor*: uint32
    devminor*: uint32
    prefix*: array[155, uint8]
    prefixLen*: int32

proc zeroBlock*(blk: var openArray[uint8], off: int) =
  for i in 0 ..< TAR_BLOCK_SIZE:
    blk[off + i] = 0'u8

proc writeOctal*(dst: var openArray[uint8], off: int, width: int, val: uint64) =
  # width includes trailing NUL byte
  var v = val
  for i in 0 ..< width - 1:
    let pos = off + (width - 2 - i)
    dst[pos] = uint8(ord('0') + int(v and 7'u64))
    v = v shr 3
  dst[off + width - 1] = 0'u8

proc parseOctal*(src: openArray[uint8], off: int, width: int, outVal: var uint64): bool =
  var i = 0
  while i < width and (src[off + i] == uint8(' ') or src[off + i] == 0'u8):
    inc i
  if i == width:
    outVal = 0'u64
    return true
  var acc = 0'u64
  while i < width:
    let b = src[off + i]
    if b == 0'u8 or b == uint8(' '):
      break
    if b < uint8('0') or b > uint8('7'):
      return false
    acc = (acc shl 3) or uint64(b - uint8('0'))
    inc i
  outVal = acc
  true

proc copyStrBytes*(dst: var openArray[uint8], dstOff: int, maxLen: int, src: openArray[uint8], srcLen: int) =
  let n = if srcLen < maxLen: srcLen else: maxLen
  for i in 0 ..< n:
    dst[dstOff + i] = src[i]

proc readCStr*(src: openArray[uint8], off: int, maxLen: int, dst: var openArray[uint8], outLen: var int32) =
  var n = 0
  while n < maxLen and src[off + n] != 0'u8:
    dst[n] = src[off + n]
    inc n
  outLen = int32(n)

proc splitUstarPath*(path: openArray[uint8], pathLen: int,
                     outPrefix: var array[155, uint8], outPrefixLen: var int32,
                     outName: var array[100, uint8], outNameLen: var int32): bool =
  if pathLen <= 100:
    outPrefixLen = 0
    for i in 0 ..< pathLen:
      outName[i] = path[i]
    outNameLen = int32(pathLen)
    return true
  if pathLen > 256:
    return false
  # Find a '/' split where prefix <= 155 and suffix <= 100
  var i = pathLen - 1
  while i >= 1:
    if path[i] == uint8('/'):
      let pLen = i
      let nLen = pathLen - i - 1
      if pLen > 0 and pLen <= 155 and nLen > 0 and nLen <= 100:
        for k in 0 ..< pLen:
          outPrefix[k] = path[k]
        outPrefixLen = int32(pLen)
        for k in 0 ..< nLen:
          outName[k] = path[i + 1 + k]
        outNameLen = int32(nLen)
        return true
    dec i
  false

proc encodeUstarBlock*(hdr: UstarHeader, dst: var openArray[uint8], off: int): bool =
  if off + TAR_BLOCK_SIZE > dst.len:
    return false
  zeroBlock(dst, off)

  copyStrBytes(dst, off + 0, 100, hdr.name, int(hdr.nameLen))
  writeOctal(dst, off + 100, 8, uint64(hdr.mode))
  writeOctal(dst, off + 108, 8, uint64(hdr.uid))
  writeOctal(dst, off + 116, 8, uint64(hdr.gid))
  writeOctal(dst, off + 124, 12, hdr.size)
  writeOctal(dst, off + 136, 12, hdr.mtime)
  # Checksum field initialized to 8 spaces during sum calculation
  for i in 0 ..< 8:
    dst[off + 148 + i] = uint8(' ')
  dst[off + 156] = hdr.typeflag
  copyStrBytes(dst, off + 157, 100, hdr.linkname, int(hdr.linkLen))
  # magic = "ustar\0", version = "00"
  dst[off + 257] = uint8('u')
  dst[off + 258] = uint8('s')
  dst[off + 259] = uint8('t')
  dst[off + 260] = uint8('a')
  dst[off + 261] = uint8('r')
  dst[off + 262] = 0'u8
  dst[off + 263] = uint8('0')
  dst[off + 264] = uint8('0')
  copyStrBytes(dst, off + 265, 32, hdr.uname, int(hdr.unameLen))
  copyStrBytes(dst, off + 297, 32, hdr.gname, int(hdr.gnameLen))
  writeOctal(dst, off + 329, 8, uint64(hdr.devmajor))
  writeOctal(dst, off + 337, 8, uint64(hdr.devminor))
  copyStrBytes(dst, off + 345, 155, hdr.prefix, int(hdr.prefixLen))

  var sum = 0'u32
  for i in 0 ..< TAR_BLOCK_SIZE:
    sum += uint32(dst[off + i])

  writeOctal(dst, off + 148, 7, uint64(sum))
  dst[off + 155] = uint8(' ')
  true

proc decodeUstarBlock*(src: openArray[uint8], off: int, hdr: var UstarHeader): bool =
  if off + TAR_BLOCK_SIZE > src.len:
    return false
  # Check magic "ustar"
  if src[off + 257] != uint8('u') or src[off + 258] != uint8('s') or
     src[off + 259] != uint8('t') or src[off + 260] != uint8('a') or
     src[off + 261] != uint8('r'):
    return false

  var storedSum = 0'u64
  if not parseOctal(src, off + 148, 8, storedSum):
    return false

  var calcSum = 0'u32
  for i in 0 ..< TAR_BLOCK_SIZE:
    if i >= 148 and i < 156:
      calcSum += uint32(' ')
    else:
      calcSum += uint32(src[off + i])
  if uint64(calcSum) != storedSum:
    return false

  var v: uint64
  readCStr(src, off + 0, 100, hdr.name, hdr.nameLen)
  if not parseOctal(src, off + 100, 8, v): return false
  hdr.mode = uint32(v)
  if not parseOctal(src, off + 108, 8, v): return false
  hdr.uid = uint32(v)
  if not parseOctal(src, off + 116, 8, v): return false
  hdr.gid = uint32(v)
  if not parseOctal(src, off + 124, 12, hdr.size): return false
  if not parseOctal(src, off + 136, 12, hdr.mtime): return false
  hdr.typeflag = src[off + 156]
  readCStr(src, off + 157, 100, hdr.linkname, hdr.linkLen)
  readCStr(src, off + 265, 32, hdr.uname, hdr.unameLen)
  readCStr(src, off + 297, 32, hdr.gname, hdr.gnameLen)
  if not parseOctal(src, off + 329, 8, v): return false
  hdr.devmajor = uint32(v)
  if not parseOctal(src, off + 337, 8, v): return false
  hdr.devminor = uint32(v)
  readCStr(src, off + 345, 155, hdr.prefix, hdr.prefixLen)
  true

proc isZeroBlock*(src: openArray[uint8], off: int): bool =
  for i in 0 ..< TAR_BLOCK_SIZE:
    if src[off + i] != 0'u8:
      return false
  true
