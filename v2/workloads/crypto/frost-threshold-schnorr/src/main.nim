import ristretto
import frost

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  initFrostDispatch()
  var rng = 0x9591f12057'u64
  var h = 14695981039346656037'u64

  # 1. Ristretto255 encode/decode self-check on basepoint & 7*B
  let b7 = geScalarMultBase(scFromUint(7'u32))
  let enc7 = ristrettoEncode(b7)
  let (dec7, decOk) = ristrettoDecode(enc7)
  let eqOk = decOk and ristrettoEquals(b7, dec7)
  h = fnv64(h, if eqOk: 1'u64 else: 0'u64)
  for i in 0 ..< 32: h = fnv64(h, uint64(enc7[i]))

  # 2. 3-of-5 FROST threshold Schnorr ceremony + malicious share detection
  const T = 3
  const N = 5
  var masterSecret, vssSeed, nonceSeed: Scalar
  for i in 0 ..< 32:
    masterSecret[i] = uint8(splitmix64(rng) and 0xff'u64)
    vssSeed[i] = uint8(splitmix64(rng) and 0xff'u64)
    nonceSeed[i] = uint8(splitmix64(rng) and 0xff'u64)
  masterSecret[31] = masterSecret[31] and 0x0f'u8 # < L

  var signers: array[N, SignerKey]
  var vss: array[T, GePoint]
  var groupPk: GePoint
  dealShares(masterSecret, T, N, vssSeed, signers, vss, groupPk)

  # Verify Feldman VSS commitments for all 5 participants
  var vssOk = 1'u64
  for i in 0 ..< N:
    if not verifyFeldmanShare(signers[i], vss, T):
      vssOk = 0'u64
  h = fnv64(h, vssOk)
  let gpkBytes = ristrettoEncode(groupPk)
  for i in 0 ..< 32: h = fnv64(h, uint64(gpkBytes[i]))

  var msg: array[48, uint8]
  for i in 0 ..< 48:
    msg[i] = uint8(splitmix64(rng) shr 16)

  # Subset A = {signer 0, signer 2, signer 4}: test malicious share at index 1
  var subA = [signers[0], signers[2], signers[4]]
  var comA: array[T, FrostCommitment]
  for i in 0 ..< T:
    comA[i] = round1Commit(subA[i], nonceSeed)

  var badIdx = -1
  var sig: FrostSig
  let malOk = frostSignAndAggregate(groupPk, subA, comA, msg, 1, badIdx, sig)
  # Should fail (malOk == false) and pinpoint badIdx == 1
  h = fnv64(h, if (not malOk) and (badIdx == 1): 1'u64 else: 0'u64)
  h = fnv64(h, uint64(quantizeTrustScore(T - 1, T)))

  # Honest Subset B = {signer 0, signer 1, signer 3}: clean 2-round signing & verification
  var subB = [signers[0], signers[1], signers[3]]
  var comB: array[T, FrostCommitment]
  for i in 0 ..< T:
    comB[i] = round1Commit(subB[i], nonceSeed)

  let okAgg = frostSignAndAggregate(groupPk, subB, comB, msg, -1, badIdx, sig)
  let okVer = okAgg and frostVerifyGroup(groupPk, msg, sig)
  h = fnv64(h, if okVer: 1'u64 else: 0'u64)
  h = fnv64(h, uint64(quantizeTrustScore(T, T)))

  let rb = ristrettoEncode(sig.rPoint)
  for i in 0 ..< 32:
    h = fnv64(h, uint64(rb[i]))
    h = fnv64(h, uint64(sig.zScalar[i]))

  # Tampered message must fail group Schnorr verification
  msg[0] = msg[0] xor 0xff'u8
  let okBadMsg = frostVerifyGroup(groupPk, msg, sig)
  h = fnv64(h, if not okBadMsg: 1'u64 else: 0'u64)

  result = h
