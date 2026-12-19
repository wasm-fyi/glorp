import codec_base85

proc glorp_heap_reset() {.importc.}

type
  CodecRunner = proc(data: openArray[uint8]): (bool, uint64) {.nimcall.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc xorshift32(s: var uint32): uint32 {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 17)
  x = x xor (x shl 5)
  s = x
  x

proc makeFrame(n: int; seed: uint32; zeroRuns: bool): seq[uint8] =
  result = newSeq[uint8](n)
  var rng = seed
  var i = 0
  while i < n:
    if zeroRuns and (i mod 32) < 8 and i + 4 <= n:
      # Inject all-zero and all-space 4-byte blocks to exercise 'z' and 'y' shortcuts
      let fill = if ((i div 32) and 1) == 0: 0x00'u8 else: 0x20'u8
      for k in 0 .. 3:
        result[i + k] = fill
      i += 4
    else:
      let r = xorshift32(rng)
      result[i] = uint8((r shr 16) and 0xFF'u32)
      inc i

proc runZ85Roundtrip(data: openArray[uint8]): (bool, uint64) =
  let enc = encodeZ85(data)
  let dec = decodeZ85(enc)
  if dec.status != csOk or dec.bytes.len != data.len:
    return (false, 0xDEAD0001'u64)
  var h = 14695981039346656037'u64
  h = fnv64(h, uint64(enc.len))
  for i in 0 ..< enc.len:
    h = fnv64(h, uint64(ord(enc[i])))
  for i in 0 ..< data.len:
    if dec.bytes[i] != data[i]:
      return (false, 0xDEAD0002'u64)
    h = fnv64(h, uint64(dec.bytes[i]))
  (true, h)

proc runAscii85Roundtrip(data: openArray[uint8]): (bool, uint64) =
  let enc = encodeAscii85(data, framed = true, useY = true)
  let dec = decodeAscii85(enc, requireFraming = true)
  if dec.status != csOk or dec.bytes.len != data.len:
    return (false, 0xDEAD0003'u64)
  var h = 14695981039346656037'u64
  h = fnv64(h, uint64(enc.len))
  for i in 0 ..< enc.len:
    h = fnv64(h, uint64(ord(enc[i])))
  for i in 0 ..< data.len:
    if dec.bytes[i] != data[i]:
      return (false, 0xDEAD0004'u64)
    h = fnv64(h, uint64(dec.bytes[i]))
  (true, h)

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  var h = 14695981039346656037'u64
  let runners: array[2, CodecRunner] = [runZ85Roundtrip, runAscii85Roundtrip]

  # Z85 (4-byte aligned frames) + Ascii85 (aligned + unaligned tails + 'z'/'y' runs)
  let z85Lengths = [256, 1024, 4096]
  for idx, n in z85Lengths:
    let frame = makeFrame(n, 0x13572468'u32 + uint32(idx * 97), zeroRuns = true)
    let (ok, sub) = runners[0](frame)
    if not ok:
      return sub
    h = fnv64(h, sub)

  let a85Lengths = [257, 1025, 2046, 4099]
  for idx, n in a85Lengths:
    let frame = makeFrame(n, 0xCAFEBABE'u32 + uint32(idx * 131), zeroRuns = true)
    let (ok, sub) = runners[1](frame)
    if not ok:
      return sub
    h = fnv64(h, sub)

  # Boundary and overflow protection tests:
  # Max valid Ascii85 quintuplet: "s8W-!" == 0xFFFFFFFF
  let maxValid = decodeAscii85("<~s8W-!~>", requireFraming = true)
  if maxValid.status != csOk or maxValid.bytes != @[0xFF'u8, 0xFF'u8, 0xFF'u8, 0xFF'u8]:
    return 0xDEAD0010'u64
  h = fnv64(h, uint64(ord(maxValid.status)))

  # Overflow quintuplets (> 2^32 - 1) MUST be rejected
  let a85Overflow = decodeAscii85("<~s8W-\"~>", requireFraming = true)
  let a85MaxChars = decodeAscii85("<~uuuuu~>", requireFraming = true)
  let z85Overflow = decodeZ85("#####")
  let a85BadZ = decodeAscii85("<~abzde~>", requireFraming = true)
  let a85Tail1 = decodeAscii85("<~a~>", requireFraming = true)

  if a85Overflow.status != csOverflow or
     a85MaxChars.status != csOverflow or
     z85Overflow.status != csOverflow or
     a85BadZ.status != csMisplacedShortcut or
     a85Tail1.status != csInvalidLength:
    return 0xDEAD0020'u64

  h = fnv64(h, uint64(ord(a85Overflow.status)))
  h = fnv64(h, uint64(ord(a85MaxChars.status)))
  h = fnv64(h, uint64(ord(z85Overflow.status)))
  h = fnv64(h, uint64(ord(a85BadZ.status)))
  h = fnv64(h, uint64(ord(a85Tail1.status)))
  h
