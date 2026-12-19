{.pragma: myHeader, header: "xoodoo_simd.h".}

proc xoodooPermute(state: ptr uint8) {.importc: "xoodoo_permute_simd", myHeader.}
proc bulkCopy(dst: pointer, src: pointer, n: csize_t) {.importc: "xoodoo_bulk_copy", myHeader.}
proc bulkZero(dst: pointer, n: csize_t) {.importc: "xoodoo_bulk_zero", myHeader.}

const
  R_HASH* = 16
  R_KIN*  = 44
  R_KOUT* = 24
  L_RATCHET* = 16

type
  CyclistPhase* = enum
    cpUp, cpDown

  CyclistMode* = enum
    cmHash, cmKeyed

  Cyclist* = object
    state*: array[48, uint8]
    phase*: CyclistPhase
    mode*: CyclistMode
    rAbsorb*: int
    rSqueeze*: int

proc up(c: var Cyclist, output: ptr uint8, outLen: int, cu: uint8) =
  if c.mode != cmHash:
    c.state[47] = c.state[47] xor cu
  xoodooPermute(addr c.state[0])
  c.phase = cpUp
  if outLen > 0 and output != nil:
    bulkCopy(output, addr c.state[0], csize_t(outLen))

proc down(c: var Cyclist, input: ptr uint8, inLen: int, cd: uint8) =
  let inp = cast[ptr UncheckedArray[uint8]](input)
  for i in 0 ..< inLen:
    c.state[i] = c.state[i] xor inp[i]
  c.state[inLen] = c.state[inLen] xor 0x01'u8
  if c.mode == cmHash:
    c.state[47] = c.state[47] xor (cd and 0x01'u8)
  else:
    c.state[47] = c.state[47] xor cd
  c.phase = cpDown

proc absorbAny(c: var Cyclist, input: ptr uint8, inLen: int, r: int, cd: uint8) =
  var curCd = cd
  var offset = 0
  let inp = cast[ptr UncheckedArray[uint8]](input)
  while true:
    if c.phase != cpUp:
      up(c, nil, 0, 0x00'u8)
    let rem = inLen - offset
    let split = if rem < r: rem else: r
    let ptrSlice = if split > 0: addr inp[offset] else: nil
    down(c, ptrSlice, split, curCd)
    curCd = 0x00'u8
    offset += split
    if offset >= inLen:
      break

proc squeezeAny(c: var Cyclist, output: ptr uint8, outLen: int, cu: uint8) =
  var curCu = cu
  let outp = cast[ptr UncheckedArray[uint8]](output)
  var firstLen = if outLen < c.rSqueeze: outLen else: c.rSqueeze
  up(c, output, firstLen, curCu)
  var offset = firstLen
  while offset < outLen:
    down(c, nil, 0, 0x00'u8)
    let rem = outLen - offset
    let chunk = if rem < c.rSqueeze: rem else: c.rSqueeze
    up(c, addr outp[offset], chunk, 0x00'u8)
    offset += chunk

proc cyclistInitHash*(c: var Cyclist) =
  bulkZero(addr c.state[0], 48)
  c.phase = cpUp
  c.mode = cmHash
  c.rAbsorb = R_HASH
  c.rSqueeze = R_HASH

proc cyclistInitKeyed*(c: var Cyclist, key: openArray[uint8], id: openArray[uint8]) =
  bulkZero(addr c.state[0], 48)
  c.phase = cpUp
  c.mode = cmKeyed
  c.rAbsorb = R_KIN
  c.rSqueeze = R_KOUT

  var buf: array[44, uint8]
  let klen = key.len
  let idlen = id.len
  if klen > 0:
    bulkCopy(addr buf[0], unsafeAddr key[0], csize_t(klen))
  if idlen > 0:
    bulkCopy(addr buf[klen], unsafeAddr id[0], csize_t(idlen))
  buf[klen + idlen] = uint8(idlen)
  absorbAny(c, addr buf[0], klen + idlen + 1, R_KIN, 0x02'u8)

proc cyclistAbsorb*(c: var Cyclist, data: openArray[uint8]) =
  let p = if data.len > 0: unsafeAddr data[0] else: nil
  absorbAny(c, p, data.len, c.rAbsorb, 0x03'u8)

proc cyclistSqueeze*(c: var Cyclist, output: var openArray[uint8]) =
  let p = if output.len > 0: addr output[0] else: nil
  squeezeAny(c, p, output.len, 0x40'u8)

proc cyclistRatchet*(c: var Cyclist) =
  var tmp: array[L_RATCHET, uint8]
  squeezeAny(c, addr tmp[0], L_RATCHET, 0x10'u8)
  absorbAny(c, addr tmp[0], L_RATCHET, c.rAbsorb, 0x00'u8)

proc crypt(c: var Cyclist, input: ptr uint8, output: ptr uint8, length: int, decrypt: bool) =
  var cu = 0x80'u8
  var offset = 0
  let inp = cast[ptr UncheckedArray[uint8]](input)
  let outp = cast[ptr UncheckedArray[uint8]](output)
  var pblk: array[R_KOUT, uint8]
  while true:
    let rem = length - offset
    let split = if rem < R_KOUT: rem else: R_KOUT
    up(c, nil, 0, cu)
    cu = 0x00'u8
    for i in 0 ..< split:
      let b = inp[offset + i] xor c.state[i]
      outp[offset + i] = b
      pblk[i] = if decrypt: b else: inp[offset + i]
    down(c, addr pblk[0], split, 0x00'u8)
    offset += split
    if offset >= length:
      break

proc xoodyakHash*(msg: openArray[uint8], digest: var array[32, uint8]) =
  var c: Cyclist
  cyclistInitHash(c)
  cyclistAbsorb(c, msg)
  cyclistSqueeze(c, digest)

proc xoodyakEncrypt*(
  key: openArray[uint8],
  nonce: openArray[uint8],
  ad: openArray[uint8],
  pt: ptr uint8,
  ct: ptr uint8,
  ptLen: int,
  tag: var array[16, uint8]
) =
  var c: Cyclist
  var emptyId: array[0, uint8]
  cyclistInitKeyed(c, key, emptyId)
  cyclistAbsorb(c, nonce)
  cyclistAbsorb(c, ad)
  crypt(c, pt, ct, ptLen, false)
  cyclistSqueeze(c, tag)

proc xoodyakDecrypt*(
  key: openArray[uint8],
  nonce: openArray[uint8],
  ad: openArray[uint8],
  ct: ptr uint8,
  pt: ptr uint8,
  ctLen: int,
  tag: array[16, uint8]
): bool =
  var c: Cyclist
  var emptyId: array[0, uint8]
  cyclistInitKeyed(c, key, emptyId)
  cyclistAbsorb(c, nonce)
  cyclistAbsorb(c, ad)
  crypt(c, ct, pt, ctLen, true)
  var calcTag: array[16, uint8]
  cyclistSqueeze(c, calcTag)
  var diff = 0'u8
  for i in 0 ..< 16:
    diff = diff or (calcTag[i] xor tag[i])
  result = (diff == 0'u8)
