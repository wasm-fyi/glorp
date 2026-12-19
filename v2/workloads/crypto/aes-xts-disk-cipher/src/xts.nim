const
  AesBlockLen* = 16
  SectorSize* = 512

type
  AesCtx* {.importc: "struct AES_ctx", header: "aes.h".} = object
    RoundKey: array[176, uint8]

  XtsKey* = object
    ctx1*: AesCtx
    ctx2*: AesCtx

proc aesInitCtx(ctx: ptr AesCtx, key: ptr uint8) {.importc: "AES_init_ctx", header: "aes.h".}
proc aesEcbEncrypt(ctx: ptr AesCtx, buf: ptr uint8) {.importc: "AES_ECB_encrypt", header: "aes.h".}
proc aesEcbDecrypt(ctx: ptr AesCtx, buf: ptr uint8) {.importc: "AES_ECB_decrypt", header: "aes.h".}

proc xtsXor16(dst, a, b: ptr uint8) {.importc: "xts_xor16", header: "xts_simd.h".}
proc xtsGf128MulAlpha(tweak: ptr uint8) {.importc: "xts_gf128_mul_alpha", header: "xts_simd.h".}
proc xtsBulkCopy(dst, src: pointer, n: csize_t) {.importc: "xts_bulk_copy", header: "xts_simd.h".}

proc xtsInit*(xk: var XtsKey, key32: openArray[uint8]) =
  aesInitCtx(addr xk.ctx1, unsafeAddr key32[0])
  aesInitCtx(addr xk.ctx2, unsafeAddr key32[16])

proc makeTweak(xk: var XtsKey, sectorIdx: uint64, tweak: var array[16, uint8]) =
  var v = sectorIdx
  for i in 0 ..< 8:
    tweak[i] = uint8(v and 0xff'u64)
    v = v shr 8
  for i in 8 ..< 16:
    tweak[i] = 0'u8
  aesEcbEncrypt(addr xk.ctx2, addr tweak[0])

proc xtsEncrypt*(xk: var XtsKey, sectorIdx: uint64, pt: ptr uint8, ct: ptr uint8, len: int) =
  var tweak: array[16, uint8]
  makeTweak(xk, sectorIdx, tweak)

  let fullBlocks = len div AesBlockLen
  let rem = len mod AesBlockLen
  let mainBlocks = if rem > 0: fullBlocks - 1 else: fullBlocks

  var buf: array[16, uint8]
  var off = 0
  for b in 0 ..< mainBlocks:
    let p = cast[ptr uint8](cast[uint](pt) + uint(off))
    let c = cast[ptr uint8](cast[uint](ct) + uint(off))
    xtsXor16(addr buf[0], p, addr tweak[0])
    aesEcbEncrypt(addr xk.ctx1, addr buf[0])
    xtsXor16(c, addr buf[0], addr tweak[0])
    xtsGf128MulAlpha(addr tweak[0])
    off += AesBlockLen

  if rem > 0:
    # Ciphertext stealing on partial final block (IEEE P1619)
    var tweakLast: array[16, uint8]
    xtsBulkCopy(addr tweakLast[0], addr tweak[0], 16)
    xtsGf128MulAlpha(addr tweakLast[0])

    let pPenult = cast[ptr uint8](cast[uint](pt) + uint(off))
    let cPenult = cast[ptr uint8](cast[uint](ct) + uint(off))
    let pLast = cast[ptr uint8](cast[uint](pt) + uint(off + AesBlockLen))
    let cLast = cast[ptr uint8](cast[uint](ct) + uint(off + AesBlockLen))

    var cc: array[16, uint8]
    xtsXor16(addr cc[0], pPenult, addr tweak[0])
    aesEcbEncrypt(addr xk.ctx1, addr cc[0])
    xtsXor16(addr cc[0], addr cc[0], addr tweak[0])

    # Steal first `rem` bytes into final partial ciphertext block
    xtsBulkCopy(cLast, addr cc[0], csize_t(rem))
    # Combine partial plaintext with stolen ciphertext tail
    xtsBulkCopy(addr buf[0], pLast, csize_t(rem))
    xtsBulkCopy(addr buf[rem], addr cc[rem], csize_t(AesBlockLen - rem))

    xtsXor16(addr buf[0], addr buf[0], addr tweakLast[0])
    aesEcbEncrypt(addr xk.ctx1, addr buf[0])
    xtsXor16(cPenult, addr buf[0], addr tweakLast[0])

proc xtsDecrypt*(xk: var XtsKey, sectorIdx: uint64, ct: ptr uint8, pt: ptr uint8, len: int) =
  var tweak: array[16, uint8]
  makeTweak(xk, sectorIdx, tweak)

  let fullBlocks = len div AesBlockLen
  let rem = len mod AesBlockLen
  let mainBlocks = if rem > 0: fullBlocks - 1 else: fullBlocks

  var buf: array[16, uint8]
  var off = 0
  for b in 0 ..< mainBlocks:
    let c = cast[ptr uint8](cast[uint](ct) + uint(off))
    let p = cast[ptr uint8](cast[uint](pt) + uint(off))
    xtsXor16(addr buf[0], c, addr tweak[0])
    aesEcbDecrypt(addr xk.ctx1, addr buf[0])
    xtsXor16(p, addr buf[0], addr tweak[0])
    xtsGf128MulAlpha(addr tweak[0])
    off += AesBlockLen

  if rem > 0:
    var tweakLast: array[16, uint8]
    xtsBulkCopy(addr tweakLast[0], addr tweak[0], 16)
    xtsGf128MulAlpha(addr tweakLast[0])

    let cPenult = cast[ptr uint8](cast[uint](ct) + uint(off))
    let pPenult = cast[ptr uint8](cast[uint](pt) + uint(off))
    let cLast = cast[ptr uint8](cast[uint](ct) + uint(off + AesBlockLen))
    let pLast = cast[ptr uint8](cast[uint](pt) + uint(off + AesBlockLen))

    var pp: array[16, uint8]
    xtsXor16(addr pp[0], cPenult, addr tweakLast[0])
    aesEcbDecrypt(addr xk.ctx1, addr pp[0])
    xtsXor16(addr pp[0], addr pp[0], addr tweakLast[0])

    xtsBulkCopy(pLast, addr pp[0], csize_t(rem))
    xtsBulkCopy(addr buf[0], cLast, csize_t(rem))
    xtsBulkCopy(addr buf[rem], addr pp[rem], csize_t(AesBlockLen - rem))

    xtsXor16(addr buf[0], addr buf[0], addr tweak[0])
    aesEcbDecrypt(addr xk.ctx1, addr buf[0])
    xtsXor16(pPenult, addr buf[0], addr tweak[0])
