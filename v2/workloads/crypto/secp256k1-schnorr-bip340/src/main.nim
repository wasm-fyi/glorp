{.push checks: off.}

import bip340

proc glorp_heap_reset() {.importc.}

proc mix64(x_in: uint64): uint64 {.inline.} =
  var x = x_in + 0x9e3779b97f4a7c15'u64
  x = (x xor (x shr 30)) * 0xbf58476d1ce4e5b9'u64
  x = (x xor (x shr 27)) * 0x94d049bb133111eb'u64
  return x xor (x shr 31)

proc foldBytes(acc_in: uint64, b: openArray[uint8]): uint64 =
  var acc = acc_in
  for i in 0..<b.len:
    acc = mix64(acc xor (uint64(b[i]) shl ((i and 7) * 8)))
  return acc

proc checkOfficialBip340Vec0(): bool =
  var sk, msg, aux: array[32, uint8]
  sk[31] = 3'u8
  const expPk: array[32, uint8] = [
    0xf9'u8, 0x30, 0x8a, 0x01, 0x92, 0x58, 0xc3, 0x10,
    0x49, 0x34, 0x4f, 0x85, 0xf8, 0x9d, 0x52, 0x29,
    0xb5, 0x31, 0xc8, 0x45, 0x83, 0x6f, 0x99, 0xb0,
    0x86, 0x01, 0xf1, 0x13, 0xbc, 0xe0, 0x36, 0xf9
  ]
  const expSig: array[64, uint8] = [
    0xe9'u8, 0x07, 0x83, 0x1f, 0x80, 0x84, 0x8d, 0x10,
    0x69, 0xa5, 0x37, 0x1b, 0x40, 0x24, 0x10, 0x36,
    0x4b, 0xdf, 0x1c, 0x5f, 0x83, 0x07, 0xb0, 0x08,
    0x4c, 0x55, 0xf1, 0xce, 0x2d, 0xca, 0x82, 0x15,
    0x25, 0xf6, 0x6a, 0x4a, 0x85, 0xea, 0x8b, 0x71,
    0xe4, 0x82, 0xa7, 0x4f, 0x38, 0x2d, 0x2c, 0xe5,
    0xeb, 0xee, 0xe8, 0xfd, 0xb2, 0x17, 0x2f, 0x47,
    0x7d, 0xf4, 0x90, 0x0d, 0x31, 0x05, 0x36, 0xc0
  ]
  var ok = false
  let pk = pubkeyFromSeckey(sk, ok)
  if not ok: return false
  for i in 0..31:
    if pk[i] != expPk[i]: return false

  let sig = signBip340(msg, sk, aux, ok)
  if not ok: return false
  for i in 0..63:
    if sig[i] != expSig[i]: return false

  if not verifyBip340(msg, pk, sig): return false

  var badSig = sig
  badSig[40] = badSig[40] xor 1'u8
  if verifyBip340(msg, pk, badSig): return false
  return true

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  if not checkOfficialBip340Vec0(): return 0xdead0001'u64

  var checksum = 0x4249503334305343'u64
  var rng = 0x243f6a8885a308d3'u64

  const BATCH = 6
  var msgs: array[BATCH, array[32, uint8]]
  var pks: array[BATCH, XOnlyPk]
  var sigs: array[BATCH, Bip340Sig]

  for round in 0..<4:
    for i in 0..<BATCH:
      var sk, aux: array[32, uint8]
      for j in 0..31:
        rng = mix64(rng xor uint64(i * 32 + j + round * 257))
        sk[j] = uint8(rng and 0xff'u64)
        aux[j] = uint8((rng shr 8) and 0xff'u64)
        msgs[i][j] = uint8((rng shr 16) and 0xff'u64)
      sk[0] = sk[0] and 0x7f'u8 # keep < n
      sk[31] = sk[31] or 1'u8

      var ok = false
      pks[i] = pubkeyFromSeckey(sk, ok)
      if not ok: return 0xdead0010'u64 + uint64(round * 16 + i)
      sigs[i] = signBip340(msgs[i], sk, aux, ok)
      if not ok: return 0xdead0050'u64 + uint64(round * 16 + i)
      if not verifyBip340(msgs[i], pks[i], sigs[i]):
        return 0xdead0100'u64 + uint64(round * 16 + i)
      checksum = foldBytes(checksum, sigs[i])

    if not batchVerifyBip340(msgs, pks, sigs):
      return 0xdead0200'u64 + uint64(round)

    # Tamper one signature in batch and confirm batch verifier rejects it
    sigs[round mod BATCH][50] = sigs[round mod BATCH][50] xor 0x04'u8
    if batchVerifyBip340(msgs, pks, sigs):
      return 0xdead0300'u64 + uint64(round)

  return checksum
