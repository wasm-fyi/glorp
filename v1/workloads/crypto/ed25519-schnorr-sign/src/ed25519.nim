{.push checks: off.}

import sha512
import sc25519
import ge25519

proc ed25519KeypairFromSeed*(seed: openArray[uint8], pk: var array[32, uint8], sk: var array[64, uint8]) =
  var ctx: Sha512Ctx
  var az: array[64, uint8]
  initSha512(ctx)
  update(ctx, seed)
  finalize(ctx, az)

  az[0] = az[0] and 248'u8
  az[31] = az[31] and 127'u8
  az[31] = az[31] or 64'u8

  var A: GeP3
  geScalarmultBase(A, az)
  geP3ToBytes(pk, A)

  for i in 0 ..< 32:
    sk[i] = seed[i]
    sk[32 + i] = pk[i]

proc ed25519Sign*(msg: openArray[uint8], sk: openArray[uint8], sig: var array[64, uint8]) =
  var ctx: Sha512Ctx
  var az: array[64, uint8]
  initSha512(ctx)
  update(ctx, sk.toOpenArray(0, 31))
  finalize(ctx, az)

  az[0] = az[0] and 248'u8
  az[31] = az[31] and 127'u8
  az[31] = az[31] or 64'u8

  var rHash: array[64, uint8]
  initSha512(ctx)
  update(ctx, az.toOpenArray(32, 63))
  update(ctx, msg)
  finalize(ctx, rHash)
  scReduce(rHash)

  var R: GeP3
  geScalarmultBase(R, rHash)
  var rBytes: array[32, uint8]
  geP3ToBytes(rBytes, R)
  for i in 0 ..< 32:
    sig[i] = rBytes[i]

  var hram: array[64, uint8]
  initSha512(ctx)
  update(ctx, sig.toOpenArray(0, 31))
  update(ctx, sk.toOpenArray(32, 63))
  update(ctx, msg)
  finalize(ctx, hram)
  scReduce(hram)

  var sBytes: array[32, uint8]
  scMulAdd(sBytes, hram, az, rHash)
  for i in 0 ..< 32:
    sig[32 + i] = sBytes[i]

proc ed25519Verify*(msg: openArray[uint8], pk: openArray[uint8], sig: openArray[uint8]): bool =
  if sig.len != 64 or pk.len != 32:
    return false
  # RFC 8032 Section 5.1.7: require canonical S < L
  if not scIsCanonical(sig.toOpenArray(32, 63)):
    return false

  var A: GeP3
  initGe()
  if not geFromBytesNegateVartime(A, pk):
    return false

  var h: array[64, uint8]
  var ctx: Sha512Ctx
  initSha512(ctx)
  update(ctx, sig.toOpenArray(0, 31))
  update(ctx, pk)
  update(ctx, msg)
  finalize(ctx, h)
  scReduce(h)

  var R: GeP2
  var rcheck: array[32, uint8]
  geDoubleScalarmultVartime(R, h, A, sig.toOpenArray(32, 63))
  geP2ToBytes(rcheck, R)

  var diff: uint8 = 0
  for i in 0 ..< 32:
    diff = diff or (rcheck[i] xor sig[i])
  diff == 0'u8
